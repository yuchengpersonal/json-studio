import AppKit

final class WorkspaceTab {
    var record: WorkspaceTabRecord
    var sourceView: SourceViewSnapshot?
    var resultUndo: UndoManager?

    init(_ record: WorkspaceTabRecord) { self.record = record }
}

extension AppDelegate {
    func configureSourceView(_ view: CodeTextView) {
        view.delegate = self
        view.isEditable = true
        view.allowsUndo = true
        view.placeholder = "粘贴 JSON / JSONL，或拖入文件"
        view.setAccessibilityLabel("原始文本")
        view.focusChanged = { [weak self] in self?.lastEditor = self?.source.text }
        view.appearanceChanged = { [weak self] in self?.refreshColors() }
        view.filesDropped = { [weak self] urls in self?.openFiles(urls) }
        view.registerForDraggedTypes([.fileURL])
        view.indentWidth = indentSize
        if view.isHorizontallyResizable == wrapLines { view.isHorizontallyResizable = !wrapLines }
        if let container = view.textContainer {
            if container.widthTracksTextView != wrapLines { container.widthTracksTextView = wrapLines }
            let size = NSSize(width: wrapLines ? max(1, source.scroll.contentSize.width - 8) : 10_000_000, height: 10_000_000)
            if container.containerSize != size { container.containerSize = size }
        }
        view.typingAttributes = [.font: editorFont, .foregroundColor: NSColor.textColor, .paragraphStyle: EditorTypography.paragraph(font: editorFont)]
    }

    func initializeTabs() {
        let tab = makeTab()
        tabs = [tab]
        activeTab = tab
        source.text.sourceUndoManager = makeUndoManager(groupsByEvent: true)
        refreshTabs()
        updateTitle()
    }

    func makeUndoManager(groupsByEvent: Bool) -> UndoManager {
        let manager = UndoManager()
        manager.groupsByEvent = groupsByEvent
        return manager
    }

    func makeTab(text: String = "", file: URL? = nil, format: InputFormat = .auto, name: String? = nil) -> WorkspaceTab {
        var title = name ?? "未命名"
        if name == nil && file == nil {
            var number = 2
            let used = Set(tabs.map { $0.record.name })
            while used.contains(title) { title = "未命名 \(number)"; number += 1 }
        }
        let draft = WorkspaceDraft(text: text, filePath: file?.path, savedText: file == nil ? "" : text, format: format, modifiedAt: Date())
        return WorkspaceTab(WorkspaceTabRecord(id: UUID(), name: title, draft: draft, reading: readingMode))
    }

    var canSwitchTabs: Bool { !writing && !source.text.isBulkPastePending && window.attachedSheet == nil }

    @objc func newDocument(_ sender: Any?) {
        guard canSwitchTabs else { explainTabBlock(); return }
        addTab(makeTab())
    }

    func addTab(_ tab: WorkspaceTab, reusingEmpty: Bool = false) {
        guard let activeTab else { return }
        if canSwitchTabs, reusingEmpty, fileURL == nil, source.text.string.isEmpty, source.text.sourceUndoManager?.canUndo != true, !outputSession,
           let index = tabs.firstIndex(where: { $0 === activeTab }) {
            tabs[index] = tab
            activateTab(tab, captureCurrent: false)
        } else {
            tabs.append(tab)
            if canSwitchTabs { activateTab(tab) }
            else {
                refreshTabs()
                scheduleRecovery(immediate: true)
                flashStatus("已在后台打开标签")
            }
        }
    }

    func selectTab(_ id: UUID) {
        guard let tab = tabs.first(where: { $0.record.id == id }), tab !== activeTab else { return }
        guard canSwitchTabs else { explainTabBlock(); return }
        activateTab(tab)
    }

    func selectRelativeTab(_ step: Int) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0 === activeTab }) else { return }
        selectTab(tabs[(index + step + tabs.count) % tabs.count].record.id)
    }

    @objc func previousTab(_ sender: Any?) { selectRelativeTab(-1) }
    @objc func nextTab(_ sender: Any?) { selectRelativeTab(1) }
    @objc func closeActiveTab(_ sender: Any?) {
        if let activeTab { closeTab(activeTab.record.id) }
    }

    func closeTab(_ id: UUID) {
        guard canSwitchTabs else { explainTabBlock(); return }
        guard let index = tabs.firstIndex(where: { $0.record.id == id }) else { return }
        if tabs[index] !== activeTab, !tabs[index].record.hasEdits {
            removeTab(id)
            return
        }
        selectTab(id)
        confirmDiscardOrSave { [weak self] in self?.removeTab(id) }
    }

    private func removeTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.record.id == id }) else { return }
        let removed = tabs.remove(at: index)
        if removed === activeTab {
            if tabs.isEmpty { tabs.append(makeTab()) }
            activateTab(tabs[min(index, tabs.count - 1)], captureCurrent: false)
        } else {
            refreshTabs()
            scheduleRecovery(immediate: true)
        }
    }

    private func explainTabBlock() {
        if source.text.isBulkPastePending { flashStatus("正在准备粘贴。请稍候，或按 Esc 取消") }
        else if writing { flashStatus("正在写入文件，请稍候") }
    }

    func captureActiveTab() {
        guard let activeTab else { return }
        activeTab.record.revision = UUID()
        activeTab.record.draft = workspaceSnapshot()
        activeTab.record.reading = readingMode
        activeTab.record.source = editorLocation(source, range: source.text.selectedRange())
        let resultRange = outputIssue || (outputSession && document == nil) ? output.text.selectedRange() : resultFullSelection()
        activeTab.record.result = restoringResultLocation ?? editorLocation(output, range: resultRange)
        activeTab.record.resultFocused = lastEditor === output.text
        activeTab.record.collapsed = collapsed
        activeTab.record.collapsedStrings = collapsedStrings
    }

    func activateTab(_ tab: WorkspaceTab, captureCurrent: Bool = true) {
        if captureCurrent, let activeTab {
            window.endEditing(for: nil)
            source.text.breakUndoCoalescing()
            captureActiveTab()
            // Keeping the raw editor alive retains AppKit's native undo stack.
            activeTab.sourceView = SourceViewSnapshot(view: source.text, owner: sourceLayoutOwner, selection: source.text.selectedRange())
            activeTab.resultUndo = output.text.resultUndoManager
        }
        activeTab = tab
        let record = tab.record
        let draft = record.draft
        let retainedSource = tab.sourceView
        tab.sourceView = nil
        window.makeFirstResponder(nil)
        source.scroll.isFindBarVisible = false
        output.scroll.isFindBarVisible = false
        source.text.delegate = nil
        output.text.delegate = nil
        pending?.cancel()
        stringResizeTask?.cancel()
        cancelPresentation()
        presentationStore.reset(for: "")
        suppressChanges = true
        defer { suppressChanges = false }

        fileURL = draft.filePath.map { URL(fileURLWithPath: $0) }
        savedText = draft.savedText
        diskText = fileURL == nil ? nil : draft.savedText
        readingMode = record.reading
        restoring = false
        formatPicker.selectItem(at: [InputFormat.auto, .json, .jsonl].firstIndex(of: draft.format) ?? 0)

        if let retainedSource {
            sourceLayoutOwner = retainedSource.owner
            source.text = retainedSource.view
        } else {
            let native = NativeTextLayout(width: source.scroll.contentSize.width, wrap: wrapLines, font: editorFont, editable: true)
            sourceLayoutOwner = native
            source.text = native.view
            source.text.sourceUndoManager = makeUndoManager(groupsByEvent: true)
            source.text.string = draft.text
        }
        configureSourceView(source.text)
        source.ruler.editor = source.text
        source.scroll.documentView = source.text
        source.ruler.updateLines()
        highlight(source.text)
        restoreLocation(record.source, in: source, range: record.source.range)

        // Only the active tab retains the formatted projections and their layout caches.
        let resultLayout = NativeTextLayout(width: output.scroll.contentSize.width, wrap: wrapLines, font: editorFont, editable: false)
        emptyResultLayout = resultLayout
        output.text = resultLayout.view
        output.text.delegate = self
        output.text.resultUndoManager = tab.resultUndo ?? makeUndoManager(groupsByEvent: false)
        output.text.focusChanged = { [weak self] in self?.lastEditor = self?.output.text }
        output.text.indentWidth = indentSize
        output.ruler.editor = output.text
        output.scroll.documentView = output.text
        output.ruler.foldMarkers = []
        output.ruler.updateLines()
        output.readingProjection = nil
        output.stringProjection = nil
        outputProjection = FoldProjection("", collapsed: [])
        outputFullText = ""
        outputSession = false
        outputIssue = false
        readingNotice = nil
        resultSnapshot = ResultEditSnapshot(source: draft.text, result: "", format: .json)
        restoringResultLocation = record.result
        collapsed = record.collapsed
        collapsedStrings = record.collapsedStrings
        if let result = draft.resultDraft {
            generation += 1
            outputSession = true
            outputFormat = draft.resultFormat ?? .json
            outputIndent = indentSize
            outputFullText = result
            output.text.string = result
            validateResultDraft(sourceOverride: draft.text)
            collapsedStrings = record.collapsedStrings
        } else {
            scheduleParse()
            if draft.text.isEmpty { restoringResultLocation = nil }
        }
        configureResultMode()
        let focused = record.resultFocused && !draft.text.isEmpty ? output.text : source.text
        window.makeFirstResponder(focused)
        lastEditor = focused
        textViewDidChangeSelection(Notification(name: NSTextView.didChangeSelectionNotification, object: focused))
        updateDirty()
        updateTitle()
        refreshTabs(revealActive: true)
        scheduleRecovery(immediate: true)
    }

    private func editorLocation(_ pane: EditorPane, range: NSRange) -> WorkspaceEditorLocation {
        let scroll = pane.scroll.contentView.bounds.origin
        return WorkspaceEditorLocation(range: range, x: scroll.x, y: scroll.y)
    }

    func restoreLocation(_ location: WorkspaceEditorLocation, in pane: EditorPane, range: NSRange) {
        let length = pane.text.string.utf16.count
        let start = max(0, min(length, range.location))
        pane.text.setSelectedRange(NSRange(location: start, length: max(0, min(length - start, range.length))))
        let clip = pane.scroll.contentView
        let origin = NSPoint(x: location.x, y: location.y)
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
        pane.scroll.reflectScrolledClipView(clip)
    }

    func applyRestoredResultLocation() {
        guard let location = restoringResultLocation else { return }
        restoringResultLocation = nil
        let range = outputIssue ? location.range : resultDisplayRange(location.range)
        restoreLocation(location, in: output, range: range)
    }

    var activeTabTitle: String { fileURL?.lastPathComponent ?? activeTab?.record.name ?? "未命名" }

    func refreshTabs(revealActive: Bool = false) {
        tabBar.update(tabs.map { tab in
            let isActive = tab === activeTab
            let path = isActive ? fileURL?.path : tab.record.draft.filePath
            return WorkspaceTabBar.Item(id: tab.record.id, title: path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? tab.record.name,
                                        path: path, edited: isActive ? dirty : tab.record.hasEdits, selected: isActive)
        }, revealActive: revealActive)
    }
}
