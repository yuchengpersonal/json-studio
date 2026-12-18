import AppKit
import UniformTypeIdentifiers

extension AppDelegate {
    func updateDirty() {
        let changed = source.text.string != savedText
        if dirty != changed {
            dirty = changed
            refreshTabs()
        }
        window.isDocumentEdited = dirty
    }

    func updateTitle() {
        window.title = activeTabTitle + " — JSON Studio"
        window.representedURL = fileURL
        source.label.toolTip = fileURL?.path ?? "原始文本（⌘S 保存）"
        refreshTabs()
    }

    func confirmDiscardOrSave(_ continuation: @escaping () -> Void) {
        guard dirty else { continuation(); return }
        let alert = productAlert()
        alert.messageText = "要保存对“\(activeTabTitle)”的更改吗？"
        alert.informativeText = "保存会完整保留左侧原文。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "不保存")
        alert.addButton(withTitle: "取消")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            if response == .alertFirstButtonReturn {
                self.saveOriginal { success in
                    if success { self.confirmDiscardOrSave(continuation) }
                }
            } else if response == .alertSecondButtonReturn { continuation() }
        }
    }

    func fileIdentity(_ url: URL) -> URL { url.standardizedFileURL.resolvingSymlinksInPath() }

    func tabOpening(_ url: URL) -> WorkspaceTab? {
        let key = fileIdentity(url)
        return tabs.first { tab in
            let candidate = tab === activeTab ? fileURL : tab.record.draft.filePath.map { URL(fileURLWithPath: $0) }
            return candidate.map(fileIdentity) == key
        }
    }

    func openFile(_ url: URL) { openFiles([url]) }

    func openFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        fileQueue.async { [weak self] in
            for original in urls {
                let url = original.standardizedFileURL
                let result = Result { try LocalFile.read(url) }
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let tab = self.tabOpening(url) {
                        self.selectTab(tab.record.id)
                        return
                    }
                    switch result {
                    case .success(let text):
                        let hint: InputFormat = ["jsonl", "ndjson"].contains(url.pathExtension.lowercased()) ? .jsonl : .auto
                        self.addTab(self.makeTab(text: text, file: url, format: hint), reusingEmpty: true)
                        self.noteRecent(url)
                        self.recordFileOpen(text, url: url, format: hint)
                    case .failure(let error): self.showAlert("无法打开文件", url.lastPathComponent + "\n" + error.localizedDescription)
                    }
                }
            }
        }
    }

    func loadSource(_ text: String) {
        source.text.cancelBulkPaste()
        collapsedStrings.removeAll()
        outputSession = false; outputIssue = false
        output.text.resultUndoManager?.removeAllActions()
        suppressChanges = true
        find(.hideFindInterface, sourceOnly: true)
        source.text.string = text
        source.text.undoManager?.removeAllActions()
        source.text.setSelectedRange(NSRange(location: 0, length: 0))
        source.ruler.updateLines(); source.text.needsDisplay = true
        suppressChanges = false
        scheduleParse()
        source.text.scrollToBeginningOfDocument(nil)
        window.makeFirstResponder(source.text)
        cursorInfo.stringValue = "1:1"
    }
    @objc func saveOriginalAction(_ sender: Any?) { saveOriginal() }
    @objc func saveOriginalAs(_ sender: Any?) { saveOriginal(forcePanel: true) }
    func saveOriginal(forcePanel: Bool = false, completion: ((Bool) -> Void)? = nil) {
        guard !writing else { completion?(false); return }
        guard !forcePanel, let url = fileURL else { showRawSavePanel(completion: completion); return }
        if let previous = diskText, FileManager.default.fileExists(atPath: url.path), (try? LocalFile.read(url)) != previous {
            let alert = productAlert(); alert.messageText = "磁盘文件已被其他程序更改"
            alert.informativeText = "选择另存为可同时保留两个版本。覆盖将用当前原文替换磁盘内容。"
            alert.addButton(withTitle: "另存为…"); alert.addButton(withTitle: "取消"); alert.addButton(withTitle: "覆盖")
            alert.beginSheetModal(for: window) { response in
                if response == .alertFirstButtonReturn { self.showRawSavePanel(completion: completion) }
                else if response == .alertThirdButtonReturn { self.writeOriginal(to: url, completion: completion) }
                else { completion?(false) }
            }
        } else { writeOriginal(to: url, completion: completion) }
    }
    func showRawSavePanel(completion: ((Bool) -> Void)?) {
        let panel = NSSavePanel()
        let lines = inputHint == .jsonl || document?.format == .jsonl
        panel.title = "保存原始文本"
        panel.message = "保存左侧原文；如需格式化或转换格式，请使用右侧“导出”。"
        panel.allowedContentTypes = [lines ? (UTType(filenameExtension: "jsonl") ?? .plainText) : .json, .plainText]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = fileURL?.lastPathComponent ?? (lines ? "untitled.jsonl" : "untitled.json")
        if let fileURL { panel.directoryURL = fileURL.deletingLastPathComponent() }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { completion?(false); return }
            self.writeOriginal(to: url, completion: completion)
        }
    }
    func writeOriginal(to url: URL, completion: ((Bool) -> Void)? = nil) {
        guard !source.text.isBulkPastePending else { flashStatus("粘贴准备完成后即可保存；Esc 可取消"); completion?(false); return }
        // Saving during the debounce interval must still produce proper JSONL if
        // the pretty result draft is valid. Invalid drafts remain verbatim raw text.
        if outputSession, outputFormat == .jsonl,
           (try? ParsedDocument.parse(source.text.string, hint: .jsonl)) == nil,
           outputFullText.utf8.count <= Self.maxBytes,
           let parsed = try? ParsedDocument.parseResult(outputFullText, format: .jsonl) {
            setSourceFromResult(parsed.values.map(\.compact).joined(separator: "\n") + "\n")
        }
        if let other = tabOpening(url), other !== activeTab {
            showAlert("此文件已在其他标签中打开", "请选择其他位置保存原文。")
            completion?(false)
            return
        }
        let snapshot = source.text.string
        writing = true
        fileQueue.async {
            let result = Result { try LocalFile.write(snapshot, to: url) }
            DispatchQueue.main.async {
                self.writing = false
                switch result {
                case .success:
                    self.fileURL = url; self.savedText = snapshot; self.diskText = snapshot
                    self.updateDirty(); self.updateTitle(); self.noteRecent(url); self.scheduleRecovery()
                    self.flashStatus("已保存原文 · \(url.lastPathComponent)")
                    completion?(true)
                case .failure(let error): self.showAlert("保存失败，原文仍保留在编辑器中", error.localizedDescription); completion?(false)
                }
            }
        }
    }
    func writeExport(_ doc: ParsedDocument, format: InputFormat, to url: URL, completion: ((Bool) -> Void)? = nil) {
        guard !writing else { completion?(false); return }
        if let other = tabOpening(url), other !== activeTab {
            showAlert("此文件已在其他标签中打开", "请选择其他导出位置。")
            completion?(false)
            return
        }
        let indentation = indentSize
        writing = true
        fileQueue.async {
            let result = Result { () throws -> String in
                let text = doc.exported(as: format, indent: indentation)
                try LocalFile.write(text, to: url)
                return text
            }
            DispatchQueue.main.async {
                self.writing = false
                switch result {
                case .success(let exported):
                    if self.fileURL.map(self.fileIdentity) == self.fileIdentity(url) {
                        self.diskText = exported; self.savedText = exported; self.updateDirty(); self.scheduleRecovery()
                    }
                    self.flashStatus("已导出 \(url.lastPathComponent)"); completion?(true)
                case .failure(let error): self.showAlert("无法导出文件", error.localizedDescription); completion?(false)
                }
            }
        }
    }
    @objc func reloadFile(_ sender: Any?) {
        guard let url = fileURL, let id = activeTab?.record.id, canSwitchTabs else { return }
        fileQueue.async {
            let result = Result { try LocalFile.read(url) }
            DispatchQueue.main.async {
                guard self.activeTab?.record.id == id, self.fileURL == url, self.canSwitchTabs else { return }
                switch result {
                case .success(let text):
                    let baseline = self.savedText
                    self.confirmDiscardOrSave {
                        guard self.fileURL == url else { return }
                        // If the user saved while confirming, keep the newly written disk contents.
                        let reloadText = self.savedText == baseline ? text : self.savedText
                        self.savedText = reloadText
                        self.diskText = reloadText
                        self.collapsed.removeAll()
                        self.restoringResultLocation = nil
                        self.loadSource(reloadText)
                        self.updateDirty()
                        self.recordFileOpen(reloadText, url: url, format: self.inputHint)
                        self.scheduleRecovery(immediate: true)
                    }
                case .failure(let error): self.showAlert("无法重新载入文件", error.localizedDescription)
                }
            }
        }
    }
    func checkFileChanged() {
        guard let url = fileURL, let previous = diskText, !writing, window.attachedSheet == nil else { return }
        fileQueue.async {
            guard let current = try? LocalFile.read(url), current != previous else { return }
            DispatchQueue.main.async {
                guard self.fileURL == url else { return }
                self.flashStatus("磁盘文件已更新，可在“文件”菜单重新载入")
            }
        }
    }
    func noteRecent(_ url: URL) {
        guard !isTesting else { return }
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        refreshRecentMenu()
    }
    func refreshRecentMenu() {
        recentMenu.removeAllItems()
        for url in NSDocumentController.shared.recentDocumentURLs.prefix(12) {
            let item = NSMenuItem(title: url.lastPathComponent, action: #selector(openRecent), keyEquivalent: "")
            item.target = self; item.representedObject = url; item.toolTip = url.path
            recentMenu.addItem(item)
        }
        if recentMenu.items.isEmpty { let item = NSMenuItem(title: "暂无最近文件", action: nil, keyEquivalent: ""); item.isEnabled = false; recentMenu.addItem(item) }
        recentMenu.addItem(.separator()); menuItem(recentMenu, "清除最近记录", #selector(clearRecent))
    }
    @objc func openRecent(_ sender: NSMenuItem) { if let url = sender.representedObject as? URL { openFile(url) } }
    @objc func clearRecent(_ sender: Any?) { NSDocumentController.shared.clearRecentDocuments(sender); refreshRecentMenu() }
    func workspaceSnapshot() -> WorkspaceDraft {
        WorkspaceDraft(text: source.text.string, filePath: fileURL?.path, savedText: savedText, format: inputHint, modifiedAt: Date(), resultDraft: outputSession ? outputFullText : nil, resultFormat: outputSession ? outputFormat : nil)
    }
    func scheduleRecovery(immediate: Bool = false) {
        guard !isTesting || workspaceTestPersistence else { return }
        recoveryTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.captureActiveTab()
            let snapshot = WorkspaceSession(tabs: self.tabs.map(\.record), active: self.activeTab?.record.id)
            self.recoveryQueue.async {
                do { try self.sessionStore.saveWorkspace(snapshot) }
                catch {
                    DispatchQueue.main.async { self.detail.toolTip = "工作区恢复副本写入失败：\(error.localizedDescription)" }
                }
            }
        }
        recoveryTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + (immediate ? 0 : 0.6), execute: task)
    }

    @discardableResult func persistWorkspaceNow() -> Bool {
        guard !isTesting || workspaceTestPersistence else { return true }
        recoveryTask?.cancel()
        captureActiveTab()
        let snapshot = WorkspaceSession(tabs: tabs.map(\.record), active: activeTab?.record.id)
        do {
            try recoveryQueue.sync { try sessionStore.saveWorkspace(snapshot) }
            return true
        } catch {
            showAlert("无法保存标签恢复副本", error.localizedDescription)
            return false
        }
    }

    func restoreWorkspace() {
        if let workspace = sessionStore.loadWorkspace(), !workspace.tabs.isEmpty {
            tabs = workspace.tabs.map { record in
                var tab = record
                if let path = tab.draft.filePath, !FileManager.default.fileExists(atPath: path) {
                    let draft = tab.draft
                    tab.name = URL(fileURLWithPath: path).lastPathComponent + " · 恢复"
                    tab.draft = WorkspaceDraft(text: draft.text, filePath: nil, savedText: "", format: draft.format,
                                               modifiedAt: draft.modifiedAt, resultDraft: draft.resultDraft, resultFormat: draft.resultFormat)
                    tab.revision = UUID()
                }
                return WorkspaceTab(tab)
            }
            if let tab = tabs.first(where: { $0.record.id == workspace.active }) ?? tabs.first {
                activateTab(tab, captureCurrent: false)
                checkFileChanged()
            }
        } else if !sessionStore.hasWorkspace, let draft = sessionStore.loadLegacyDraft() {
            restoreDraft(draft)
            scheduleRecovery(immediate: true)
        }
    }

    func restoreDraft(_ draft: WorkspaceDraft) {
        fileURL = draft.filePath.map { URL(fileURLWithPath: $0) }; savedText = draft.savedText; diskText = draft.savedText
        var text = draft.text
        if draft.text == draft.savedText, let url = fileURL, let fresh = try? LocalFile.read(url) {
            text = fresh; savedText = fresh; diskText = fresh
        }
        if let url = fileURL, !FileManager.default.fileExists(atPath: url.path) { fileURL = nil; savedText = ""; diskText = nil }
        formatPicker.selectItem(at: [InputFormat.auto, .json, .jsonl].firstIndex(of: draft.format) ?? 0)
        loadSource(text); updateDirty(); updateTitle()
        if let result = draft.resultDraft, text == draft.text {
            pending?.cancel(); generation += 1
            outputSession = true; outputFormat = draft.resultFormat ?? .json
            outputFullText = result; output.text.string = result; collapsed.removeAll()
            validateResultDraft(sourceOverride: text)
        }
        if dirty { restoring = true }
    }
}
