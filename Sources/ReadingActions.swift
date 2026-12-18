import AppKit

extension AppDelegate {
    func resultFullSelection() -> NSRange {
        resultFullRange(output.text.selectedRange())
    }
    func resultFullRange(_ range: NSRange) -> NSRange {
        let strings = output.stringProjection?.fullRange(range) ?? range
        let visible = output.readingProjection?.sourceRange(strings) ?? strings
        return outputProjection.fullRange(visible)
    }
    func resultDisplayRange(_ full: NSRange) -> NSRange {
        let range = outputProjection.visibleRange(full)
        let readable = output.readingProjection?.displayRange(range) ?? range
        return output.stringProjection?.visibleRange(readable) ?? readable
    }
    func configureResultMode() {
        resultMode.selectedSegment = readingMode ? 0 : 1
        output.text.isEditable = !readingMode && !presentationPending && (document != nil || outputSession)
        output.text.setAccessibilityLabel(readingMode ? "解析结果：阅读，只读" : "解析结果：JSON 编辑")
        output.text.toolTip = readingMode ? "已解码 Unicode 与换行。点击行号旁箭头折叠对象、数组或长字符串，点击省略号展开该项。右键复制字符串内容可复制完整正文。" : "编辑合法 JSON，修改同步左侧；折叠内容会先安全展开。点击省略号或行号旁箭头展开当前折叠项。"
        output.text.menu = outputMenu()
        if let doc = document {
            let base = doc.format == .jsonl ? "JSONL · \(doc.values.count) 条记录" : "有效 JSON"
            status.stringValue = base + (readingMode ? " · 阅读（只读）" : "")
            lastParseStatus = status.stringValue
        }
    }
    func setReadingMode(_ enabled: Bool, persist: Bool = false) {
        if enabled && document == nil && outputSession {
            resultMode.selectedSegment = 1
            flashStatus("请先补全 JSON，再切换阅读")
            return
        }
        let selection = resultFullSelection()
        readingMode = enabled
        configureResultMode()
        if document != nil {
            prepareOutput(selection: selection, scrollPosition: .viewport)
        }
        if let notice = readingNotice { readingNotice = nil; flashStatus(notice) }
        if persist && !isTesting { UserDefaults.standard.set(readingMode, forKey: "readingMode") }
        scheduleRecovery()
    }
    @objc func resultModeChanged(_ sender: NSSegmentedControl) { setReadingMode(sender.selectedSegment == 0, persist: true) }
    @objc func toggleReadingMode(_ sender: Any?) { setReadingMode(!readingMode, persist: true) }
    @objc func showReadingMode(_ sender: Any?) { setReadingMode(true, persist: true) }
    @objc func showJSONMode(_ sender: Any?) { setReadingMode(false, persist: true) }
    func selectedStringContent() -> String? {
        guard !presentationPending else { return nil }
        var displayed = output.text.selectedRange()
        if displayed.length == 0, let value = output.stringProjection?.region(at: displayed), !NSLocationInRange(displayed.location, value.display) {
            displayed = NSRange(location: value.display.location + 1, length: 0)
        }
        let selection = output.stringProjection?.fullRange(displayed) ?? displayed
        if let projection = output.readingProjection { return projection.stringContent(at: selection) }
        return ReadingProjection.stringContent(in: output.stringProjection?.projection.fullText ?? output.text.string, at: selection)
    }
    @objc func copyStringContent(_ sender: Any?) {
        guard let content = selectedStringContent() else { flashStatus("请先点选一个字符串值，再复制正文"); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(content, forType: .string)
        flashStatus("已复制字符串正文")
    }
}
