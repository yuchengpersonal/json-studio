import AppKit

extension AppDelegate {
    func runStabilityChecks(root: URL, check: @escaping (Bool, String) -> Void, completion: @escaping () -> Void) {
        let clipboard = NSPasteboard.general.pasteboardItems?.map { item -> NSPasteboardItem in
            let result = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { result.setData(data, forType: type) } }
            return result
        } ?? []
        let row = #"{"name":"\u521d\u59cb","id":42,"text":"line\n\n"# + String(repeating: "content ", count: 30) + #"","ok":true}"#
        let large = "[" + Array(repeating: row, count: 3_000).joined(separator: ",") + "]"
        var failed = false
        func wait(_ label: String, until condition: @escaping () -> Bool, then: @escaping () -> Void) {
            let start = ProcessInfo.processInfo.systemUptime
            func poll() {
                if condition() { then(); return }
                if ProcessInfo.processInfo.systemUptime - start > 30 { check(false, label + " completes"); failed = true; finish(); return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { poll() }
            }
            poll()
        }
        func ready() -> Bool { document != nil && !presentationPending && !source.text.isBulkPastePending }
        func load(_ text: String) {
            formatPicker.selectItem(at: 0); loadSource(text); pending?.cancel(); generation += 1
            finishParse(Result { try ParsedDocument.parse(text) }, source: text)
        }
        func finish() {
            source.text.cancelBulkPaste(); cancelPresentation()
            let text = (try? String(contentsOf: root.appendingPathComponent("samples/reading.json"), encoding: .utf8)) ?? "{}"
            load(text); setReadingMode(true)
            NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects(clipboard)
            dirty = false; window.isDocumentEdited = false
            completion()
        }
        var stages: [(@escaping () -> Void) -> Void] = []
        stages.append { next in
            self.loadSource(""); self.pending?.cancel(); self.generation += 1
            self.setReadingMode(true)
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(large, forType: .string)
            self.source.text.pasteAsPlainText(nil)
            check(self.source.text.isBulkPastePending && self.source.text.string.isEmpty, "large paste prepares atomically off the UI thread")
            check(self.applicationShouldTerminate(NSApp) == .terminateCancel && !self.windowShouldClose(self.window), "pending paste protects close and quit")
            self.source.text.cancelOperation(nil)
            check(!self.source.text.isBulkPastePending && self.source.text.isEditable && self.source.text.string.isEmpty, "Escape cancels pending paste without changing input")
            self.source.text.pasteAsPlainText(nil)
            wait("bulk paste", until: ready) {
                check(self.source.text.string == large && self.source.text.selectedRange().location == 0, "large paste preserves every byte and opens at the beginning")
                check(self.output.text.string.contains("初始"), "large pasted Unicode automatically enters reading view")
                self.source.text.undoManager?.undo()
                check(self.source.text.string.isEmpty, "one undo removes the entire asynchronous paste")
                self.source.text.undoManager?.redo()
                wait("bulk paste redo", until: ready) {
                    check(self.source.text.string == large, "paste redo restores the complete original text")
                    self.source.text.setSelectedRange(NSRange(location: self.source.text.string.utf16.count, length: 0))
                    self.source.text.insertText(" ", replacementRange: self.source.text.selectedRange())
                    self.source.text.undoManager?.undo()
                    check(self.source.text.string == large, "native typing undo works after the pasted text-system swap")
                    self.source.text.undoManager?.undo()
                    check(self.source.text.string.isEmpty, "paste undo still works after native typing undo")
                    self.source.text.undoManager?.redo()
                    wait("mixed undo redo", until: ready, then: next)
                }
            }
        }
        stages.append { next in
            let original = "{\"payload\":null}"
            load(original)
            self.source.text.selectAll(nil)
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(large, forType: .string)
            self.source.text.pasteAsPlainText(nil)
            check(self.source.text.isBulkPastePending && self.source.text.string == original, "large full replacement keeps the current document usable until ready")
            wait("large full replacement", until: ready) {
                check(self.source.text.string == large, "large selected-document paste preserves complete input")
                self.source.text.undoManager?.undo()
                check(self.source.text.string == original, "large replacement undo restores the previous document")
                let range = (original as NSString).range(of: "null")
                self.source.text.setSelectedRange(range)
                self.source.text.pasteAsPlainText(nil)
                wait("large partial replacement", until: ready) {
                    check(self.source.text.string == "{\"payload\":" + large + "}", "large paste into an existing field preserves surrounding JSON")
                    check(self.source.text.selectedRange().location == range.location + large.utf16.count, "large partial paste places the caret after inserted content")
                    self.source.text.undoManager?.undo()
                    check(self.source.text.string == original && self.source.text.selectedRange() == range, "partial paste undo restores text and selection")
                    load(large)
                    wait("restore large test document", until: ready, then: next)
                }
            }
        }
        stages.append { next in
            for _ in 0..<12 { self.setReadingMode(false); self.setReadingMode(true) }
            self.setReadingMode(false)
            wait("rapid mode switching", until: ready) {
                check(!self.readingMode && self.output.text.isEditable && self.output.text.string == self.outputFullText, "rapid mode switches apply only the latest complete JSON view")
                self.setReadingMode(true)
                for i in 0..<12 { self.toggle("0/\(i)"); self.expandAll(nil) }
                wait("rapid folding", until: ready) {
                    check(self.collapsed.isEmpty && self.output.text.string.contains("初始"), "rapid fold and expand cannot apply an obsolete collapsed snapshot")
                    check(self.presentationStore.cache.count <= 4, "presentation cache retains at most two expanded modes and one folded state per mode")
                    self.setFontSize(14); self.setFontSize(13)
                    wait("font cache invalidation", until: ready) {
                        check(self.output.text.font?.pointSize == 13, "cancelled font preparation cannot overwrite current font size")
                        next()
                    }
                }
            }
        }
        stages.append { next in
            self.toggle("0/0")
            self.loadSource("{\"latest\":\"正确\"}")
            wait("new source supersedes rendering", until: ready) {
                check(self.output.text.string.contains("正确") && !self.output.text.string.contains("content "), "new document supersedes pending large-document rendering")
                load("{")
                check(self.document == nil && self.output.text.string.isEmpty, "invalid input clears the visible view and presentation cache")
                load("{\"latest\":\"正确\"}")
                check(self.output.text.string.contains("正确"), "same valid document after an error cannot reuse a cleared native view")
                self.loadSource(""); self.pending?.cancel(); self.generation += 1
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(large, forType: .string)
                self.source.text.pasteAsPlainText(nil)
                self.loadSource("{\"newFile\":true}")
                wait("cancel paste on new file", until: ready) {
                    check(self.source.text.string == "{\"newFile\":true}", "opening new input cancels older asynchronous paste")
                    next()
                }
            }
        }
        stages.append { next in
            self.setReadingMode(false)
            let plain = #"{"name":"纯文本","n":9007199254740993123456789}"#
            let rich = NSAttributedString(string: plain, attributes: [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.red])
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(plain, forType: .string)
            if let rtf = rich.rtf(from: NSRange(location: 0, length: rich.length), documentAttributes: [:]) { NSPasteboard.general.setData(rtf, forType: .rtf) }
            self.window.makeFirstResponder(self.output.text)
            self.output.text.setSelectedRange(NSRange(location: 0, length: self.output.text.string.utf16.count))
            self.output.text.paste(nil)
            wait("plain JSON paste", until: ready) {
                check(self.source.text.string == plain && self.outputFullText == plain, "formatted clipboard content imports only plain JSON without precision loss")
                self.output.text.selectAll(nil); self.output.text.copy(nil)
                check(NSPasteboard.general.string(forType: .string) == plain && NSPasteboard.general.data(forType: .rtf) == nil, "JSON selection copy exports only plain text")
                self.output.text.cut(nil)
                check(self.output.text.string.isEmpty && self.source.text.string.isEmpty, "plain JSON cut preserves synchronized editing")
                self.output.text.resultUndoManager?.undo()
                wait("JSON cut undo", until: ready) {
                    check(self.output.text.string == plain && self.source.text.string == plain, "plain JSON cut undo restores both panes")
                    self.window.makeFirstResponder(self.source.text)
                    self.findText(nil); self.find(.hideFindInterface)
                    self.setReadingMode(true); self.window.makeFirstResponder(self.output.text); self.lastEditor = self.output.text
                    self.findText(nil)
                    check(self.output.scroll.isFindBarVisible, "find bar remains usable after cached view replacement")
                    self.find(.hideFindInterface)
                    next()
                }
            }
        }
        stages.append { next in
            let original = "{\"text\":\"é\",\"n\":42}"
            load(original)
            self.source.text.setSelectedRange((original as NSString).range(of: "é"))
            self.source.text.insertText("e\u{0301}", replacementRange: self.source.text.selectedRange())
            wait("equivalent Unicode edit", until: { ready() && self.source.text.syntaxHighlighter.isReady }) {
                let expected = JSONSyntax.tokens(in: self.source.text.string)
                check(self.source.text.syntaxHighlighter.tokens.map(\.range) == expected.map(\.range), "canonically equivalent Unicode edits still refresh exact UTF-16 syntax ranges")
                next()
            }
        }
        func run(_ index: Int) {
            guard !failed, index < stages.count else { finish(); return }
            let stage = stages[index]
            stage { run(index + 1) }
        }
        run(0)
    }
}
