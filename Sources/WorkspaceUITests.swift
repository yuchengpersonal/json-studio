import AppKit

extension AppDelegate {
    func runWorkspaceChecks(root: URL, evidence: URL, check: @escaping (Bool, String) -> Void, completion: @escaping () -> Void) {
        let fixture = root.appendingPathComponent("build/WorkspaceUI-" + UUID().uuidString)
        try! FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        let clipboard: [NSPasteboardItem] = NSPasteboard.general.pasteboardItems?.map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        } ?? []
        let sample = #"{"alpha":{"nested":1},"note":"first paste 😀"}"#
        let file = fixture.appendingPathComponent("records.jsonl")
        let fileText = "\u{FEFF}{\"id\":1}\r\n{\"id\":2}\r\n"
        let otherFile = fixture.appendingPathComponent("secondary.json")
        try! LocalFile.write(fileText, to: file)
        try! LocalFile.write(#"{"file":true}"#, to: otherFile)
        let testStore = SessionStore(directory: fixture.appendingPathComponent("local-data"))
        sessionStore = testStore
        historyTestStore = ImportHistoryStore(directory: testStore.directory.appendingPathComponent("history"))
        setReadingMode(true)
        let seed = makeTab(name: "未命名")
        tabs = [seed]
        activateTab(seed, captureCurrent: false)
        var stages: [(@escaping () -> Void) -> Void] = []
        var fileTabID: UUID?
        var lastTabID: UUID?
        var fileEntry: ImportHistoryEntry?
        var finished = false

        func finish() {
            guard !finished else { return }
            finished = true
            workspaceTestPersistence = false
            recoveryTask?.cancel()
            historyPopover.performClose(nil)
            historyQueue.sync {}
            recoveryQueue.sync {}
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects(clipboard)
            try? FileManager.default.removeItem(at: fixture)
            completion()
        }

        func wait(_ name: String, until ready: @escaping () -> Bool, then: @escaping () -> Void) {
            let deadline = ProcessInfo.processInfo.systemUptime + 12
            func poll() {
                if ready() { then() }
                else if ProcessInfo.processInfo.systemUptime > deadline { check(false, name + " completes"); finish() }
                else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: poll) }
            }
            poll()
        }

        func capture(_ window: NSWindow?, named name: String) {
            guard let window else { return }
            window.displayIfNeeded()
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-o", "-l", String(window.windowNumber), evidence.appendingPathComponent(name + ".png").path]
            do { try process.run(); process.waitUntilExit(); check(process.terminationStatus == 0, "native screenshot " + name) }
            catch { check(false, "native screenshot " + name + ": " + String(describing: error)) }
        }

        stages.append { next in
            self.window.makeFirstResponder(self.source.text)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(sample, forType: .string)
            self.source.text.paste(nil)
            wait("paste history and parsing", until: { self.historyEntries.count == 1 && self.document != nil }) {
                self.toggle("0/0")
                let position = NSRange(location: 3, length: 2)
                self.source.text.setSelectedRange(position)
                self.newDocument(nil)
                check(self.tabs.count == 2 && self.source.text.string.isEmpty && !self.dirty, "new tab leaves a dirty input open and starts empty")
                self.previousTab(nil)
                check(self.source.text.string == sample && self.source.text.selectedRange() == position && self.dirty, "returning to a tab restores its source and selection")
                check(self.source.text.undoManager?.canUndo == true, "native source undo survives switching tabs")
                wait("restore folded output", until: { self.output.text.string.contains("…") }) {
                    check(self.readingMode && self.collapsed == ["0/0"], "mode and folds are local to the tab")
                    self.undoEdit(nil)
                    check(self.source.text.string.isEmpty, "undo after a tab switch changes only the current buffer")
                    self.redoEdit(nil)
                    check(self.source.text.string == sample, "redo after a tab switch restores the buffer")
                    self.nextTab(nil)
                    self.setReadingMode(false)
                    self.openFiles([file, otherFile])
                    next()
                }
            }
        }

        stages.append { next in
            wait("multiple file open", until: { self.tabs.count == 3 && self.historyEntries.count == 3 && self.fileURL == otherFile }) {
                fileTabID = self.tabOpening(file)?.record.id
                check(fileTabID != nil, "opening multiple files creates separate tabs and reuses a pristine starter tab")
                self.openFile(file)
                wait("reselect already open file", until: { self.fileURL == file && self.document != nil }) {
                    check(self.tabs.count == 3 && self.source.text.string == fileText && self.document?.format == .jsonl,
                          "opening a duplicate path focuses its existing JSONL tab")
                    self.selectTab(seed.record.id)
                    check(self.readingMode && self.source.text.string == sample, "switching another tab's mode does not change the original tab")
                    self.window.setContentSize(NSSize(width: 1040, height: 620))
                    self.fitWindowToScreen()
                    self.split.setPosition(self.split.bounds.width / 2, ofDividerAt: 0)
                    self.applyTheme(1)
                    wait("tab layout", until: { self.document != nil && !self.presentationPending }) {
                        capture(self.window, named: "workspace-tabs-light")
                        self.showHistory(nil)
                        wait("history popover", until: { self.historyPopover.isShown && self.historyPopover.contentViewController?.view.window != nil }) {
                            let panel = self.historyPopover.contentViewController as? HistoryPanel
                            check(panel?.visibleEntries.count == 3 && panel?.table.numberOfRows == 3, "history popover lists clipboard and file imports")
                            capture(panel?.view.window, named: "workspace-history-light")
                            panel?.search.stringValue = "first paste"
                            if let search = panel?.search { panel?.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search)) }
                            check(panel?.visibleEntries.map(\.origin) == [.paste], "history search filters rows by clipboard preview")
                            fileEntry = self.historyEntries.first { $0.path == file.path }
                            next()
                        }
                    }
                }
            }
        }

        stages.append { next in
            guard let fileEntry, let fileTabID else { check(false, "file entry available"); finish(); return }
            try! LocalFile.write("null", to: file)
            self.openHistory(fileEntry)
            wait("snapshot in new tab", until: { self.tabs.count == 4 && self.activeTab?.record.id != seed.record.id }) {
                check(self.fileURL == nil && self.source.text.string.utf8.elementsEqual(fileText.utf8) && self.inputHint == .jsonl,
                      "opening history restores exact old file bytes without touching the file or original tab")
                check((try? LocalFile.read(file)) == "null" && self.tabOpening(file)?.record.id == fileTabID,
                      "history uses a detached document even when the file on disk changes")
                self.closeActiveTab(nil)
                wait("dirty close prompt", until: { self.window.attachedSheet != nil }) {
                    if let sheet = self.window.attachedSheet { self.window.endSheet(sheet, returnCode: .alertThirdButtonReturn) }
                    wait("cancel close", until: { self.window.attachedSheet == nil }) {
                        check(self.tabs.count == 4 && self.source.text.string == fileText, "canceling close leaves dirty tab and data intact")
                        self.closeActiveTab(nil)
                        wait("second close prompt", until: { self.window.attachedSheet != nil }) {
                            if let sheet = self.window.attachedSheet { self.window.endSheet(sheet, returnCode: .alertSecondButtonReturn) }
                            wait("discard tab", until: { self.window.attachedSheet == nil && self.tabs.count == 3 }) {
                                check(self.historyEntries.count == 3, "discarding one tab leaves other tabs and import history available")
                                self.newDocument(nil)
                                lastTabID = self.activeTab?.record.id
                                self.source.text.insertText(#"{"result":true}"#, replacementRange: NSRange(location: 0, length: 0))
                                self.setReadingMode(false)
                                next()
                            }
                        }
                    }
                }
            }
        }

        stages.append { next in
            wait("new editable output", until: { self.document != nil && self.output.text.isEditable }) {
                let invalid = "{\"unfinished\":"
                self.window.makeFirstResponder(self.output.text)
                self.output.text.insertText(invalid, replacementRange: NSRange(location: 0, length: self.output.text.string.utf16.count))
                self.output.text.setSelectedRange(NSRange(location: 5, length: 0))
                self.selectTab(seed.record.id)
                if let lastTabID { self.selectTab(lastTabID) }
                wait("restore invalid output draft", until: { self.outputIssue }) {
                    check(self.outputFullText == invalid && self.output.text.selectedRange().location == 5 && !self.readingMode,
                          "switching tabs restores an incomplete right-pane draft and its cursor")
                    check(self.output.text.resultUndoManager?.canUndo == true, "result undo remains scoped to its tab")
                    self.workspaceTestPersistence = true
                    check(self.persistWorkspaceNow(), "complete workspace writes to an isolated recovery directory")
                    let recovered = SessionStore(directory: self.sessionStore.directory).loadWorkspace()
                    check(recovered?.active == lastTabID && recovered?.tabs.count == 4 && recovered?.tabs.first?.draft.text == sample,
                          "disk recovery remembers multiple tabs and the active one")
                    self.restoreWorkspace()
                    check(self.activeTab?.record.id == lastTabID && self.output.text.string == invalid, "restoring workspace reopens all drafts at the last active tab")
                    self.applyTheme(2)
                    self.window.setContentSize(NSSize(width: 820, height: 460))
                    self.split.setPosition(410, ofDividerAt: 0)
                    wait("restored dark result validation", until: { self.outputIssue }) {
                        capture(self.window, named: "workspace-tabs-compact-dark")
                        next()
                    }
                }
            }
        }

        stages.append { next in
            self.window.setContentSize(NSSize(width: 820, height: 460))
            self.fitWindowToScreen()
            while self.tabs.count < 8 { self.newDocument(nil) }
            self.tabBar.layoutSubtreeIfNeeded()
            self.refreshTabs(revealActive: true)
            wait("overflow tab layout", until: {
                guard let scroll = self.tabBar.subviews.compactMap({ $0 as? NSScrollView }).first,
                      let bar = self.tabBar.subviews.compactMap({ $0 as? TabScrollbar }).first,
                      let row = scroll.documentView?.subviews.compactMap({ $0 as? NSStackView }).first else { return false }
                return scroll.contentSize.height >= 38.5 && !bar.isHidden && bar.knobRect.width > 0 && row.frame.height == 29
            }) {
                guard let scroll = self.tabBar.subviews.compactMap({ $0 as? NSScrollView }).first,
                      let bar = self.tabBar.subviews.compactMap({ $0 as? TabScrollbar }).first,
                      let track = scroll.documentView,
                      let row = track.subviews.compactMap({ $0 as? NSStackView }).first,
                      let last = row.arrangedSubviews.last else {
                    check(false, "overflow tab strip exposes its scrollbar")
                    finish()
                    return
                }
                let visible = scroll.documentVisibleRect
                let lastInTrack = last.convert(last.bounds, to: track)
                check(visible.height >= row.frame.height && row.frame.minY >= visible.minY && row.frame.maxY <= visible.maxY,
                      "overflow keeps the full tab height visible without clipping")
                let rowInBar = row.convert(row.bounds, to: self.tabBar)
                let barInBar = bar.convert(bar.bounds, to: self.tabBar)
                check(barInBar.maxY <= rowInBar.minY + 0.5, "tab scrollbar stays below the tab row")
                check(visible.contains(lastInTrack), "selecting the last tab reveals it at the end of the strip")

                let clip = scroll.contentView
                clip.scroll(to: NSPoint(x: 0, y: clip.bounds.origin.y))
                scroll.reflectScrolledClipView(clip)
                bar.sync()
                check(bar.knobRect.minX <= 1, "tab scrollbar knob follows the start offset")

                func mouse(_ type: NSEvent.EventType, _ point: NSPoint) -> NSEvent {
                    NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: self.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                }
                let knobPoint = bar.convert(NSPoint(x: bar.knobRect.midX, y: bar.knobRect.midY), to: nil)
                let draggedPoint = bar.convert(NSPoint(x: min(bar.bounds.maxX - 1, bar.knobRect.midX + 140), y: bar.knobRect.midY), to: nil)
                bar.mouseDown(with: mouse(.leftMouseDown, knobPoint))
                bar.mouseDragged(with: mouse(.leftMouseDragged, draggedPoint))
                bar.mouseUp(with: mouse(.leftMouseUp, draggedPoint))
                check(clip.bounds.origin.x > 0 && bar.knobRect.minX > 0, "dragging the tab scrollbar scrolls the tabs")

                if let first = self.tabs.first {
                    self.selectTab(first.record.id)
                    wait("first tab reveal", until: { clip.bounds.origin.x <= 1 }) {
                        check(bar.knobRect.minX <= 1, "switching to the first tab updates the scrollbar")
                        if let lastID = self.tabs.last?.record.id {
                            self.selectTab(lastID)
                            wait("last tab reveal", until: { clip.bounds.origin.x > 1 }) {
                                let revealVisible = scroll.documentVisibleRect
                                check(revealVisible.contains(last.convert(last.bounds, to: track)), "switching to the last tab scrolls it into view")
                                self.tabBar.layoutSubtreeIfNeeded()
                                capture(self.window, named: "workspace-tabs-overflow")
                                next()
                            }
                        } else { finish() }
                    }
                } else { finish() }
            }
        }

        func run(_ index: Int) {
            guard index < stages.count else { finish(); return }
            let stage = stages[index]
            stage { run(index + 1) }
        }
        run(0)
    }
}
