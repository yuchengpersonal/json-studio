import AppKit

struct ResultEditSnapshot {
    let source: String
    let result: String
    let format: InputFormat
}

extension AppDelegate {
    var activeUndoManager: UndoManager? {
        if let current = window.firstResponder as? NSTextView, current !== source.text && current !== output.text { return current.undoManager }
        let editor = lastEditor ?? source.text
        if (readingMode || presentationPending) && editor === output.text { return nil }
        return editor === output.text ? output.text.resultUndoManager : source.text.undoManager
    }
    @objc func undoEdit(_ sender: Any?) {
        if source.text.isBulkPastePending { source.text.cancelBulkPaste(); flashStatus("已取消粘贴"); return }
        activeUndoManager?.undo()
    }
    @objc func redoEdit(_ sender: Any?) { activeUndoManager?.redo() }
    func registerResultUndo(_ snapshot: ResultEditSnapshot) {
        guard let manager = output.text.resultUndoManager else { return }
        manager.levelsOfUndo = max(1, min(100, 32 * 1024 * 1024 / max(1, snapshot.source.utf8.count + snapshot.result.utf8.count)))
        let explicitGroup = manager.groupingLevel == 0
        if explicitGroup { manager.beginUndoGrouping() }
        manager.registerUndo(withTarget: self) { target in target.restoreResultEdit(snapshot) }
        manager.setActionName("编辑解析结果")
        if explicitGroup { manager.endUndoGrouping() }
    }
    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        if textView === output.text && readingMode { return false }
        guard textView === output.text, !suppressChanges, !collapsed.isEmpty || !collapsedStrings.isEmpty, let replacementString else { return true }
        let mapped = resultFullRange(affectedCharRange)
        let structuralRange = output.stringProjection?.fullRange(affectedCharRange) ?? affectedCharRange
        func touches(_ affected: NSRange, gaps: [FoldProjection.Gap]) -> Bool { gaps.contains { gap in
            if affected.length == 0 {
                return affected.location >= gap.visible.location && affected.location < NSMaxRange(gap.visible)
            }
            // Replacing a selected whole folded container is intentional. Replacing
            // just its ellipsis must never silently delete the hidden subtree.
            return NSIntersectionRange(affected, gap.visible).length > 0 &&
                !(affected.location < gap.visible.location && NSMaxRange(affected) > NSMaxRange(gap.visible))
        } }
        let touchesPlaceholder = touches(structuralRange, gaps: outputProjection.gaps) || touches(affectedCharRange, gaps: output.stringProjection?.projection.gaps ?? [])
        let isPaste = output.text.isPastingResult
        collapsed.removeAll(); collapsedStrings.removeAll()
        let selection = touchesPlaceholder ? NSRange(location: mapped.location, length: 0) : mapped
        prepareOutput(selection: selection, scrollPosition: .selection) {
            if !touchesPlaceholder {
                if isPaste { self.output.text.insertClipboardText(replacementString, replacementRange: mapped) }
                else { self.output.text.insertText(replacementString, replacementRange: mapped) }
            }
            else { self.flashStatus("已展开折叠内容，请在完整文本中编辑") }
        }
        return false
    }

    func resultDidChange() {
        guard !readingMode else { return }
        restoringResultLocation = nil
        let previous = resultSnapshot
        pending?.cancel(); generation += 1
        outputSession = true
        outputFullText = output.text.string
        collapsed.removeAll()
        collapsedStrings.removeAll(); output.stringProjection = nil; output.text.foldPlaceholders = []
        output.ruler.foldMarkers = []
        // TextKit's range-based undo is unsuitable across folded projections.
        // Store the complete two-pane state so folding can never invalidate undo ranges.
        registerResultUndo(previous)
        source.text.undoManager?.removeAllActions()
        validateResultDraft()
    }

    func restoreResultEdit(_ snapshot: ResultEditSnapshot) {
        let inverse = resultSnapshot
        registerResultUndo(inverse)
        pending?.cancel(); generation += 1
        outputSession = true; outputFormat = snapshot.format; outputFullText = snapshot.result
        output.text.isEditable = true
        collapsed.removeAll()
        suppressChanges = true
        output.text.string = snapshot.result
        suppressChanges = false
        // Let the same synchronization path used for edits restore the source
        // text along with its line index and syntax colors.
        validateResultDraft(sourceOverride: snapshot.source)
    }

    func validateResultDraft(sourceOverride: String? = nil) {
        cancelPresentation()
        collapsedStrings.removeAll(); output.stringProjection = nil; output.text.foldPlaceholders = []
        presentationStore.reset(for: outputFullText)
        if readingMode { readingMode = false; output.readingProjection = nil; configureResultMode() }
        output.text.isEditable = true
        let text = outputFullText, version = generation, format = outputFormat
        document = nil; currentIssue = nil; outputIssue = false
        status.actionable = false; status.stringValue = "校验中…"; status.textColor = .secondaryLabelColor
        setValidControls(false)
        // Mirror incomplete text immediately: raw save and crash recovery always preserve typing.
        setSourceFromResult(sourceOverride ?? text)
        resultSnapshot = ResultEditSnapshot(source: source.text.string, result: text, format: format)
        output.ruler.updateLines(); highlight(output.text)
        textViewDidChangeSelection(Notification(name: NSTextView.didChangeSelectionNotification, object: output.text))
        let task = DispatchWorkItem { [weak self] in
            let result = Result { () throws -> (ParsedDocument, FoldIndex) in
                guard text.utf8.count <= Self.maxBytes else { throw LocalFile.failure("文本超过 20 MB，请拆分后打开") }
                let parsed = try ParsedDocument.parseResult(text, format: format)
                try parsed.validateRenderingBudget()
                return (parsed, FoldIndex(text))
            }
            DispatchQueue.main.async {
                guard let self, self.generation == version, self.outputSession else { return }
                switch result {
                case .success(let ready):
                    let parsed = ready.0
                    self.document = parsed
                    // JSONL stays one record per line on the raw side and on disk.
                    if format == .jsonl && sourceOverride == nil { self.setSourceFromResult(parsed.values.map(\.compact).joined(separator: "\n") + "\n") }
                    self.availableFoldPaths = RenderedJSON.allPaths(parsed.values)
                    self.presentationStore.index = ready.1
                    self.outputProjection = FoldProjection(index: ready.1, collapsed: [])
                    let strings = StringFoldProjection(index: ready.1, fold: self.outputProjection, reading: nil, collapsed: [])
                    self.output.stringProjection = strings
                    self.output.ruler.foldMarkers = strings.markers(from: self.outputProjection.markers, baseLines: ready.1.lines)
                    self.status.stringValue = format == .jsonl ? "JSONL · \(parsed.values.count) 条记录" : "有效 JSON"
                    self.status.toolTip = nil; self.status.textColor = .secondaryLabelColor
                    self.setValidControls(true)
                case .failure(let error):
                    self.currentIssue = error as? JSONIssue; self.outputIssue = true
                    self.status.stringValue = "右侧 · " + String(describing: error)
                    self.status.textColor = .systemRed; self.status.actionable = self.currentIssue != nil
                    self.status.toolTip = self.status.stringValue + "（点击定位；未完成输入已保留）"
                }
                self.lastParseStatus = self.status.stringValue
                self.resultSnapshot = ResultEditSnapshot(source: self.source.text.string, result: text, format: format)
                if self.document != nil, !self.collapsed.isEmpty || !self.collapsedStrings.isEmpty {
                    self.prepareOutput()
                } else { self.applyRestoredResultLocation() }
                self.scheduleRecovery()
            }
        }
        pending = task
        parseQueue.asyncAfter(deadline: .now() + 0.18, execute: task)
    }

    func setSourceFromResult(_ text: String) {
        guard source.text.string != text else { updateDirty(); scheduleRecovery(); return }
        suppressChanges = true
        let selection = source.text.selectedRange(), scroll = source.scroll.contentView.bounds.origin
        source.text.string = text
        let location = min(selection.location, text.utf16.count)
        source.text.setSelectedRange(NSRange(location: location, length: min(selection.length, text.utf16.count - location)))
        source.scroll.contentView.scroll(to: scroll)
        source.ruler.updateLines(); highlight(source.text)
        suppressChanges = false
        updateDirty(); scheduleRecovery()
        detail.stringValue = "\(ByteCountFormatter.string(fromByteCount: Int64(text.utf8.count), countStyle: .file)) · UTF-8"
    }
}
