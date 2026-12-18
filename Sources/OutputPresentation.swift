import AppKit

// Prepare immutable projections and isolated text layout off the UI thread.
// Cached views keep their native glyph layout across mode changes.
struct PresentationKey: Hashable {
    let reading: Bool
    let collapsed: Set<String>
    let collapsedStrings: Set<String>
    let previewWidth: Int
    let fontSize: CGFloat
    let indent: Int
}

final class PreparedPresentation {
    let key: PresentationKey
    let fold: FoldProjection
    let reading: ReadingProjection?
    let baseReading: ReadingProjection?
    let stringFold: StringFoldProjection
    let attributed: NSAttributedString
    let lines: TextLineIndex
    let markers: [FoldMarker]
    let placeholders: [FoldPlaceholder]
    let tokens: [JSONSyntaxToken]
    let notice: String?
    let native: NativeTextLayout
    var text: String { stringFold.text }

    init(key: PresentationKey, index: FoldIndex, font: NSFont, request: PresentationRequest, width: CGFloat, wrap: Bool, baseReading: ReadingProjection?, native: NativeTextLayout) throws {
        self.key = key
        if request.cancelled { throw PresentationCancelled() }
        fold = FoldProjection(index: index, collapsed: key.collapsed)
        var readable: ReadingProjection?, warning: String?
        if key.reading {
            do {
                if let base = baseReading {
                    readable = ReadingProjection(folding: fold, expanded: base, index: index, collapsed: key.collapsed)
                } else { readable = try ReadingProjection(fold.text, indent: key.indent, cancelled: { request.cancelled }) }
            }
            catch is PresentationCancelled { throw PresentationCancelled() }
            catch { warning = error.localizedDescription }
        }
        if request.cancelled { throw PresentationCancelled() }
        reading = readable; notice = warning
        self.baseReading = key.collapsed.isEmpty ? readable : baseReading
        let baseText = readable?.text ?? fold.text
        let baseLines = readable?.lineIndex ?? TextLineIndex(baseText)
        let baseMarkers = readable?.markers(from: fold.markers) ?? fold.markers
        let ns = baseText as NSString
        let stringFold = StringFoldProjection(index: index, fold: fold, reading: readable, collapsed: key.collapsedStrings) { range in
            let start = baseLines.starts[baseLines.line(at: range.location)]
            guard range.location - start <= 512 else { return 0 }
            let prefix = ns.substring(with: NSRange(location: start, length: range.location - start)) as NSString
            let prefixWidth = prefix.size(withAttributes: [.font: font]).width
            return max(0, Int((width - prefixWidth - 16 - font.pointSize * 3) / font.pointSize))
        }
        self.stringFold = stringFold
        let text = stringFold.text
        lines = stringFold.lines
        markers = stringFold.markers(from: baseMarkers, baseLines: baseLines)
        let structuralPlaceholders = fold.placeholders.map { placeholder in
            let range = readable?.displayRange(placeholder.range) ?? placeholder.range
            return FoldPlaceholder(id: placeholder.id, range: stringFold.visibleRange(range))
        }
        placeholders = (structuralPlaceholders + stringFold.placeholders).sorted { $0.range.location < $1.range.location }
        let baseTokens = readable?.tokens ?? JSONSyntax.tokens(in: baseText, cancelled: { request.cancelled })
        tokens = stringFold.tokens(from: baseTokens)
        if request.cancelled { throw PresentationCancelled() }
        attributed = EditorTypography.attributed(text, font: font, lines: lines)
        if request.cancelled { throw PresentationCancelled() }
        self.native = native
        native.populate(attributed, wholeDocument: false, cancelled: { request.cancelled })
    }
}

enum EditorTypography {
    static func paragraph(font: NSFont, indent: Int = 0) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = font.pointSize + 9; style.maximumLineHeight = font.pointSize + 9
        style.tabStops = []; style.defaultTabInterval = (" " as NSString).size(withAttributes: [.font: font]).width * 4
        style.headIndent = min(CGFloat(indent) * style.defaultTabInterval / 4, 240)
        return style.copy() as! NSParagraphStyle
    }
    static func attributed(_ text: String, font: NSFont, lines: TextLineIndex) -> NSAttributedString {
        let base = paragraph(font: font)
        let result = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.textColor, .paragraphStyle: base])
        applyIndentation(result, font: font, lines: lines)
        return result
    }
    static func applyIndentation(_ storage: NSMutableAttributedString, font: NSFont, lines: TextLineIndex, resetZero: Bool = false) {
        let ns = storage.string as NSString
        var styles: [Int: NSParagraphStyle] = [:]
        for (index, start) in lines.starts.enumerated() where start < ns.length {
            var cursor = start, indent = 0
            while cursor < ns.length {
                let c = ns.character(at: cursor)
                if c == 32 { indent += 1 } else if c == 9 { indent += 4 } else { break }
                cursor += 1
            }
            guard indent > 0 else {
                if resetZero, let old = storage.attribute(.paragraphStyle, at: start, effectiveRange: nil) as? NSParagraphStyle, old.headIndent != 0 {
                    let end = index + 1 < lines.starts.count ? lines.starts[index + 1] : ns.length
                    storage.addAttribute(.paragraphStyle, value: paragraph(font: font), range: NSRange(location: start, length: end - start))
                }
                continue
            }
            let style = styles[indent] ?? paragraph(font: font, indent: indent)
            styles[indent] = style
            let end = index + 1 < lines.starts.count ? lines.starts[index + 1] : ns.length
            if resetZero, let old = storage.attribute(.paragraphStyle, at: start, effectiveRange: nil) as? NSParagraphStyle,
               old.headIndent == style.headIndent && old.minimumLineHeight == style.minimumLineHeight && old.maximumLineHeight == style.maximumLineHeight { continue }
            storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: start, length: end - start))
        }
    }
}

// Configure the view while empty on the main thread, then populate and lay out
// its isolated, undisplayed text graph on one worker thread before attaching it.
final class NativeTextLayout {
    let storage = NSTextStorage()
    let manager = NSLayoutManager()
    let container: NSTextContainer
    let view: CodeTextView
    init(width: CGFloat, wrap: Bool, font: NSFont, editable: Bool) {
        container = NSTextContainer(containerSize: NSSize(width: wrap ? max(1, width - 8) : 10_000_000, height: 10_000_000))
        storage.addLayoutManager(manager); manager.addTextContainer(container)
        view = CodeTextView(frame: NSRect(x: 0, y: 0, width: width, height: 1200), textContainer: container)
        view.isRichText = false; view.importsGraphics = false; view.isSelectable = true
        view.isEditable = editable; view.allowsUndo = false; view.font = font
        view.isAutomaticQuoteSubstitutionEnabled = false; view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false; view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false; view.isGrammarCheckingEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.usesFindBar = true; view.isIncrementalSearchingEnabled = true
        view.isHorizontallyResizable = !wrap; view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.minSize = .zero; view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.textContainerInset = NSSize(width: 4, height: 12)
        container.lineFragmentPadding = 4; container.widthTracksTextView = wrap
        manager.backgroundLayoutEnabled = false
        manager.allowsNonContiguousLayout = true
        if !wrap { container.containerSize = NSSize(width: 10_000_000, height: 10_000_000) }
    }
    func populate(_ attributed: NSAttributedString, wholeDocument: Bool, cancelled: () -> Bool) {
        guard !cancelled() else { return }
        storage.setAttributedString(attributed)
        storage.ensureAttributesAreFixed(in: NSRange(location: 0, length: storage.length))
        if wholeDocument {
            for start in stride(from: 0, to: storage.length, by: 131_072) {
                if cancelled() { return }
                manager.ensureLayout(forCharacterRange: NSRange(location: start, length: min(131_072, storage.length - start)))
            }
        } else {
            manager.ensureLayout(forBoundingRect: NSRect(x: 0, y: 0, width: view.frame.width, height: 1200), in: container)
        }
    }
}

final class SourceViewSnapshot {
    let view: CodeTextView
    let owner: NativeTextLayout?
    let selection: NSRange
    init(view: CodeTextView, owner: NativeTextLayout?, selection: NSRange) {
        self.view = view; self.owner = owner; self.selection = selection
    }
}

final class OutputPresentationStore {
    let queue = DispatchQueue(label: "local.jsonstudio.presentation", qos: .userInitiated)
    private(set) var text = ""
    var index: FoldIndex?
    var cache: [PresentationKey: PreparedPresentation] = [:]
    private var order: [PresentationKey] = []
    var request: PresentationRequest?
    var active: PreparedPresentation?
    var baseReading: ReadingProjection?
    var baseReadingIndent: Int?
    func reset(for text: String) {
        guard self.text != text else { return }
        request?.cancel(); self.text = text; index = nil; baseReading = nil; baseReadingIndent = nil; cache.removeAll(); order.removeAll(); active = nil
    }
    func remember(_ view: PreparedPresentation) {
        cache[view.key] = view
        if let base = view.baseReading { baseReading = base; baseReadingIndent = view.key.indent }
        order.removeAll { $0 == view.key }; order.append(view.key)
        // Retain both expanded modes and the latest folded layout in each mode.
        for reading in [true, false] {
            let folded = order.filter { $0.reading == reading && (!$0.collapsed.isEmpty || !$0.collapsedStrings.isEmpty) }
            for key in folded.dropLast() { cache.removeValue(forKey: key); order.removeAll { $0 == key } }
        }
        while order.count > 4 { cache.removeValue(forKey: order.removeFirst()) }
    }
    func cancel() { request?.cancel(); request = nil }
    func invalidateStyles() { cancel(); cache.removeAll(); order.removeAll(); active = nil }
}
