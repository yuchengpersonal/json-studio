import AppKit
import UniformTypeIdentifiers
import CoreText

var editorFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
var editorLineHeight: CGFloat { editorFont.pointSize + 9 }

final class StatusField: NSTextField {
    var activate: (() -> Void)?
    var actionable = false { didSet { setAccessibilityRole(actionable ? .button : .staticText); window?.invalidateCursorRects(for: self) } }
    override func mouseDown(with event: NSEvent) { if actionable { activate?() } }
    override func accessibilityPerformPress() -> Bool { guard actionable else { return false }; activate?(); return true }
    override func resetCursorRects() { if actionable { addCursorRect(bounds, cursor: .pointingHand) } }
}

final class CodeTextView: NSTextView {
    private static let pasteQueue = DispatchQueue(label: "local.jsonstudio.paste", qos: .userInitiated)
    private var pasteRequest: PresentationRequest?
    private var changeRevision = 0
    private(set) var isPastingResult = false
    var sourceUndoManager: UndoManager?
    var isBulkPastePending: Bool { pasteRequest != nil }
    var styledRevision: Int?
    var styledFontSize: CGFloat = 13
    lazy var syntaxHighlighter = SyntaxHighlighter(textView: self)
    var resultUndoManager: UndoManager?
    private var nativeResultChange = false
    override var undoManager: UndoManager? {
        if resultUndoManager != nil { return nativeResultChange ? nil : resultUndoManager }
        return sourceUndoManager ?? super.undoManager
    }
    override func shouldChangeText(inRanges affectedRanges: [NSValue], replacementStrings: [String]?) -> Bool {
        let previous = nativeResultChange
        if resultUndoManager != nil { nativeResultChange = true }
        defer { nativeResultChange = previous }
        return super.shouldChangeText(inRanges: affectedRanges, replacementStrings: replacementStrings)
    }
    var focusChanged: (() -> Void)?
    var appearanceChanged: (() -> Void)?
    var filesDropped: (([URL]) -> Void)?
    var indentWidth = 2
    var placeholder: String?
    var foldPlaceholders: [FoldPlaceholder] = []
    var foldPreviewAction: ((String) -> Void)?
    private func visibleFoldPlaceholders() -> ArraySlice<FoldPlaceholder> {
        guard !foldPlaceholders.isEmpty, let layout = layoutManager, let container = textContainer else { return [] }
        let viewport = visibleRect.offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y)
        let glyphs = layout.glyphRange(forBoundingRect: viewport, in: container)
        let range = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        var low = 0, high = foldPlaceholders.count
        while low < high {
            let middle = (low + high) / 2
            if NSMaxRange(foldPlaceholders[middle].range) <= range.location { low = middle + 1 }
            else { high = middle }
        }
        return foldPlaceholders[low...].prefix { $0.range.location < NSMaxRange(range) }
    }
    private func previewRect(_ range: NSRange) -> NSRect? {
        guard let layout = layoutManager, let container = textContainer,
              NSMaxRange(range) <= (textStorage?.length ?? 0) else { return nil }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        return layout.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        for item in visibleFoldPlaceholders() {
            if let rect = previewRect(item.range)?.intersection(visibleRect), !rect.isEmpty { addCursorRect(rect, cursor: .pointingHand) }
        }
    }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1, let foldPreviewAction, event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty {
            let point = convert(event.locationInWindow, from: nil)
            for item in visibleFoldPlaceholders() {
                if let rect = previewRect(item.range), rect.insetBy(dx: -2, dy: -1).contains(point) {
                    foldPreviewAction(item.id); return
                }
            }
        }
        super.mouseDown(with: event)
    }
    override func draw(_ dirtyRect: NSRect) {
        let started = PerformanceTrace.enabled ? ProcessInfo.processInfo.systemUptime : 0
        syntaxHighlighter.paintVisibleTokens()
        // AppKit can draw ahead of the current viewport for scroll backing.
        super.draw(dirtyRect)
        if PerformanceTrace.enabled { PerformanceTrace.log(resultUndoManager == nil ? "draw-source" : "draw-result", since: started) }
        if string.isEmpty, let placeholder {
            (placeholder as NSString).draw(at: NSPoint(x: textContainerOrigin.x + 4, y: textContainerOrigin.y + 2), withAttributes: [.font: editorFont, .foregroundColor: NSColor.placeholderTextColor])
        }
    }
    override func didChangeText() {
        changeRevision += 1
        let trace = PerformanceTrace.enabled ? ProcessInfo.processInfo.systemUptime : 0
        super.didChangeText()
        if PerformanceTrace.enabled { PerformanceTrace.log("native-did-change", since: trace) }
        syntaxHighlighter.update()
    }
    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }
    override func pasteAsPlainText(_ sender: Any?) {
        guard isEditable, let value = NSPasteboard.general.string(forType: .string) else { return }
        // Prepare a large replacement in an isolated text graph. Native insertion
        // otherwise lays out a multi-megabyte minified paragraph on the UI thread.
        if resultUndoManager == nil, !hasMarkedText(), value.utf16.count > 65_536 {
            let range = selectedRange()
            let replacesAll = range.location == 0 && range.length == string.utf16.count
            let replacement = (string as NSString).replacingCharacters(in: range, with: value)
            guard replacement.utf8.count <= AppDelegate.maxBytes else {
                (delegate as? AppDelegate)?.showAlert("文本超过 20 MB", "请拆分后再粘贴；原有内容已保留。")
                return
            }
            prepareBulkPaste(replacement, pastedText: value, replacesAll: replacesAll,
                             selection: NSRange(location: replacesAll ? 0 : range.location + value.utf16.count, length: 0))
        } else { insertClipboardText(value, replacementRange: selectedRange()) }
    }
    func insertClipboardText(_ text: String, replacementRange: NSRange) {
        let previous = changeRevision
        let replacesDocument = replacementRange.location == 0 && replacementRange.length == string.utf16.count
        isPastingResult = resultUndoManager != nil
        insertText(text, replacementRange: replacementRange)
        isPastingResult = false
        if changeRevision != previous { (delegate as? AppDelegate)?.recordPaste(text, replacesDocument: replacesDocument) }
    }
    func cancelBulkPaste() {
        if PerformanceTrace.enabled && pasteRequest != nil { FileHandle.standardOutput.write(Data("TRACE paste-cancel\n".utf8)) }
        if pasteRequest != nil { pasteRequest?.cancel(); pasteRequest = nil; isEditable = true }
    }
    override func cancelOperation(_ sender: Any?) {
        if pasteRequest != nil { cancelBulkPaste(); (delegate as? AppDelegate)?.flashStatus("已取消粘贴") }
        else { super.cancelOperation(sender) }
    }
    private func prepareBulkPaste(_ value: String, pastedText: String, replacesAll: Bool, selection: NSRange) {
        cancelBulkPaste()
        let request = PresentationRequest(); pasteRequest = request
        let font = editorFont, width = enclosingScrollView?.contentSize.width ?? frame.width
        let wrap = textContainer?.widthTracksTextView ?? true
        let native = NativeTextLayout(width: width, wrap: wrap, font: font, editable: true)
        isEditable = false
        (delegate as? AppDelegate)?.flashStatus("正在准备大文本粘贴…（Esc 取消）")
        Self.pasteQueue.async {
            if !request.cancelled {
                let attributed = EditorTypography.attributed(value, font: font, lines: TextLineIndex(value))
                native.populate(attributed, wholeDocument: true, cancelled: { request.cancelled })
            }
            DispatchQueue.main.async { [weak self] in
                withExtendedLifetime(native) {
                    guard let self, self.pasteRequest === request, !request.cancelled else { return }
                    let currentWidth = self.enclosingScrollView?.contentSize.width ?? self.frame.width
                    if editorFont.pointSize != font.pointSize || abs(currentWidth - width) > 1 || self.textContainer?.widthTracksTextView != wrap {
                        self.prepareBulkPaste(value, pastedText: pastedText, replacesAll: replacesAll, selection: selection); return
                    }
                    self.pasteRequest = nil; self.isEditable = true
                    if let app = self.delegate as? AppDelegate {
                        app.activateBulkSource(native, selection: selection)
                        app.recordPaste(pastedText, replacesDocument: replacesAll)
                    }
                }
            }
        }
    }
    override func copy(_ sender: Any?) {
        guard resultUndoManager != nil else { super.copy(sender); return }
        let range = selectedRange()
        guard range.length > 0 else { return }
        NSPasteboard.general.clearContents()
        if let app = delegate as? AppDelegate, !app.readingMode, !app.collapsedStrings.isEmpty || !app.collapsed.isEmpty {
            NSPasteboard.general.setString((app.outputFullText as NSString).substring(with: app.resultFullRange(range)), forType: .string)
        } else { NSPasteboard.general.setString((string as NSString).substring(with: range), forType: .string) }
    }
    override func cut(_ sender: Any?) {
        guard resultUndoManager != nil else { super.cut(sender); return }
        guard isEditable, selectedRange().length > 0 else { return }
        let range = selectedRange(); copy(sender)
        insertText("", replacementRange: range)
    }
    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard resultUndoManager != nil else { return super.readSelection(from: pboard, type: type) }
        guard isEditable, let value = pboard.string(forType: .string) else { return false }
        insertClipboardText(value, replacementRange: selectedRange())
        return true
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        if resultUndoManager != nil {
            let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
            if !NSLocationInRange(index, selectedRange()) { setSelectedRange(NSRange(location: index, length: 0)) }
            window?.makeFirstResponder(self)
        }
        return super.menu(for: event)
    }
    override func insertTab(_ sender: Any?) {
        guard isEditable else { return }
        insertText(String(repeating: " ", count: indentWidth), replacementRange: selectedRange())
    }
    override func insertNewline(_ sender: Any?) {
        guard isEditable else { return }
        let ns = string as NSString
        let cursor = selectedRange().location
        let line = ns.lineRange(for: NSRange(location: cursor, length: 0))
        let prefix = ns.substring(with: NSRange(location: line.location, length: cursor - line.location))
        var padding = String(prefix.prefix { $0 == " " || $0 == "\t" })
        let last = prefix.trimmingCharacters(in: .whitespaces).last
        if last == "{" || last == "[" { padding += String(repeating: " ", count: indentWidth) }
        insertText("\n" + padding, replacementRange: selectedRange())
    }
    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result { focusChanged?() }
        return result
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        appearanceChanged?()
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if filesDropped != nil, let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]), !urls.isEmpty { return .copy }
        return super.draggingEntered(sender)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let handler = filesDropped, let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            handler(urls); return true
        }
        return super.performDragOperation(sender)
    }
}

final class CodeRuler: NSView {
    private static func chevron(_ name: String, label: String) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 9, weight: .regular).applying(NSImage.SymbolConfiguration(paletteColors: [.secondaryLabelColor]))
        return NSImage(systemSymbolName: name, accessibilityDescription: label)?.withSymbolConfiguration(config)
    }
    private static let expandedImage = chevron("chevron.down", label: "折叠")
    private static let collapsedImage = chevron("chevron.right", label: "展开")
    weak var editor: NSTextView?
    var foldMarkers: [FoldMarker] = [] { didSet { markerMap = Dictionary(uniqueKeysWithValues: foldMarkers.map { ($0.line, $0) }); needsDisplay = true } }
    private var markerMap: [Int: FoldMarker] = [:]
    var toggle: ((String) -> Void)?
    private var hitRegions: [(NSRect, String)] = []
    var lineIndex = TextLineIndex("")
    var widthConstraint: NSLayoutConstraint?
    var numberFont: NSFont { .monospacedDigitSystemFont(ofSize: max(10, editorFont.pointSize - 2), weight: .regular) }
    func updateLines(_ prepared: TextLineIndex? = nil) {
        lineIndex = prepared ?? TextLineIndex(editor?.string ?? "")
        let width = ("\(lineIndex.starts.count)" as NSString).size(withAttributes: [.font: numberFont]).width
        widthConstraint?.constant = max(60, ceil(width) + 34)
        needsDisplay = true
    }
    override var isFlipped: Bool { true }
    init(scrollView: NSScrollView, editor: NSTextView) {
        self.editor = editor
        super.init(frame: .zero)
        setAccessibilityLabel("行号与折叠")
        toolTip = "点击箭头折叠或展开此字段；长字符串也可单独折叠。"
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func draw(_ rect: NSRect) {
        guard let editor, let layout = editor.layoutManager, let container = editor.textContainer else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: bounds).addClip()
        NSColor.textBackgroundColor.setFill(); bounds.fill()
        hitRegions.removeAll()
        let source = editor.string as NSString
        let visible = editor.visibleRect.offsetBy(dx: -editor.textContainerOrigin.x, dy: -editor.textContainerOrigin.y)
        let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        let range = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        var number = lineIndex.line(at: min(range.location, source.length)) + 1
        let lastCharacter = NSMaxRange(range)
        let maximumRows = max(1, Int(ceil(bounds.height / max(1, editorLineHeight))) + 4)
        var drawnRows = 0
        let attrs: [NSAttributedString.Key: Any] = [.font: numberFont, .foregroundColor: NSColor.secondaryLabelColor]
        while number <= lineIndex.starts.count && drawnRows < maximumRows {
            let location = lineIndex.starts[number - 1]
            if location > lastCharacter { break }
            drawnRows += 1
            let y: CGFloat
            let baseline: CGFloat
            if location < source.length {
                let glyph = layout.glyphIndexForCharacter(at: location)
                let fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                y = convert(NSPoint(x: 0, y: fragment.minY + editor.textContainerOrigin.y), from: editor).y
                baseline = y + layout.location(forGlyphAt: glyph).y
            } else {
                y = convert(NSPoint(x: 0, y: layout.extraLineFragmentRect.minY + editor.textContainerOrigin.y), from: editor).y
                baseline = y + layout.defaultBaselineOffset(for: editorFont)
            }
            if y > bounds.height { break }
            if y > -30 {
                let label = CTLineCreateWithAttributedString(NSAttributedString(string: "\(number)", attributes: attrs))
                if let context = NSGraphicsContext.current?.cgContext {
                    context.saveGState()
                    context.translateBy(x: bounds.width - 26 - CGFloat(CTLineGetTypographicBounds(label, nil, nil, nil)), y: baseline)
                    context.scaleBy(x: 1, y: -1)
                    context.textMatrix = .identity
                    context.textPosition = .zero
                    CTLineDraw(label, context)
                    context.restoreGState()
                }
                if let marker = markerMap[number - 1], let symbol = marker.collapsed ? Self.collapsedImage : Self.expandedImage {
                    symbol.draw(in: NSRect(x: bounds.width - 17, y: y + (editorLineHeight - 10) / 2, width: 10, height: 10), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                    hitRegions.append((NSRect(x: bounds.width - 24, y: y, width: 24, height: editorLineHeight), marker.path))
                }
            }
            number += 1
        }
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let hit = hitRegions.first(where: { $0.0.contains(point) }) { toggle?(hit.1) }
    }
}

final class EditorScrollView: NSScrollView {
    var findBarClosed: (() -> Void)?
    override var isFindBarVisible: Bool {
        didSet { if oldValue && !isFindBarVisible { findBarClosed?() } }
    }
}

final class EditorPane {
    var readingProjection: ReadingProjection?
    var stringProjection: StringFoldProjection?
    let view = NSView()
    let header = NSView()
    let scroll = EditorScrollView()
    var text = CodeTextView(frame: .zero)
    let label: NSTextField
    let ruler: CodeRuler
    let actions = NSStackView()
    init(title: String, editable: Bool) {
        label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        if editable { text.placeholder = "粘贴 JSON / JSONL，或拖入文件" }
        text.isRichText = false
        text.isEditable = editable
        text.isSelectable = true
        text.allowsUndo = editable
        text.font = editorFont
        text.layoutManager?.backgroundLayoutEnabled = false
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        text.isGrammarCheckingEnabled = false
        text.isAutomaticLinkDetectionEnabled = false
        text.usesFindBar = true
        text.isIncrementalSearchingEnabled = true
        text.isHorizontallyResizable = false
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.minSize = NSSize(width: 0, height: 0)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.lineFragmentPadding = 4
        text.textContainerInset = NSSize(width: 4, height: 12)
        text.setAccessibilityLabel(title)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = 22
        paragraph.maximumLineHeight = 22
        text.defaultParagraphStyle = paragraph
        text.typingAttributes = [.font: editorFont, .paragraphStyle: paragraph, .foregroundColor: NSColor.textColor]
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        ruler = CodeRuler(scrollView: scroll, editor: text)
        scroll.findBarClosed = { [weak self] in
            guard let self else { return }
            let editor = self.text
            let draft = editor.string
            DispatchQueue.main.async { [weak self, weak editor] in
                guard let self, let editor, self.text === editor, !self.scroll.isFindBarVisible,
                      editor.string == draft, let window = editor.window else { return }
                window.makeFirstResponder(self.text)
            }
        }
        ruler.widthConstraint = ruler.widthAnchor.constraint(equalToConstant: 60)
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak ruler] _ in
            ruler?.needsDisplay = true
            // Scroll backing may reuse pixels before the new viewport has syntax colors.
            if let editor = ruler?.editor { editor.setNeedsDisplay(editor.visibleRect) }
        }
        actions.orientation = .horizontal; actions.spacing = 18
        for child in [header, scroll, ruler] { child.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(child) }
        for child in [label, actions] { child.translatesAutoresizingMaskIntoConstraints = false; header.addSubview(child) }
        let separator = NSBox(); separator.boxType = .separator; separator.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(separator)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor), header.leadingAnchor.constraint(equalTo: view.leadingAnchor), header.trailingAnchor.constraint(equalTo: view.trailingAnchor), header.heightAnchor.constraint(equalToConstant: 42),
            label.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 18), label.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            actions.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -18), actions.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            separator.bottomAnchor.constraint(equalTo: header.bottomAnchor), separator.leadingAnchor.constraint(equalTo: header.leadingAnchor), separator.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            ruler.leadingAnchor.constraint(equalTo: view.leadingAnchor), ruler.widthConstraint!, ruler.topAnchor.constraint(equalTo: header.bottomAnchor), ruler.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor), scroll.leadingAnchor.constraint(equalTo: ruler.trailingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }
    func button(_ title: String, target: AnyObject, action: Selector, tooltip: String? = nil) -> NSButton {
        let button = NSButton(title: title, target: target, action: action)
        button.bezelStyle = .inline; button.isBordered = true; button.showsBorderOnlyWhileMouseInside = true; button.controlSize = .small
        button.font = .systemFont(ofSize: 12)
        button.toolTip = tooltip
        actions.addArrangedSubview(button)
        return button
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSTextViewDelegate, NSWindowDelegate, NSMenuItemValidation, NSSplitViewDelegate {
    var window: NSWindow!
    let source = EditorPane(title: "原始文本", editable: true)
    let output = EditorPane(title: "解析结果", editable: true)
    var outputFullText = ""
    var outputFormat: InputFormat = .json
    var outputIndent = 2
    var outputSession = false
    var outputProjection = FoldProjection("", collapsed: [])
    var resultSnapshot = ResultEditSnapshot(source: "", result: "", format: .json)
    var outputIssue = false
    let status = StatusField(labelWithString: "就绪")
    let detail = NSTextField(labelWithString: "")
    let cursorInfo = NSTextField(labelWithString: "1:1")
    let formatPicker = NSPopUpButton(frame: .zero, pullsDown: false)
    let resultMode = NSSegmentedControl(labels: ["阅读", "JSON"], trackingMode: .selectOne, target: nil, action: nil)
    var readingMode = true
    var readingNotice: String?
    var presentationPending = false
    let presentationStore = OutputPresentationStore()
    var sourceLayoutOwner: NativeTextLayout?
    var emptyResultLayout: NativeTextLayout?
    var restoringResultLocation: WorkspaceEditorLocation?
    var modeSwitchViewport: (anchor: ResultViewportAnchor, bounds: NSRect, wrapping: Bool)?
    var availableFoldPaths: Set<String> = []
    let themePicker = NSPopUpButton(frame: .zero, pullsDown: false)
    let split = NSSplitView()
    var document: ParsedDocument?
    var collapsed: Set<String> = []
    var collapsedStrings: Set<String> = []
    var stringResizeTask: DispatchWorkItem?
    var rendered: RenderedJSON?
    var generation = 0
    var fileURL: URL?
    var pending: DispatchWorkItem?
    var parseQueue = DispatchQueue(label: "local.jsonstudio.parse", qos: .userInitiated)
    var lastEditor: NSTextView?
    var dirty = false
    var suppressChanges = false
    var savedText = ""
    var currentIssue: JSONIssue?
    var lastParseStatus = "就绪"
    var restoring = false
    var diskText: String?
    var recentMenu = NSMenu(title: "最近打开")
    var recoveryTask: DispatchWorkItem?
    let recoveryQueue = DispatchQueue(label: "local.jsonstudio.recovery")
    let historyQueue = DispatchQueue(label: "local.jsonstudio.history")
    let fileQueue = DispatchQueue(label: "local.jsonstudio.files", qos: .userInitiated)
    var sessionStore = SessionStore()
    var workspaceTestPersistence = false
    lazy var historyStore = ImportHistoryStore(directory: sessionStore.directory.appendingPathComponent("history", isDirectory: true))
    var historyTestStore: ImportHistoryStore?
    var historyEntries: [ImportHistoryEntry] = []
    let historyPopover = NSPopover()
    let tabBar = WorkspaceTabBar()
    var tabs: [WorkspaceTab] = []
    var activeTab: WorkspaceTab?
    var launchFiles: [URL] = []
    var writing = false
    var testReportedErrors: [String] = []
    var wrapLines = true
    var indentSize = 2
    var isTesting: Bool {
        let arguments = CommandLine.arguments
        return arguments.contains("--ui-test") || arguments.contains("--ui-test-viewport") || arguments.contains("--ui-test-fold-position")
            || arguments.contains("--ui-test-mode-position") || arguments.contains("--preview") || arguments.contains("--perf-test")
    }
    var copyButton: NSButton!
    var saveButton: NSButton!
    static let maxBytes = 20 * 1024 * 1024

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !isTesting, UserDefaults.standard.object(forKey: "readingMode") != nil { readingMode = UserDefaults.standard.bool(forKey: "readingMode") }
        let pointSize = UserDefaults.standard.double(forKey: "fontSize")
        if !isTesting && (10...24).contains(pointSize) { editorFont = .monospacedSystemFont(ofSize: pointSize, weight: .regular) }
        indentSize = !isTesting && UserDefaults.standard.integer(forKey: "indent") == 4 ? 4 : 2
        source.text.indentWidth = indentSize
        buildMenu()
        buildWindow()
        initializeTabs()
        applyTheme(UserDefaults.standard.integer(forKey: "theme"))
        let iconURL = Bundle.main.url(forResource: "JSONStudioIcon", withExtension: "icns")
        if let iconURL, let image = NSImage(contentsOf: iconURL) {
            image.setName(NSImage.Name("JSONStudioApplicationIcon"))
            // The bundle icon is installed before NSApplication is initialized below.
            // Do not apply a late, Dock-only icon override after creating the window.
        }
        configureSourceView(source.text)
        output.text.delegate = self
        output.text.placeholder = nil
        output.text.allowsUndo = false
        output.text.resultUndoManager = makeUndoManager(groupsByEvent: false)
        output.text.indentWidth = indentSize
        output.label.toolTip = "可直接编辑；有效修改自动同步左侧，未完成输入保留在此处。"
        output.text.focusChanged = { [weak self] in self?.lastEditor = self?.output.text }
        output.ruler.toggle = { [weak self] path in self?.toggle(path) }
        output.text.menu = outputMenu()
        configureResultMode()
        status.activate = { [weak self] in self?.revealError(nil) }
        detail.stringValue = "UTF-8"
        refreshRecentMenu()
        if !isTesting && UserDefaults.standard.object(forKey: "wrapLines") != nil && !UserDefaults.standard.bool(forKey: "wrapLines") { toggleWrapping(nil) }
        setValidControls(false)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(source.text)
        NSApp.activate(ignoringOtherApps: true)
        if !isTesting {
            restoreWorkspace()
            NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: NSApp, queue: .main) { [weak self] _ in self?.checkFileChanged() }
        }
        if !launchFiles.isEmpty { openFiles(launchFiles); launchFiles.removeAll() }
        if CommandLine.arguments.contains("--ui-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.runUITests() }
        }
        if CommandLine.arguments.contains("--ui-test-viewport") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.runViewportChecks() }
        }
        if CommandLine.arguments.contains("--ui-test-fold-position") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.runFoldPositionChecks() }
        }
        if CommandLine.arguments.contains("--ui-test-mode-position") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.runModePositionChecks() }
        }
        if CommandLine.arguments.contains("--perf-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.runPerformanceTests() }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if source.text.isBulkPastePending { flashStatus("正在准备粘贴，请完成后退出，或按 Esc 取消"); return .terminateCancel }
        if writing { flashStatus("正在写入文件，请稍候"); return .terminateCancel }
        if window.attachedSheet != nil { return .terminateCancel }
        guard persistWorkspaceNow() else { return .terminateCancel }
        historyQueue.sync {}
        return .terminateNow
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if source.text.isBulkPastePending { flashStatus("正在准备粘贴，请完成后关闭，或按 Esc 取消"); return false }
        if writing { flashStatus("正在写入文件，请稍候"); return false }
        return sender.attachedSheet == nil && persistWorkspaceNow()
    }
    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        let urls = filenames.map { URL(fileURLWithPath: $0) }
        if activeTab == nil { launchFiles.append(contentsOf: urls) }
        else { openFiles(urls) }
        sender.reply(toOpenOrPrint: .success)
    }
    func buildWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 960), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        // AppKit asks the application to terminate after the last window closes.
        // Keep the window alive for the termination delegate and workspace snapshot.
        window.isReleasedWhenClosed = false
        window.title = "JSON Studio"
        window.tabbingMode = .disallowed
        window.minSize = NSSize(width: 820, height: 460)
        window.center(); window.delegate = self
        if !isTesting { window.setFrameAutosaveName("MainWindow") }
        fitWindowToScreen()
        guard let content = window.contentView else { return }
        split.isVertical = true; split.dividerStyle = .thin; split.delegate = self
        split.addArrangedSubview(source.view); split.addArrangedSubview(output.view)
        output.scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: output.scroll.contentView, queue: .main) { [weak self] _ in
            self?.scheduleStringPreviewResize()
        }
        split.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(split)
        content.addSubview(tabBar)
        tabBar.connect(self)
        let footer = NSView(); footer.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(footer)
        let separator = NSBox(); separator.boxType = .separator; separator.translatesAutoresizingMaskIntoConstraints = false; footer.addSubview(separator)
        _ = source.button("粘贴", target: self, action: #selector(pasteSource), tooltip: "粘贴到光标位置（⌘V）")
        _ = source.button("打开文件", target: self, action: #selector(openDocument), tooltip: "打开 JSON 或 JSONL 文件（⌘O）；也可拖入左侧")
        copyButton = output.button("复制 JSON", target: self, action: #selector(copyResult), tooltip: "复制完整合法的 JSON / JSONL，不受阅读排版或折叠影响。正文可选中后按 ⌘C，或右键复制字符串内容。")
        saveButton = output.button("导出", target: self, action: #selector(exportDocument), tooltip: "导出完整解析结果为 JSON 或 JSONL（⇧⌘S）")
        output.label.isHidden = true
        resultMode.target = self; resultMode.action = #selector(resultModeChanged)
        resultMode.controlSize = .small; resultMode.font = .systemFont(ofSize: 11)
        resultMode.setAccessibilityLabel("解析结果视图")
        resultMode.toolTip = "阅读：自动解码字符串，只读。JSON：保留转义，可编辑。⌘⌥R 切换。"
        resultMode.translatesAutoresizingMaskIntoConstraints = false; output.header.addSubview(resultMode)
        NSLayoutConstraint.activate([
            resultMode.leadingAnchor.constraint(equalTo: output.header.leadingAnchor, constant: 14),
            resultMode.centerYAnchor.constraint(equalTo: output.header.centerYAnchor),
            resultMode.trailingAnchor.constraint(lessThanOrEqualTo: output.actions.leadingAnchor, constant: -10)
        ])
        output.actions.spacing = 12
        for field in [status, detail, cursorInfo] { field.font = .systemFont(ofSize: 11); field.textColor = .secondaryLabelColor; field.lineBreakMode = .byTruncatingMiddle }
        status.setAccessibilityLabel("解析状态")
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        formatPicker.addItems(withTitles: ["自动", "JSON", "JSONL"])
        formatPicker.target = self; formatPicker.action = #selector(formatChanged)
        formatPicker.isBordered = false; formatPicker.font = .systemFont(ofSize: 11)
        formatPicker.toolTip = "输入格式：自动识别，或手动指定 JSON / JSONL（忽略空行）"
        formatPicker.setAccessibilityLabel("输入格式")
        themePicker.addItems(withTitles: ["跟随系统", "白天", "夜间"])
        themePicker.target = self; themePicker.action = #selector(themeChanged)
        themePicker.isBordered = false; themePicker.font = .systemFont(ofSize: 11)
        themePicker.setAccessibilityLabel("主题")
        cursorInfo.toolTip = "当前编辑栏的行:列，列按 UTF-16 计算"; cursorInfo.setAccessibilityLabel("光标行列")
        let group = NSStackView(views: [formatPicker, detail, cursorInfo, themePicker]); group.spacing = 12; group.translatesAutoresizingMaskIntoConstraints = false
        status.translatesAutoresizingMaskIntoConstraints = false; footer.addSubview(status); footer.addSubview(group)
        NSLayoutConstraint.activate([
            tabBar.topAnchor.constraint(equalTo: content.topAnchor), tabBar.leadingAnchor.constraint(equalTo: content.leadingAnchor), tabBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            split.topAnchor.constraint(equalTo: tabBar.bottomAnchor), split.leadingAnchor.constraint(equalTo: content.leadingAnchor), split.trailingAnchor.constraint(equalTo: content.trailingAnchor), split.bottomAnchor.constraint(equalTo: footer.topAnchor),
            footer.leadingAnchor.constraint(equalTo: content.leadingAnchor), footer.trailingAnchor.constraint(equalTo: content.trailingAnchor), footer.bottomAnchor.constraint(equalTo: content.bottomAnchor), footer.heightAnchor.constraint(equalToConstant: 30),
            separator.topAnchor.constraint(equalTo: footer.topAnchor), separator.leadingAnchor.constraint(equalTo: footer.leadingAnchor), separator.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            status.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 18), status.centerYAnchor.constraint(equalTo: footer.centerYAnchor), status.trailingAnchor.constraint(lessThanOrEqualTo: group.leadingAnchor, constant: -16),
            group.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -12), group.centerYAnchor.constraint(equalTo: footer.centerYAnchor)
        ])
        content.layoutSubtreeIfNeeded()
        split.setPosition(split.bounds.width / 2, ofDividerAt: 0)
    }
    func fitWindowToScreen() {
        guard let screen = window.screen ?? NSScreen.main else { return }
        let available = screen.visibleFrame
        var frame = window.frame
        frame.size.width = min(frame.width, available.width)
        frame.size.height = min(frame.height, available.height)
        frame.origin.x = max(available.minX, min(frame.minX, available.maxX - frame.width))
        frame.origin.y = max(available.minY, min(frame.minY, available.maxY - frame.height))
        window.setFrame(frame, display: true)
    }
    func windowDidEndSheet(_ notification: Notification) { fitWindowToScreen() }
    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat { 280 }
    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat { splitView.bounds.width - 340 }
    func splitViewDidResizeSubviews(_ notification: Notification) {
        scheduleStringPreviewResize()
    }
    func scheduleStringPreviewResize(scrollPosition: ResultScrollPosition = .previousOrigin) {
        guard !collapsedStrings.isEmpty else { return }
        stringResizeTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.document != nil, !self.collapsedStrings.isEmpty, !self.presentationPending,
                  self.presentationStore.active?.key.previewWidth != Int(self.output.scroll.contentSize.width) else { return }
            self.prepareOutput(scrollPosition: scrollPosition)
        }
        stringResizeTask = task; DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: task)
    }
    func menuItem(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "", _ flags: NSEvent.ModifierFlags = .command, tag: Int = 0, target: AnyObject? = nil) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = flags; item.target = target ?? self; item.tag = tag
        menu.addItem(item)
    }
    func buildMenu() {
        let main = NSMenu()
        func section(_ title: String) -> NSMenu { let item = NSMenuItem(); item.title = title; main.addItem(item); let sub = NSMenu(title: title); item.submenu = sub; return sub }
        let app = section("JSON Studio")
        menuItem(app, "关于 JSON Studio", #selector(about))
        app.addItem(.separator())
        menuItem(app, "隐藏 JSON Studio", #selector(NSApplication.hide(_:)), "h", target: NSApp)
        menuItem(app, "退出 JSON Studio", #selector(NSApplication.terminate(_:)), "q", target: NSApp)
        let file = section("文件")
        menuItem(file, "新建标签", #selector(newDocument), "t")
        menuItem(file, "新建标签", #selector(newDocument), "n")
        file.items.last?.isHidden = true
        file.items.last?.allowsKeyEquivalentWhenHidden = true
        menuItem(file, "打开…", #selector(openDocument), "o")
        let recentItem = NSMenuItem(title: "最近打开", action: nil, keyEquivalent: ""); recentItem.submenu = recentMenu; file.addItem(recentItem)
        file.addItem(.separator())
        menuItem(file, "保存原始文本", #selector(saveOriginalAction), "s")
        menuItem(file, "原始文本另存为…", #selector(saveOriginalAs), "s", [.command, .option])
        menuItem(file, "从磁盘重新载入", #selector(reloadFile))
        file.addItem(.separator())
        menuItem(file, "导出解析结果…", #selector(exportDocument), "s", [.command, .shift])
        menuItem(file, "导出 JSON…", #selector(exportJSON))
        menuItem(file, "导出 JSONL…", #selector(exportJSONL))
        file.addItem(.separator())
        menuItem(file, "关闭标签", #selector(closeActiveTab), "w")
        menuItem(file, "关闭窗口", #selector(NSWindow.performClose(_:)), "w", [.command, .shift], target: nil)
        file.items.last?.target = nil
        let edit = section("编辑")
        for (title, selector, key, flags) in [
            ("剪切", #selector(NSText.cut(_:)), "x", NSEvent.ModifierFlags.command),
            ("复制", #selector(NSText.copy(_:)), "c", .command),
            ("粘贴", #selector(NSText.paste(_:)), "v", .command),
            ("全选", #selector(NSText.selectAll(_:)), "a", .command)
        ] { menuItem(edit, title, selector, key, flags); edit.items.last?.target = nil }
        let undoItem = NSMenuItem(title: "撤销", action: #selector(undoEdit), keyEquivalent: "z"); undoItem.target = self
        let redoItem = NSMenuItem(title: "重做", action: #selector(redoEdit), keyEquivalent: "z"); redoItem.target = self; redoItem.keyEquivalentModifierMask = [.command, .shift]
        edit.insertItem(undoItem, at: 0); edit.insertItem(redoItem, at: 1)
        edit.addItem(.separator())
        menuItem(edit, "查找…", #selector(findText), "f")
        menuItem(edit, "查找并替换…", #selector(replaceText), "f", [.command, .option])
        menuItem(edit, "查找下一个", #selector(findNext), "g")
        menuItem(edit, "查找上一个", #selector(findPrevious), "g", [.command, .shift])
        edit.addItem(.separator())
        menuItem(edit, "格式化原始文本", #selector(formatSource), "f", [.command, .shift])
        menuItem(edit, "压缩原始文本", #selector(compactSource), "m", [.command, .shift])
        menuItem(edit, "定位错误", #selector(revealError), "e", [.command, .option])
        let tabs = section("标签")
        menuItem(tabs, "下一个标签", #selector(nextTab), "\t", [.control])
        menuItem(tabs, "上一个标签", #selector(previousTab), "\t", [.control, .shift])
        tabs.addItem(.separator())
        menuItem(tabs, "导入历史…", #selector(showHistory), "h", [.command, .shift])
        let view = section("显示")
        menuItem(view, "切换阅读 / JSON", #selector(toggleReadingMode), "r", [.command, .option])
        menuItem(view, "阅读字符串（只读）", #selector(showReadingMode))
        menuItem(view, "JSON 编辑", #selector(showJSONMode))
        view.addItem(.separator())
        menuItem(view, "展开当前字段", #selector(unfoldCurrentRegion), "]", [.command, .option])
        menuItem(view, "折叠当前字段", #selector(foldCurrentRegion), "[", [.command, .option])
        view.addItem(.separator())
        menuItem(view, "自动换行", #selector(toggleWrapping))
        menuItem(view, "增大字号", #selector(increaseFont), "=")
        menuItem(view, "减小字号", #selector(decreaseFont), "-")
        menuItem(view, "恢复默认字号", #selector(resetFont), "0")
        menuItem(view, "2 空格缩进", #selector(changeIndent), tag: 2)
        menuItem(view, "4 空格缩进", #selector(changeIndent), tag: 4)
        view.addItem(.separator())
        menuItem(view, "跟随系统", #selector(themeMenu), tag: 0)
        menuItem(view, "白天模式", #selector(themeMenu), tag: 1)
        menuItem(view, "夜间模式", #selector(themeMenu), tag: 2)
        let help = section("帮助")
        menuItem(help, "使用说明", #selector(showHelp))
        NSApp.mainMenu = main
    }
    func outputMenu() -> NSMenu {
        let menu = NSMenu()
        menuItem(menu, "复制字符串内容", #selector(copyStringContent))
        menuItem(menu, readingMode ? "切换到 JSON 编辑" : "切换到阅读", #selector(toggleReadingMode))
        menu.addItem(.separator())
        if !readingMode {
        menuItem(menu, "撤销", #selector(undoEdit))
        menuItem(menu, "重做", #selector(redoEdit))
        menu.addItem(.separator())
        menuItem(menu, "复制选中文本", #selector(NSText.copy(_:)), "c"); menu.items.last?.target = nil
        menuItem(menu, "剪切", #selector(NSText.cut(_:)), "x"); menu.items.last?.target = nil
        menuItem(menu, "粘贴", #selector(NSText.paste(_:)), "v"); menu.items.last?.target = nil
        }
        if readingMode { menuItem(menu, "复制选中文本", #selector(NSText.copy(_:)), "c"); menu.items.last?.target = nil }
        menuItem(menu, "复制完整结果", #selector(copyResult))
        menuItem(menu, "查找…", #selector(findText), "f")
        menu.addItem(.separator())
        menuItem(menu, "折叠当前字段", #selector(toggleCurrentRegion))
        return menu
    }
    func textDidChange(_ notification: Notification) {
        var trace = PerformanceTrace.enabled ? ProcessInfo.processInfo.systemUptime : 0
        guard !suppressChanges else { return }
        guard let editor = notification.object as? NSTextView, editor === source.text || editor === output.text else { return }
        if notification.object as? NSTextView === output.text { resultDidChange(); return }
        restoringResultLocation = nil
        collapsedStrings.removeAll()
        outputSession = false; outputIssue = false
        output.text.resultUndoManager?.removeAllActions()
        updateDirty()
        source.ruler.updateLines()
        if PerformanceTrace.enabled { PerformanceTrace.log("change-index", since: trace); trace = ProcessInfo.processInfo.systemUptime }
        textViewDidChangeSelection(Notification(name: NSTextView.didChangeSelectionNotification, object: source.text))
        source.text.needsDisplay = true
        scheduleRecovery()
        if PerformanceTrace.enabled { PerformanceTrace.log("change-recovery", since: trace); trace = ProcessInfo.processInfo.systemUptime }
        scheduleParse()
        if PerformanceTrace.enabled { PerformanceTrace.log("change-schedule-parse", since: trace) }
    }
    func textViewDidChangeSelection(_ notification: Notification) {
        guard let editor = notification.object as? NSTextView, editor === source.text || editor === output.text else { return }
        let pane = editor === output.text ? output : source
        let position = pane.ruler.lineIndex.position(at: editor.selectedRange().location)
        cursorInfo.stringValue = "\(position.line):\(position.column)"
    }
    var inputHint: InputFormat { [InputFormat.auto, .json, .jsonl][max(0, formatPicker.indexOfSelectedItem)] }
    @objc func formatChanged(_ sender: Any?) {
        collapsed.removeAll()
        if outputSession {
            pending?.cancel(); generation += 1
            if inputHint != .auto { outputFormat = inputHint }
            validateResultDraft()
        } else { scheduleRecovery(); scheduleParse() }
    }
    func scheduleParse() {
        cancelPresentation()
        source.text.syntaxHighlighter.update()
        outputSession = false; outputIssue = false
        output.text.isEditable = false
        pending?.cancel(); generation += 1
        let version = generation, text = source.text.string, hint = inputHint
        document = nil; setValidControls(false)
        currentIssue = nil; status.actionable = false
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            presentationStore.reset(for: "")
            status.stringValue = "就绪"; lastParseStatus = "就绪"; status.textColor = .secondaryLabelColor; status.toolTip = nil
            detail.stringValue = "UTF-8"; outputFullText = ""; output.text.string = ""; output.readingProjection = nil; output.ruler.foldMarkers = []; source.ruler.updateLines(); output.ruler.updateLines()
            collapsedStrings.removeAll(); output.stringProjection = nil; output.text.foldPlaceholders = []
            source.text.needsDisplay = true
            return
        }
        guard text.utf8.count <= Self.maxBytes else {
            showParseError("文本超过 20 MB，请拆分后打开"); return
        }
        status.stringValue = "解析中…"; status.textColor = .secondaryLabelColor
        let indentation = indentSize
        let task = DispatchWorkItem { [weak self] in
            let result = Result { () throws -> (ParsedDocument, RenderedJSON, Set<String>) in
                let parsed = try ParsedDocument.parse(text, hint: hint)
                try parsed.validateRenderingBudget(indent: indentation)
                let paths = RenderedJSON.allPaths(parsed.values)
                return (parsed, RenderedJSON(values: parsed.values, collapsed: [], indent: indentation), paths)
            }
            DispatchQueue.main.async {
                guard let self, self.generation == version else { return }
                switch result {
                case .success(let ready): self.finishParse(.success(ready.0), source: text, prepared: ready.1, validPaths: ready.2)
                case .failure(let error): self.finishParse(.failure(error), source: text)
                }
            }
        }
        pending = task
        parseQueue.asyncAfter(deadline: .now() + 0.18, execute: task)
    }
    func finishParse(_ result: Result<ParsedDocument, Error>, source text: String, prepared: RenderedJSON? = nil, validPaths: Set<String>? = nil) {
        highlight(source.text)
        source.ruler.needsDisplay = true
        switch result {
        case .success(let parsed):
            document = parsed
            output.text.isEditable = !readingMode
            outputSession = false; outputIssue = false
            outputFormat = parsed.format
            outputFullText = prepared?.text ?? RenderedJSON(values: parsed.values, collapsed: [], indent: indentSize).text
            outputIndent = indentSize
            availableFoldPaths = validPaths ?? RenderedJSON.allPaths(parsed.values)
            collapsed.formIntersection(availableFoldPaths)
            if restoringResultLocation != nil { presentationStore.reset(for: outputFullText) }
            renderOutput(prepared)
            resultSnapshot = ResultEditSnapshot(source: source.text.string, result: outputFullText, format: outputFormat)
            status.stringValue = parsed.format == .jsonl ? "JSONL · \(parsed.values.count) 条记录" : "有效 JSON"
            if readingMode { status.stringValue += " · 阅读（只读）" }
            lastParseStatus = status.stringValue
            if presentationPending { status.stringValue = readingMode ? "正在准备阅读…" : "正在准备 JSON…" }
            status.textColor = .secondaryLabelColor; status.toolTip = nil
            detail.stringValue = "\(ByteCountFormatter.string(fromByteCount: Int64(text.utf8.count), countStyle: .file)) · UTF-8"
            setValidControls(true)
            if let notice = readingNotice { readingNotice = nil; flashStatus(notice) }
            if restoring { restoring = false; flashStatus("已恢复上次未保存的工作区") }
        case .failure(let error):
            currentIssue = error as? JSONIssue
            showParseError(String(describing: error))
        }
    }
    func showParseError(_ message: String) {
        cancelPresentation()
        presentationStore.reset(for: "")
        document = nil; rendered = nil
        outputFullText = ""
        restoringResultLocation = nil
        output.readingProjection = nil
        collapsedStrings.removeAll(); output.stringProjection = nil; output.text.foldPlaceholders = []
        output.text.string = ""; output.ruler.foldMarkers = []
        output.ruler.updateLines()
        status.stringValue = message; status.toolTip = message; status.textColor = .systemRed
        status.actionable = currentIssue != nil
        if status.actionable { status.toolTip = message + "（点击定位）" }
        lastParseStatus = message
        detail.stringValue = "UTF-8"; setValidControls(false)
    }
    func setValidControls(_ valid: Bool) {
        for button in [copyButton, saveButton] { button?.isEnabled = valid }
        resultMode.setEnabled(valid, forSegment: 0)
    }
    func renderOutput(_ prepared: RenderedJSON? = nil, foldAnchor: Int? = nil) {
        guard let document else { return }
        if !outputSession && outputIndent != indentSize {
            outputFullText = RenderedJSON(values: document.values, collapsed: [], indent: indentSize).text
            outputIndent = indentSize
        }
        prepareOutput(scrollPosition: foldAnchor.map(ResultScrollPosition.fold) ?? .previousOrigin)
    }
    func toggle(_ path: String) {
        guard document != nil else { return }
        let anchor = foldAnchorOffset(for: path)
        if path.hasPrefix("s:") {
            if collapsedStrings.contains(path) { collapsedStrings.remove(path) } else { collapsedStrings.insert(path) }
        } else if collapsed.contains(path) { collapsed.remove(path) } else { collapsed.insert(path) }
        renderOutput(foldAnchor: anchor)
    }
    func unfoldPreview(_ path: String) {
        guard (path.hasPrefix("s:") ? collapsedStrings : collapsed).contains(path) else { return }
        toggle(path)
    }
    @objc func expandAll(_ sender: Any?) { collapsed.removeAll(); renderOutput() }
    @objc func collapseAll(_ sender: Any?) {
        guard let document else { return }
        collapsed = availableFoldPaths.isEmpty ? RenderedJSON.allPaths(document.values) : availableFoldPaths; renderOutput()
    }
    func highlight(_ text: NSTextView) {
        guard !text.hasMarkedText(), let code = text as? CodeTextView, let storage = text.textStorage else { return }
        let paragraph = EditorTypography.paragraph(font: editorFont)
        if code.styledRevision != code.syntaxHighlighter.contentRevision || code.styledFontSize != editorFont.pointSize {
            let lines = text === source.text ? source.ruler.lineIndex : output.ruler.lineIndex
            storage.beginEditing()
            // Native plain-text input already carries the base font and paragraph
            // style. Avoid invalidating a multi-megabyte paragraph just for color.
            if code.styledFontSize != editorFont.pointSize {
                storage.addAttributes([.font: editorFont, .paragraphStyle: paragraph], range: NSRange(location: 0, length: storage.length))
            }
            EditorTypography.applyIndentation(storage, font: editorFont, lines: lines, resetZero: true)
            storage.endEditing()
            code.styledRevision = code.syntaxHighlighter.contentRevision; code.styledFontSize = editorFont.pointSize
        }
        text.typingAttributes = [.font: editorFont, .foregroundColor: NSColor.textColor, .paragraphStyle: paragraph]
        code.syntaxHighlighter.refresh()
    }
    func refreshColors() {
        guard window != nil else { return }
        for pane in [source, output] {
            if pane.text.backgroundColor != NSColor.textBackgroundColor { pane.text.backgroundColor = .textBackgroundColor }
            if pane.text.insertionPointColor != NSColor.textColor { pane.text.insertionPointColor = .textColor }
            if pane.scroll.backgroundColor != NSColor.textBackgroundColor { pane.scroll.backgroundColor = .textBackgroundColor }
            pane.text.syntaxHighlighter.paintVisibleTokens(); pane.ruler.needsDisplay = true
        }
    }
    func applyTheme(_ index: Int) {
        let safe = (0...2).contains(index) ? index : 0
        themePicker.selectItem(at: safe)
        NSApp.appearance = safe == 0 ? nil : NSAppearance(named: safe == 1 ? .aqua : .darkAqua)
        window?.appearance = NSApp.appearance
        refreshColors()
    }
    @objc func themeChanged(_ sender: Any?) {
        applyTheme(themePicker.indexOfSelectedItem)
        if !isTesting { UserDefaults.standard.set(themePicker.indexOfSelectedItem, forKey: "theme") }
    }
    @objc func themeMenu(_ sender: NSMenuItem) {
        applyTheme(sender.tag); if !isTesting { UserDefaults.standard.set(sender.tag, forKey: "theme") }
    }
    @objc func pasteSource(_ sender: Any?) { window.makeFirstResponder(source.text); source.text.pasteAsPlainText(sender) }
    @objc func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, UTType(filenameExtension: "jsonl") ?? .plainText, UTType(filenameExtension: "ndjson") ?? .plainText, .plainText]
        panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
        panel.message = "打开 JSON / JSONL 文件（UTF-8）"
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK { self?.openFiles(panel.urls) }
        }
    }
    @objc func copyResult(_ sender: Any?) {
        guard let document else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(document.exported(as: document.format, indent: indentSize), forType: .string)
        flashStatus("已复制完整结果")
    }
    @objc func exportDocument(_ sender: Any?) { export(format: document?.format ?? .json) }
    @objc func exportJSON(_ sender: Any?) { export(format: .json) }
    @objc func exportJSONL(_ sender: Any?) { export(format: .jsonl) }
    func export(format: InputFormat) {
        guard document != nil, !writing, window.attachedSheet == nil else { return }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.title = "导出解析结果"
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 160, height: 26))
        picker.addItems(withTitles: ["JSON (.json)", "JSONL (.jsonl)"])
        picker.selectItem(at: format == .jsonl ? 1 : 0)
        picker.target = self; picker.action = #selector(exportFormatChanged)
        panel.accessoryView = picker
        panel.allowedContentTypes = [format == .jsonl ? (UTType(filenameExtension: "jsonl") ?? .plainText) : .json]
        let base = fileURL?.deletingPathExtension().lastPathComponent ?? "untitled"
        panel.nameFieldStringValue = base + (format == .jsonl ? ".jsonl" : ".json")
        panel.message = "JSONL → JSON：合并为数组；JSON 数组 → JSONL：每项一行。折叠不影响导出。"
        activeSavePanel = panel
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            self.activeSavePanel = nil
            guard response == .OK, let url = panel.url, let doc = self.document else { return }
            let selected: InputFormat = picker.indexOfSelectedItem == 1 ? .jsonl : .json
            self.writeExport(doc, format: selected, to: url)
        }
    }
    var activeSavePanel: NSSavePanel?
    @objc func exportFormatChanged(_ sender: NSPopUpButton) {
        guard let panel = activeSavePanel else { return }
        let isLines = sender.indexOfSelectedItem == 1
        panel.allowedContentTypes = [isLines ? (UTType(filenameExtension: "jsonl") ?? .plainText) : .json]
        let base = (panel.nameFieldStringValue as NSString).deletingPathExtension
        panel.nameFieldStringValue = base + (isLines ? ".jsonl" : ".json")
    }
    func find(_ action: NSTextFinder.Action, sourceOnly: Bool = false) {
        let editor = sourceOnly ? source.text : (lastEditor ?? source.text)
        if editor === output.text && (presentationPending || (readingMode && action == .showReplaceInterface) || !collapsed.isEmpty || !collapsedStrings.isEmpty) {
            if readingMode && action == .showReplaceInterface { readingMode = false; configureResultMode() }
            collapsed.removeAll(); collapsedStrings.removeAll()
            prepareOutput(scrollPosition: .selection) {
                self.lastEditor = self.output.text
                self.find(action)
            }
            return
        }
        window.makeFirstResponder(editor)
        let item = NSMenuItem(); item.tag = action.rawValue
        editor.performTextFinderAction(item)
        // Native find-bar teardown may briefly focus the other pane before its
        // deferred layout finishes. Keep subsequent commands on this pane.
        lastEditor = editor
        if action == .hideFindInterface { window.makeFirstResponder(editor) }
    }
    @objc func findText(_ sender: Any?) { find(.showFindInterface) }
    @objc func replaceText(_ sender: Any?) { find(.showReplaceInterface) }
    @objc func findNext(_ sender: Any?) { find(.nextMatch) }
    @objc func findPrevious(_ sender: Any?) { find(.previousMatch) }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(nextTab) || menuItem.action == #selector(previousTab) { return tabs.count > 1 && canSwitchTabs }
        if [#selector(toggleCurrentRegion), #selector(foldCurrentRegion), #selector(unfoldCurrentRegion)].contains(menuItem.action) {
            guard document != nil, !presentationPending, let target = currentFoldTarget() else { return false }
            let folded = target.hasPrefix("s:") ? collapsedStrings.contains(target) : collapsed.contains(target)
            if menuItem.action == #selector(toggleCurrentRegion) { menuItem.title = (folded ? "展开" : "折叠") + (target.hasPrefix("s:") ? "此字符串" : "当前层级") }
            return menuItem.action == #selector(foldCurrentRegion) ? !folded : menuItem.action == #selector(unfoldCurrentRegion) ? folded : true
        }
        if menuItem.action == #selector(showReadingMode) { menuItem.state = readingMode ? .on : .off; return document != nil }
        if menuItem.action == #selector(showJSONMode) { menuItem.state = readingMode ? .off : .on }
        if menuItem.action == #selector(copyStringContent) { return output.readingProjection?.stringContent(at: output.text.selectedRange()) != nil || (!readingMode && !output.text.string.isEmpty) }
        if menuItem.action == #selector(undoEdit) { return source.text.isBulkPastePending || activeUndoManager?.canUndo == true }
        if menuItem.action == #selector(redoEdit) { return activeUndoManager?.canRedo == true }
        if [#selector(exportDocument), #selector(exportJSON), #selector(exportJSONL), #selector(copyResult), #selector(expandAll), #selector(collapseAll)].contains(menuItem.action) { return document != nil && !writing }
        if menuItem.action == #selector(themeMenu) { menuItem.state = menuItem.tag == themePicker.indexOfSelectedItem ? .on : .off }
        if menuItem.action == #selector(toggleWrapping) { menuItem.state = wrapLines ? .on : .off }
        if menuItem.action == #selector(changeIndent) { menuItem.state = indentSize == menuItem.tag ? .on : .off }
        if menuItem.action == #selector(revealError) { return currentIssue != nil }
        if menuItem.action == #selector(reloadFile) { return fileURL != nil && !writing }
        if [#selector(saveOriginalAction), #selector(saveOriginalAs)].contains(menuItem.action) { return !writing }
        if [#selector(formatSource), #selector(compactSource)].contains(menuItem.action) { return document != nil }
        return true
    }
    func productAlert() -> NSAlert {
        let alert = NSAlert()
        alert.icon = NSImage(named: "JSONStudioApplicationIcon") ?? NSApp.applicationIconImage
        return alert
    }
    func showAlert(_ title: String, _ message: String) {
        if isTesting { testReportedErrors.append(title + ": " + message); return }
        let alert = productAlert(); alert.messageText = title; alert.informativeText = message; alert.runModal()
    }
    @objc func about(_ sender: Any?) {
        let icon = NSImage(named: "JSONStudioApplicationIcon") ?? NSApp.applicationIconImage ?? NSImage(size: NSSize(width: 128, height: 128))
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "JSON Studio", .applicationVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.1.0", .version: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "2",
            .applicationIcon: icon,
            .credits: NSAttributedString(string: "原生 JSON / JSONL 工作台\n完全离线 · 保留数字精度\n⌘O 打开 · ⌘S 保存 · ⇧⌘S 导出", attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor])
        ])
    }
    @objc func showHelp(_ sender: Any?) {
        showAlert("使用说明", "左侧粘贴、编辑或拖入 JSON / JSONL。右侧默认阅读：Unicode 显示为文字，转义换行显示为空行。\n右上角“阅读 / JSON”或 ⌘⌥R 切换；阅读只读，JSON 可编辑并同步左侧。\n选择阅读正文后 ⌘C 复制；右键“复制字符串内容”可复制完整正文，去掉引号与排版缩进。\n顶部“复制 JSON”和“导出”始终生成合法 JSON / JSONL，保存原文完整保留左侧字符。\n只解码一层 JSON 转义；Markdown 保留纯文本；不可见控制符使用可见符号表示。\n未完成的 JSON 草稿保留在编辑模式，校验通过后才能阅读和导出。\n多行和长字符串可点击行号旁箭头单独折叠，保留一行预览；点击省略号展开。右键也可操作当前字段，⌘⌥[ / ⌘⌥] 折叠 / 展开当前字段。\n折叠状态在阅读 / JSON 切换时保留，查找会先展开隐藏内容；复制字符串正文、复制 JSON 和导出始终保留完整值。\n编辑折叠结果会先展开；撤销/重做保留完整数据。切换编辑栏后，对方原有撤销历史会重置。\n⌘O 打开 · ⌘S 保存原文 · ⇧⌘S 导出\n⌘F 查找当前栏 · ⌘⌥F 替换（阅读时切换 JSON 编辑）\n⇧⌘F 格式化原文 · ⇧⌘M 压缩 · ⌘⌥E 定位错误\n⌘= / ⌘− 调字号；显示菜单可改缩进、换行和主题。\nJSONL 导出 JSON 合并为数组；JSON 数组导出 JSONL 时每项一行。\n工作区保存在本机；UTF-8，单文件最大 20 MB，最多 256 层。\n阅读排版最多 600 万字符 / 25 万行；过大时保留 JSON 编辑视图。")
    }
}

// Register the documented standard image before AppKit creates its application/window
// representations. All surfaces can resolve the real bundle icon from first launch.
let bundledApplicationIcon = Bundle.main.url(forResource: "JSONStudioIcon", withExtension: "icns").flatMap { NSImage(contentsOf: $0) }
if let image = bundledApplicationIcon {
    image.setName(NSImage.applicationIconName)
}
let application = NSApplication.shared
application.setActivationPolicy(.regular)
let delegate = AppDelegate()
application.delegate = delegate
application.run()
