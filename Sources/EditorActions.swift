import AppKit

extension AppDelegate {
    func flashStatus(_ message: String) {
        let version = generation
        status.stringValue = message; status.textColor = .secondaryLabelColor
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            guard let self, self.generation == version, self.status.stringValue == message, !self.source.text.isBulkPastePending else { return }
            self.status.stringValue = self.lastParseStatus
            self.status.textColor = self.currentIssue == nil ? .secondaryLabelColor : .systemRed
        }
    }
    @objc func revealError(_ sender: Any?) {
        guard let issue = currentIssue else { return }
        let editor = outputIssue ? output.text : source.text
        if outputIssue && readingMode { setReadingMode(false) }
        let length = editor.string.utf16.count
        let position = min(issue.offset, length)
        window.makeFirstResponder(editor)
        let range = NSRange(location: position, length: position < length ? 1 : 0)
        editor.setSelectedRange(range); editor.scrollRangeToVisible(range)
        editor.showFindIndicator(for: range)
    }
    @objc func formatSource(_ sender: Any?) { transformSource(compact: false) }
    @objc func compactSource(_ sender: Any?) { transformSource(compact: true) }
    func transformSource(compact: Bool) {
        guard let doc = document else { return }
        let text: String
        if compact { text = doc.values.map(\.compact).joined(separator: doc.format == .jsonl ? "\n" : "") }
        else if doc.format == .jsonl {
            // Keep JSONL syntactically valid; the right pane provides pretty record rendering.
            flashStatus("JSONL 每条记录必须保持一行，右侧已按记录展开"); return
        } else { text = RenderedJSON(values: doc.values, collapsed: [], indent: indentSize).text }
        window.makeFirstResponder(source.text)
        source.text.insertText(text, replacementRange: NSRange(location: 0, length: source.text.string.utf16.count))
        source.text.undoManager?.setActionName(compact ? "压缩 JSON" : "格式化 JSON")
    }
    @objc func toggleWrapping(_ sender: Any?) {
        wrapLines.toggle()
        for pane in [source, output] {
            pane.text.isHorizontallyResizable = !wrapLines
            pane.text.textContainer?.widthTracksTextView = wrapLines
            pane.scroll.hasHorizontalScroller = !wrapLines
            if wrapLines {
                pane.text.setFrameSize(NSSize(width: pane.scroll.contentSize.width, height: pane.text.frame.height))
                pane.text.textContainer?.containerSize = NSSize(width: max(1, pane.scroll.contentSize.width - 8), height: 10_000_000)
            } else {
                pane.text.textContainer?.containerSize = NSSize(width: 10_000_000, height: 10_000_000)
            }
            pane.text.needsDisplay = true; pane.ruler.needsDisplay = true
        }
        if !isTesting { UserDefaults.standard.set(wrapLines, forKey: "wrapLines") }
    }
    func setFontSize(_ size: CGFloat) {
        editorFont = .monospacedSystemFont(ofSize: min(24, max(10, size)), weight: .regular)
        presentationStore.invalidateStyles()
        source.text.font = editorFont; highlight(source.text); source.ruler.updateLines()
        if document != nil { renderOutput() }
        else { output.text.font = editorFont; highlight(output.text); output.ruler.updateLines() }
        if !isTesting { UserDefaults.standard.set(editorFont.pointSize, forKey: "fontSize") }
    }
    @objc func increaseFont(_ sender: Any?) { setFontSize(editorFont.pointSize + 1) }
    @objc func decreaseFont(_ sender: Any?) { setFontSize(editorFont.pointSize - 1) }
    @objc func resetFont(_ sender: Any?) { setFontSize(13) }
    @objc func changeIndent(_ sender: NSMenuItem) {
        collapsedStrings.removeAll()
        indentSize = sender.tag == 4 ? 4 : 2
        source.text.indentWidth = indentSize
        output.text.indentWidth = indentSize
        if !isTesting { UserDefaults.standard.set(indentSize, forKey: "indent") }
        if outputSession && document == nil { flashStatus("缩进设置已更新；请先补全右侧 JSON 再格式化"); return }
        // Revalidate the expansion budget before generating a more indented display.
        scheduleParse()
    }
}
