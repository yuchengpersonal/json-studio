import AppKit

extension AppDelegate {
    @objc func showHistory(_ sender: Any?) {
        if historyPopover.isShown { historyPopover.performClose(nil); return }
        let panel = HistoryPanel()
        panel.onOpen = { [weak self] in self?.openHistory($0) }
        panel.onRemove = { [weak self] entry in
            self?.updateHistory { try $0.remove(entry.id) }
        }
        panel.onClear = { [weak self] in self?.confirmClearHistory() }
        historyPopover.contentViewController = panel
        historyPopover.behavior = .transient
        panel.update(historyEntries)
        historyPopover.show(relativeTo: tabBar.historyButton.bounds, of: tabBar.historyButton, preferredEdge: .maxY)
        updateHistory { _ in }
    }

    func recordPaste(_ text: String, replacesDocument: Bool) {
        guard !text.isEmpty else { return }
        if replacesDocument, fileURL == nil, let activeTab, activeTab.record.name.hasPrefix("未命名") {
            let preview = ImportHistoryEntry.makePreview(text)
            activeTab.record.name = tabPreviewName(preview)
            updateTitle()
            scheduleRecovery()
        }
        let hint = replacesDocument ? inputHint : .auto
        updateHistory { try $0.record(text, origin: .paste, format: hint) }
    }

    func recordFileOpen(_ text: String, url: URL, format: InputFormat) {
        updateHistory { try $0.record(text, origin: .file, path: url.path, format: format) }
    }

    func openHistory(_ entry: ImportHistoryEntry) {
        let testingStore = historyTestStore
        guard !isTesting || testingStore != nil else { return }
        historyPopover.performClose(nil)
        historyQueue.async {
            let result = Result { try (testingStore ?? self.historyStore).text(for: entry.id) }
            DispatchQueue.main.async {
                switch result {
                case .success(let text):
                    let title = entry.origin == .file ? entry.title + " · 快照" : self.tabPreviewName(entry.title)
                    self.addTab(self.makeTab(text: text, format: entry.format, name: title), reusingEmpty: true)
                case .failure(let error):
                    self.showAlert("无法打开历史记录", error.localizedDescription)
                }
            }
        }
    }

    private func tabPreviewName(_ preview: String) -> String {
        preview.count > 42 ? String(preview.prefix(41)) + "…" : preview
    }

    func updateHistory(_ action: @escaping (ImportHistoryStore) throws -> Void) {
        let testingStore = historyTestStore
        guard !isTesting || testingStore != nil else { return }
        historyQueue.async {
            let store = testingStore ?? self.historyStore
            do {
                try action(store)
                let entries = store.entries
                DispatchQueue.main.async {
                    self.historyEntries = entries
                    if self.historyPopover.isShown {
                        (self.historyPopover.contentViewController as? HistoryPanel)?.update(entries)
                    }
                }
            } catch {
                DispatchQueue.main.async { self.flashStatus("历史记录操作失败：\(error.localizedDescription)") }
            }
        }
    }

    private func confirmClearHistory() {
        historyPopover.performClose(nil)
        let prompt = productAlert()
        prompt.messageText = "清空导入历史？"
        prompt.informativeText = "已记录的文件和粘贴快照将从本机移除。"
        prompt.addButton(withTitle: "取消")
        let clear = prompt.addButton(withTitle: "清空历史")
        clear.hasDestructiveAction = true
        prompt.beginSheetModal(for: window) { [weak self] result in
            if result == .alertSecondButtonReturn { self?.updateHistory { try $0.clear() } }
        }
    }
}
