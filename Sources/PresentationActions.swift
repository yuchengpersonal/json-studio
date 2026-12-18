import AppKit

enum ResultScrollPosition: Equatable {
    case previousOrigin
    case selection
    case fold(Int)
    case viewport
}

struct ResultViewportAnchor {
    let fullOffset: Int
    let displayOffset: Int
    let originKey: PresentationKey?
    let verticalOffset: CGFloat
    let horizontalOffset: CGFloat
    let atBottom: Bool
}

extension AppDelegate {
    func activateBulkSource(_ native: NativeTextLayout, selection: NSRange) {
        restoreSourceView(SourceViewSnapshot(view: native.view, owner: native, selection: selection))
    }
    private func restoreSourceView(_ snapshot: SourceViewSnapshot) {
        var trace = PerformanceTrace.enabled ? ProcessInfo.processInfo.systemUptime : 0
        let previous = SourceViewSnapshot(view: source.text, owner: sourceLayoutOwner, selection: source.text.selectedRange())
        let manager = source.text.undoManager
        source.text.breakUndoCoalescing()
        let group = manager?.groupingLevel == 0
        if group { manager?.beginUndoGrouping() }
        manager?.registerUndo(withTarget: self) { target in target.restoreSourceView(previous) }
        manager?.setActionName("粘贴 JSON")
        if group { manager?.endUndoGrouping() }
        source.text.delegate = nil
        source.text = snapshot.view; sourceLayoutOwner = snapshot.owner
        source.ruler.editor = snapshot.view; source.scroll.documentView = snapshot.view
        source.text.sourceUndoManager = manager
        if PerformanceTrace.enabled { PerformanceTrace.log("source-attach", since: trace); trace = ProcessInfo.processInfo.systemUptime }
        configureSourceView(source.text)
        source.text.styledRevision = source.text.syntaxHighlighter.contentRevision; source.text.styledFontSize = source.text.font?.pointSize ?? editorFont.pointSize
        source.text.typingAttributes = [.font: editorFont, .foregroundColor: NSColor.textColor, .paragraphStyle: EditorTypography.paragraph(font: editorFont)]
        source.text.setSelectedRange(snapshot.selection)
        window.makeFirstResponder(source.text); lastEditor = source.text
        if PerformanceTrace.enabled { PerformanceTrace.log("source-focus", since: trace); trace = ProcessInfo.processInfo.systemUptime }
        source.text.didChangeText()
        if PerformanceTrace.enabled { PerformanceTrace.log("source-change", since: trace); trace = ProcessInfo.processInfo.systemUptime }
        source.text.scrollRangeToVisible(snapshot.selection)
        if PerformanceTrace.enabled { PerformanceTrace.log("source-scroll", since: trace) }
    }
    func cancelPresentation() {
        presentationStore.cancel(); presentationPending = false
        modeSwitchViewport = nil
        if output.scroll.contentInsets.bottom != 0 { output.scroll.contentInsets = NSEdgeInsetsZero }
    }

    func foldAnchorOffset(for path: String) -> Int? {
        if let marker = output.ruler.foldMarkers.first(where: { $0.path == path }) {
            let start = output.ruler.lineIndex.starts[marker.line]
            return resultFullRange(NSRange(location: start, length: 0)).location
        }
        if path.hasPrefix("s:") { return Int(path.dropFirst(2)) }
        return presentationStore.index?.regions.first(where: { $0.path == path }).map { $0.range.location - 1 }
    }

    private func foldLineStart(at fullOffset: Int) -> Int {
        let display = resultDisplayRange(NSRange(location: fullOffset, length: 0)).location
        let lines = output.ruler.lineIndex
        return lines.starts[lines.line(at: display)]
    }

    private func rowY(at character: Int) -> CGFloat? {
        let editor = output.text
        guard let layout = editor.layoutManager, character < (editor.textStorage?.length ?? 0) else { return nil }
        let glyph = layout.glyphIndexForCharacter(at: character)
        return layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + editor.textContainerOrigin.y
    }

    private func captureResultViewport() -> ResultViewportAnchor? {
        let editor = output.text, clip = output.scroll.contentView
        if let previous = modeSwitchViewport, previous.bounds == clip.bounds, previous.wrapping == wrapLines {
            // Keep the original character through an immediate round trip. A
            // single visual row can span several rows in the other mode.
            return previous.anchor
        }
        guard outputProjection.fullText == outputFullText,
              let layout = editor.layoutManager, let container = editor.textContainer else { return nil }
        let visible = editor.visibleRect.offsetBy(dx: -editor.textContainerOrigin.x, dy: -editor.textContainerOrigin.y)
        let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        guard glyphs.length > 0 else { return nil }
        var fragment = NSRange()
        let y = layout.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: &fragment).minY + editor.textContainerOrigin.y
        let characters = layout.characterRange(forGlyphRange: fragment, actualGlyphRange: nil)
        // A decoded newline can add indentation with no corresponding source characters.
        let content = (editor.string as NSString).rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted, options: [], range: characters)
        let display = content.location == NSNotFound ? characters.location : content.location
        let atBottom = output.scroll.contentInsets.bottom == 0 && clip.bounds.minY > 0
            && clip.bounds.maxY >= editor.frame.maxY - 0.5
        return ResultViewportAnchor(fullOffset: resultFullRange(NSRange(location: display, length: 0)).location,
                                    displayOffset: display, originKey: presentationStore.active?.key,
                                    verticalOffset: y - editor.visibleRect.minY, horizontalOffset: clip.bounds.minX,
                                    atBottom: atBottom)
    }

    func prepareOutput(selection: NSRange? = nil, scrollPosition: ResultScrollPosition = .previousOrigin, completion: (() -> Void)? = nil) {
        guard document != nil else { return }
        let selected = selection ?? (outputProjection.fullText == outputFullText ? resultFullSelection() : NSRange(location: 0, length: 0))
        let scroll = output.scroll.contentView.bounds.origin
        if presentationStore.text != outputFullText { collapsedStrings.removeAll() }
        presentationStore.reset(for: outputFullText)
        presentationStore.cancel()
        let key = PresentationKey(reading: readingMode, collapsed: collapsed, collapsedStrings: collapsedStrings, previewWidth: collapsedStrings.isEmpty ? 0 : Int(output.scroll.contentSize.width), fontSize: editorFont.pointSize, indent: indentSize)
        if let ready = presentationStore.cache[key] {
            applyPresentation(ready, selection: selected, scroll: scroll, position: scrollPosition)
            completion?(); return
        }
        let full = outputFullText, font = editorFont, version = generation
        let width = output.scroll.contentSize.width, wrapping = wrapLines
        let native = NativeTextLayout(width: width, wrap: wrapping, font: font, editable: !key.reading)
        let request = PresentationRequest(), knownIndex = presentationStore.index
        let baseReading = presentationStore.baseReadingIndent == key.indent ? presentationStore.baseReading : nil
        presentationStore.request = request
        func build() throws -> (FoldIndex, PreparedPresentation) {
            if request.cancelled { throw PresentationCancelled() }
            let index = knownIndex ?? FoldIndex(full)
            let ready = try PreparedPresentation(key: key, index: index, font: font, request: request, width: width, wrap: wrapping, baseReading: baseReading, native: native)
            return (index, ready)
        }
        func accept(_ result: Result<(FoldIndex, PreparedPresentation), Error>) {
            guard !request.cancelled, self.presentationStore.request === request,
                  self.generation == version, self.outputFullText == full else { return }
            self.presentationStore.request = nil
            switch result {
            case .success(let pair):
                self.presentationStore.index = pair.0
                self.presentationStore.remember(pair.1)
                self.applyPresentation(pair.1, selection: selected, scroll: scroll, position: scrollPosition)
                completion?()
            case .failure(let error):
                self.presentationPending = false
                self.flashStatus("排版未完成：\(error.localizedDescription)")
                self.configureResultMode()
            }
        }
        if full.utf16.count <= 65_536 || (knownIndex != nil && collapsed.contains("0") && outputFormat != .jsonl) {
            accept(Result { try build() })
        } else {
            presentationPending = true
            output.text.isEditable = false
            output.text.isSelectable = false
            status.stringValue = readingMode ? "正在准备阅读…" : "正在准备 JSON…"
            presentationStore.queue.async {
                let result = Result { try build() }
                DispatchQueue.main.async { withExtendedLifetime(native) { accept(result) } }
            }
        }
    }

    private func applyPresentation(_ prepared: PreparedPresentation, selection: NSRange, scroll: NSPoint, position: ResultScrollPosition) {
        var trace = PerformanceTrace.enabled ? ProcessInfo.processInfo.systemUptime : 0
        let oldView = output.text
        let clip = output.scroll.contentView
        let previousOrigin = position == .previousOrigin ? scroll : clip.bounds.origin
        let viewport = position == .viewport && restoringResultLocation == nil ? captureResultViewport() : nil
        var foldRowOffset: CGFloat?
        if case let .fold(fullOffset) = position, let y = rowY(at: foldLineStart(at: fullOffset)) {
            let offset = y - oldView.visibleRect.minY
            if offset > -editorLineHeight && offset < clip.bounds.height { foldRowOffset = offset }
        }
        if output.scroll.contentInsets.bottom != 0 { output.scroll.contentInsets = NSEdgeInsetsZero }
        let focused = window.firstResponder === oldView
        let manager = oldView.resultUndoManager
        let native = prepared.native, view = native.view
        if PerformanceTrace.enabled { PerformanceTrace.log("native-view-ready", since: trace); trace = ProcessInfo.processInfo.systemUptime }
        if oldView !== view {
            output.text = view; output.ruler.editor = view
            view.delegate = self; view.resultUndoManager = manager
            view.focusChanged = { [weak self] in self?.lastEditor = self?.output.text }
            view.indentWidth = indentSize
            output.scroll.documentView = view
            emptyResultLayout = nil
            if lastEditor === oldView { lastEditor = view }
            if focused { window.makeFirstResponder(view) }
        }
        if abs(view.frame.width - output.scroll.contentSize.width) > 1 {
            view.setFrameSize(NSSize(width: output.scroll.contentSize.width, height: view.frame.height))
        }
        view.isHorizontallyResizable = !wrapLines
        if view.textContainer?.widthTracksTextView != wrapLines { view.textContainer?.widthTracksTextView = wrapLines }
        if !wrapLines { view.textContainer?.containerSize = NSSize(width: 10_000_000, height: 10_000_000) }
        presentationStore.active = prepared
        if PerformanceTrace.enabled { PerformanceTrace.log("native-view-attach", since: trace); trace = ProcessInfo.processInfo.systemUptime }
        outputProjection = prepared.fold; output.readingProjection = prepared.reading
        output.stringProjection = prepared.stringFold
        output.text.foldPlaceholders = prepared.placeholders
        output.text.foldPreviewAction = { [weak self] id in self?.unfoldPreview(id) }
        output.text.styledRevision = output.text.syntaxHighlighter.contentRevision; output.text.styledFontSize = editorFont.pointSize
        output.ruler.foldMarkers = prepared.markers; output.ruler.updateLines(prepared.lines)
        output.text.syntaxHighlighter.install(prepared.tokens, for: prepared.text)
        if PerformanceTrace.enabled { PerformanceTrace.log("gutter-and-colors", since: trace); trace = ProcessInfo.processInfo.systemUptime }
        output.text.typingAttributes = [.font: editorFont, .foregroundColor: NSColor.textColor, .paragraphStyle: EditorTypography.paragraph(font: editorFont)]
        presentationPending = false
        output.text.isSelectable = true
        if keyReadingFailed(prepared) { readingMode = false }
        configureResultMode()
        let mapped = resultDisplayRange(selection)
        output.text.setSelectedRange(mapped)
        if position == .selection {
            view.scrollRangeToVisible(mapped)
        } else if let viewport {
            if viewport.atBottom {
                view.scrollToEndOfDocument(nil)
                var bounds = clip.bounds
                bounds.origin.x = viewport.horizontalOffset
                clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
                output.scroll.reflectScrolledClipView(clip)
            } else {
                let character = viewport.originKey == prepared.key ? viewport.displayOffset :
                    resultDisplayRange(NSRange(location: viewport.fullOffset, length: 0)).location
                restoreResultRow(at: character, offset: viewport.verticalOffset, horizontal: viewport.horizontalOffset)
            }
        } else if case let .fold(fullOffset) = position, let foldRowOffset {
            restoreResultRow(at: foldLineStart(at: fullOffset), offset: foldRowOffset, horizontal: previousOrigin.x)
        } else {
            clip.scroll(to: NSPoint(x: position == .previousOrigin ? 0 : previousOrigin.x,
                                    y: min(previousOrigin.y, max(0, output.text.bounds.height - output.scroll.contentSize.height))))
            output.scroll.reflectScrolledClipView(clip)
        }
        applyRestoredResultLocation()
        modeSwitchViewport = viewport.map { (anchor: $0, bounds: clip.bounds, wrapping: wrapLines) }
        if prepared.key.previewWidth != Int(output.scroll.contentSize.width) {
            scheduleStringPreviewResize(scrollPosition: position == .selection ? .previousOrigin : position)
        }
        output.ruler.needsDisplay = true; output.text.needsDisplay = true
        window.invalidateCursorRects(for: output.text)
        if PerformanceTrace.enabled { PerformanceTrace.log("selection-and-scroll", since: trace) }
        if let notice = prepared.notice { flashStatus(notice) }
    }

    private func restoreResultRow(at character: Int, offset: CGFloat, horizontal: CGFloat) {
        let editor = output.text, clip = output.scroll.contentView
        window.contentView?.layoutSubtreeIfNeeded()
        guard let layout = editor.layoutManager, let container = editor.textContainer,
              character < (editor.textStorage?.length ?? 0) else { return }
        // Lay out the destination viewport before using its vertical metrics.
        editor.scrollRangeToVisible(NSRange(location: character, length: 1))
        guard let primed = rowY(at: character) else { return }
        var viewport = editor.visibleRect
        viewport.origin.y = primed - offset
        layout.ensureLayout(forBoundingRect: viewport.offsetBy(dx: -editor.textContainerOrigin.x, dy: -editor.textContainerOrigin.y), in: container)
        guard let updated = rowY(at: character) else { return }
        var desired = clip.bounds
        desired.origin = NSPoint(x: horizontal, y: clip.convert(NSPoint(x: 0, y: updated), from: editor).y - offset)
        let clamped = clip.constrainBoundsRect(desired)
        if desired.minY - clamped.minY > 0.5 {
            // The new layout can have less than a viewport below the anchored row.
            output.scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: ceil(desired.minY - clamped.minY), right: 0)
        }
        clip.scroll(to: clip.constrainBoundsRect(desired).origin)
        output.scroll.reflectScrolledClipView(clip)
    }

    private func keyReadingFailed(_ prepared: PreparedPresentation) -> Bool { prepared.key.reading && prepared.reading == nil }
}
