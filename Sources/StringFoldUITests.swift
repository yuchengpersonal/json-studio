import AppKit

extension AppDelegate {
    func runFoldPositionChecks() {
        let longValue = #"\u521d 始\n"# + String(repeating: #"中文内容与换行\nwrapped text "#, count: 16)
        let records = (0..<360).map { index in
            "{\"id\":\(index),\"payload\":\"\(longValue)\",\"children\":[\(index),true],\"literal\":\"…\"}"
        }
        let sample = "[\n" + records.joined(separator: ",\n") + "\n]"
        let object = "0/260", tail = "0/359"
        var passed = true
        func check(_ condition: Bool, _ label: String) {
            if !condition { passed = false }
            FileHandle.standardOutput.write(Data(((condition ? "PASS " : "FAIL ") + label + "\n").utf8))
        }
        func wait(_ then: @escaping () -> Void) {
            let deadline = ProcessInfo.processInfo.systemUptime + 10
            func poll() {
                if self.document != nil && !self.presentationPending {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.23) {
                        if self.presentationPending { poll() } else { then() }
                    }
                } else if ProcessInfo.processInfo.systemUptime < deadline {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: poll)
                } else {
                    check(false, "folded presentation is ready")
                    exit(EXIT_FAILURE)
                }
            }
            poll()
        }
        func row(_ path: String) -> (offset: Int, y: CGFloat)? {
            let ruler = output.ruler, editor = output.text
            guard let marker = ruler.foldMarkers.first(where: { $0.path == path }),
                  let layout = editor.layoutManager else { return nil }
            let offset = ruler.lineIndex.starts[marker.line]
            let glyph = layout.glyphIndexForCharacter(at: offset)
            let y = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + editor.textContainerOrigin.y
            return (offset, ruler.convert(NSPoint(x: 0, y: y), from: editor).y)
        }
        func click(_ point: NSPoint, in view: NSView) {
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: view.convert(point, to: nil),
                                           modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            view.mouseDown(with: event)
        }
        func position(_ path: String, then: @escaping () -> Void) {
            guard let target = row(path) else { check(false, "find fold row \(path)"); exit(EXIT_FAILURE) }
            output.text.scrollRangeToVisible(NSRange(location: target.offset, length: 0))
            guard let placed = row(path) else { exit(EXIT_FAILURE) }
            let clip = output.scroll.contentView
            var bounds = clip.bounds
            bounds.origin.y += placed.y - 115
            clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
            output.scroll.reflectScrolledClipView(clip)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: then)
        }
        func toggleRow(_ path: String, folded: Bool, label: String, preview: String?, then: @escaping () -> Void) {
            guard let before = row(path), before.y >= 0, before.y + editorLineHeight <= output.ruler.bounds.height else {
                check(false, label + " starts with the target row visible"); then(); return
            }
            window.displayIfNeeded()
            if let preview {
                let editor = output.text
                let text = editor.string as NSString
                let rowRange = text.lineRange(for: NSRange(location: before.offset, length: 0))
                let previewRange = text.range(of: preview, options: [], range: rowRange)
                guard previewRange.location != NSNotFound, let layout = editor.layoutManager, let container = editor.textContainer else {
                    check(false, label + " has a visible ellipsis"); then(); return
                }
                let ellipsis = text.range(of: "…", options: [], range: previewRange)
                let glyphs = layout.glyphRange(forCharacterRange: ellipsis, actualCharacterRange: nil)
                let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
                click(NSPoint(x: rect.midX + editor.textContainerOrigin.x, y: rect.midY + editor.textContainerOrigin.y), in: editor)
            } else {
                let ruler = output.ruler
                click(NSPoint(x: ruler.bounds.width - 12, y: before.y + editorLineHeight / 2), in: ruler)
            }
            wait {
                let marker = self.output.ruler.foldMarkers.first { $0.path == path }
                let after = row(path)?.y ?? -.infinity
                check(marker?.collapsed == folded && abs(after - before.y) <= 1,
                      "\(label) keeps the clicked row in place (\(before.y) → \(after))")
                then()
            }
        }
        func runMode(_ reading: Bool, then: @escaping () -> Void) {
            let mode = reading ? "Reading" : "JSON"
            setReadingMode(reading)
            wait {
                guard let string = self.output.stringProjection?.regions.dropFirst(260).first?.id else {
                    check(false, mode + " has a foldable string"); then(); return
                }
                let steps: [(path: String, folded: Bool, label: String, preview: String?)] = [
                    ("0", true, "root array collapse", nil),
                    ("0", false, "root array ellipsis expand", "[ … ]"),
                    (object, true, "object collapse", nil),
                    (object, false, "object ellipsis expand", "{ … }"),
                    (string, true, "long string collapse", nil),
                    (object + "/2", true, "nested array collapse", nil),
                    (object + "/2", false, "nested array ellipsis expand after a folded string", "[ … ]"),
                    (string, false, "long string ellipsis expand", "…"),
                    (tail, true, "last object collapse", nil),
                    (tail, false, "last object ellipsis expand", "{ … }"),
                ]
                // Keep the cursor at the start to distinguish it from the clicked row.
                self.output.text.setSelectedRange(NSRange(location: 0, length: 0))
                func run(_ index: Int) {
                    guard index < steps.count else { then(); return }
                    let step = steps[index]
                    position(step.path) {
                        toggleRow(step.path, folded: step.folded, label: mode + " " + step.label, preview: step.preview) {
                            run(index + 1)
                        }
                    }
                }
                run(0)
            }
        }
        window.setContentSize(NSSize(width: 1068, height: 843))
        fitWindowToScreen()
        window.contentView?.layoutSubtreeIfNeeded()
        split.setPosition(split.bounds.width / 2, ofDividerAt: 0)
        loadSource(sample)
        source.text.isEditable = false
        runMode(false) {
            runMode(true) {
                check(self.source.text.string == sample, "folding preserves the complete source")
                if !passed { exit(EXIT_FAILURE) }
                NSApp.terminate(nil)
            }
        }
    }

    func runStringFoldChecks(root: URL, check: @escaping (Bool, String) -> Void, completion: @escaping () -> Void) {
        let sample = try! String(contentsOf: root.appendingPathComponent("samples/string-folds.json"), encoding: .utf8)
        let expected = try! JSONSerialization.jsonObject(with: Data(sample.utf8)) as! [String: Any]
        let summary = expected["summary"] as! String
        let markdown = (expected["data"] as! [String: Any])["markdown"] as! String
        let audit = root.appendingPathComponent("build/ui-evidence")
        let clipboard = NSPasteboard.general.pasteboardItems?.map { item -> NSPasteboardItem in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        } ?? []
        var canonical = "", summaryID = "", nestedID = ""
        var completed = false
        func finish() {
            guard !completed else { return }; completed = true
            NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects(clipboard)
            self.dirty = false; self.window.isDocumentEdited = false
            completion()
        }
        func ready() -> Bool { self.document != nil && !self.presentationPending }
        func wait(_ label: String, until condition: @escaping () -> Bool = ready, then: @escaping () -> Void) {
            let start = ProcessInfo.processInfo.systemUptime
            func poll() {
                if completed { return }
                if condition() { then(); return }
                guard ProcessInfo.processInfo.systemUptime - start < 30 else { check(false, label + " completes"); finish(); return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { poll() }
            }
            poll()
        }
        func select(_ field: String) {
            let range = (self.output.text.string as NSString).range(of: "\"\(field)\":")
            check(range.location != NSNotFound, "fold fixture field \(field) is visible")
            guard range.location != NSNotFound else { return }
            self.window.makeFirstResponder(self.output.text); self.lastEditor = self.output.text
            self.output.text.setSelectedRange(NSRange(location: range.location, length: 0))
        }
        func capture(_ name: String, then: @escaping () -> Void) {
            self.window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                self.window.displayIfNeeded()
                let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                process.arguments = ["-x", "-o", "-l", String(self.window.windowNumber), audit.appendingPathComponent(name + ".png").path]
                do { try process.run(); process.waitUntilExit(); check(process.terminationStatus == 0, "capture string folding \(name)") }
                catch { check(false, "capture string folding \(name)") }
                then()
            }
        }
        func clickGutter(_ id: String) {
            guard let marker = self.output.ruler.foldMarkers.first(where: { $0.path == id }) else { check(false, "string has a gutter marker"); return }
            let start = self.output.ruler.lineIndex.starts[marker.line]
            self.output.text.scrollRangeToVisible(NSRange(location: start, length: 0))
            self.window.displayIfNeeded()
            let layout = self.output.text.layoutManager!
            let glyph = layout.glyphIndexForCharacter(at: start)
            let fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let point = self.output.ruler.convert(NSPoint(x: 0, y: fragment.midY + self.output.text.textContainerOrigin.y), from: self.output.text)
            let windowPoint = self.output.ruler.convert(NSPoint(x: self.output.ruler.bounds.width - 12, y: point.y), to: nil)
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: windowPoint, modifierFlags: [], timestamp: 0, windowNumber: self.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            self.output.ruler.mouseDown(with: event)
        }
        var stages: [(@escaping () -> Void) -> Void] = []
        stages.append { next in
            self.setReadingMode(true); self.formatPicker.selectItem(at: 0)
            self.loadSource(sample); self.pending?.cancel(); self.generation += 1
            self.finishParse(Result { try ParsedDocument.parse(sample) }, source: sample)
            self.fileURL = nil; self.savedText = sample; self.diskText = nil; self.updateDirty(); self.updateTitle()
            self.applyTheme(1)
            self.window.setContentSize(NSSize(width: 1440, height: 1024)); self.fitWindowToScreen(); self.split.setPosition(self.split.bounds.width / 2, ofDividerAt: 0)
            wait("initial string folding fixture") {
                canonical = self.outputFullText
                check(self.output.actions.arrangedSubviews.compactMap { ($0 as? NSButton)?.title } == ["复制 JSON", "导出"], "result toolbar contains no global fold or unfold buttons")
                check(self.output.text.string.contains("This synthetic example") && self.collapsedStrings.isEmpty, "multiline strings start expanded")
                select("summary"); summaryID = self.currentFoldTarget() ?? ""
                check(summaryID.hasPrefix("s:"), "current-field command resolves the summary string instead of its parent")
                capture("08-strings-expanded") {
                    clickGutter(summaryID)
                    wait("gutter string fold") {
                        check(self.collapsedStrings.contains(summaryID) && self.output.text.string.contains("**Sample Overview** …\""), "real gutter click folds summary into heading and ellipsis")
                        check(!self.output.text.string.contains("This synthetic example") && self.output.text.string.contains("\"tail\""), "fold hides only summary body and retains following fields")
                        check(self.outputFullText == canonical && self.source.text.string == sample && !self.dirty && self.output.text.resultUndoManager?.canUndo == false, "string folding changes no source, data, dirty state or undo history")
                        next()
                    }
                }
            }
        }
        stages.append { next in
            let value = self.output.stringProjection!.regions.first { $0.id == summaryID }!
            self.output.text.setSelectedRange(NSRange(location: value.display.location + 1, length: 0))
            self.copyStringContent(nil)
            check(NSPasteboard.general.string(forType: .string) == summary, "folded reading string copies the complete decoded body")
            self.copyResult(nil)
            let copied = try? JSONSerialization.jsonObject(with: Data((NSPasteboard.general.string(forType: .string) ?? "").utf8)) as? [String: Any]
            check(copied?["summary"] as? String == summary, "copy JSON includes hidden multiline string data")
            self.setReadingMode(false)
            wait("folded JSON mode") {
                check(self.collapsedStrings.contains(summaryID) && self.output.text.isEditable && !self.output.text.string.contains("This synthetic example"), "reading to JSON preserves the individual string fold")
                let region = self.output.stringProjection!.regions.first { $0.id == summaryID }!
                self.output.text.setSelectedRange(NSRange(location: region.display.location + 1, length: 0))
                check(self.selectedStringContent() == summary, "folded JSON string copies its complete decoded body")
                self.output.text.selectAll(nil); self.output.text.copy(nil)
                check(NSPasteboard.general.string(forType: .string) == canonical, "JSON selection copy preserves hidden text instead of copying abbreviated data")
                self.setReadingMode(true)
                wait("folded reading mode") {
                    check(self.collapsedStrings.contains(summaryID), "returning to reading preserves string fold state")
                    let placeholder = self.output.text.foldPlaceholders.first { $0.id == summaryID }!
                    self.output.text.scrollRangeToVisible(placeholder.range); self.window.displayIfNeeded()
                    let layout = self.output.text.layoutManager!, container = self.output.text.textContainer!
                    let glyphs = layout.glyphRange(forCharacterRange: placeholder.range, actualCharacterRange: nil)
                    let box = layout.boundingRect(forGlyphRange: glyphs, in: container)
                    let point = self.output.text.convert(NSPoint(x: box.midX + self.output.text.textContainerOrigin.x, y: box.midY + self.output.text.textContainerOrigin.y), to: nil)
                    let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: self.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                    self.output.text.mouseDown(with: event)
                    wait("ellipsis expand") {
                        check(!self.collapsedStrings.contains(summaryID) && self.output.text.string.contains("This synthetic example"), "real ellipsis click expands the complete string")
                        next()
                    }
                }
            }
        }
        stages.append { next in
            select("summary"); self.foldCurrentRegion(nil)
            select("markdown"); self.foldCurrentRegion(nil)
            select("long_text"); nestedID = self.currentFoldTarget() ?? ""; self.foldCurrentRegion(nil)
            check(self.collapsedStrings.count == 3, "summary, Markdown and a long unbroken string fold independently")
            select("data"); let parent = self.currentFoldTarget() ?? ""
            self.toggle(parent)
            check(self.collapsedStrings.contains(nestedID) && self.output.stringProjection?.regions.contains(where: { $0.id == nestedID }) == false, "collapsing parent hides string controls without losing child fold state")
            self.toggle(parent)
            check(self.output.stringProjection?.regions.first(where: { $0.id == nestedID })?.collapsed == true, "reopening parent restores the individually collapsed string")
            self.output.text.scrollToBeginningOfDocument(nil); self.source.text.scrollToBeginningOfDocument(nil)
            capture("09-strings-collapsed-light") {
                self.applyTheme(2)
                capture("10-strings-collapsed-dark") {
                    self.applyTheme(1)
                    self.window.setContentSize(NSSize(width: 820, height: 460)); self.split.setPosition(self.split.bounds.width / 2, ofDividerAt: 0)
                    wait("narrow string preview", until: { ready() && self.presentationStore.active?.key.previewWidth == Int(self.output.scroll.contentSize.width) }) {
                        let region = self.output.stringProjection!.regions.first { $0.id == summaryID }!
                        let layout = self.output.text.layoutManager!, glyphs = layout.glyphRange(forCharacterRange: region.display, actualCharacterRange: nil)
                        var fragments = 0
                        layout.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, _, _ in fragments += 1 }
                        check(fragments == 1, "collapsed summary remains one visual row in the minimum window")
                        check(self.resultMode.frame.maxX + 8 <= self.output.actions.frame.minX, "simplified toolbar keeps mode and copy actions separate in compact layout")
                        capture("11-strings-compact") {
                            self.window.setContentSize(NSSize(width: 1440, height: 1024)); self.fitWindowToScreen(); self.split.setPosition(self.split.bounds.width / 2, ofDividerAt: 0)
                            wait("restore preview width", until: { ready() && self.presentationStore.active?.key.previewWidth == Int(self.output.scroll.contentSize.width) }, then: next)
                        }
                    }
                }
            }
        }
        stages.append { next in
            select("markdown")
            self.copyStringContent(nil)
            check(NSPasteboard.general.string(forType: .string) == markdown, "collapsed Markdown copy retains all rows and blank lines")
            self.findText(nil)
            wait("search unfolds strings") {
                check(self.collapsedStrings.isEmpty && self.output.text.string.contains("This synthetic example") && self.output.scroll.isFindBarVisible, "find reveals hidden string content before searching")
                self.find(.hideFindInterface)
                select("summary"); self.foldCurrentRegion(nil)
                self.setReadingMode(false)
                wait("edit after folded string") {
                    let range = (self.output.text.string as NSString).range(of: "End of document")
                    self.output.text.setSelectedRange(range); self.output.text.insertText("Updated end", replacementRange: range)
                    wait("mapped edit validation") {
                        let data = try? JSONSerialization.jsonObject(with: Data(self.source.text.string.utf8)) as? [String: Any]
                        check(data?["summary"] as? String == summary && data?["tail"] as? String == "Updated end" && self.collapsedStrings.isEmpty, "editing after folded text maps to full JSON without damaging hidden content")
                        self.output.text.resultUndoManager?.undo()
                        wait("mapped edit undo") {
                            check(self.source.text.string == sample && self.outputFullText == canonical, "undo after a folded-field edit restores the exact two-pane state")
                            next()
                        }
                    }
                }
            }
        }
        stages.append { next in
            let draft = #"{"summary":"new\nbody","unfinished":"#
            self.output.text.selectAll(nil); self.output.text.insertText(draft, replacementRange: self.output.text.selectedRange())
            let location = (self.output.text.string as NSString).range(of: "new").location
            self.output.text.setSelectedRange(NSRange(location: location, length: 0))
            check(self.selectedStringContent() == "new\nbody", "incomplete JSON draft copy uses current text instead of an older valid projection")
            self.output.text.resultUndoManager?.undo()
            wait("incomplete copy undo", then: next)
        }
        stages.append { next in
            select("summary"); self.foldCurrentRegion(nil)
            let placeholder = self.output.text.foldPlaceholders.first { $0.id == summaryID }!
            self.output.text.insertText("", replacementRange: placeholder.range)
            wait("editing string ellipsis") {
                check(self.collapsedStrings.isEmpty && self.outputFullText == canonical && self.source.text.string == sample, "deleting only string ellipsis expands it without deleting hidden data")
                select("summary"); self.foldCurrentRegion(nil)
                let region = self.output.stringProjection!.regions.first { $0.id == summaryID }!
                let completeLiteral = (canonical as NSString).substring(with: region.canonical)
                self.output.text.setSelectedRange(region.display); self.output.text.cut(nil)
                check(NSPasteboard.general.string(forType: .string) == completeLiteral, "cut of folded JSON string copies the complete escaped literal")
                self.output.text.resultUndoManager?.undo()
                wait("folded cut undo") {
                    check(self.outputFullText == canonical && self.source.text.string == sample, "undo folded string cut restores all hidden paragraphs")
                    check(self.source.ruler.lineIndex.starts == TextLineIndex(sample).starts, "undo folded string cut refreshes source line numbers")
                    self.source.text.scrollToBeginningOfDocument(nil)
                    self.source.text.syntaxHighlighter.paintVisibleTokens()
                    let key = (sample as NSString).range(of: "\"code\"")
                    let color = self.source.text.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: key.location, effectiveRange: nil) as? NSColor
                    check(color == JSONSyntaxPalette(dark: false).color(for: .key), "undo folded string cut restores source syntax colors")
                    self.setReadingMode(true)
                    select("summary"); self.foldCurrentRegion(nil)
                    let menu = self.outputMenu().items.first { $0.action == #selector(self.toggleCurrentRegion) }!
                    check(self.validateMenuItem(menu) && menu.title == "展开此字符串", "context menu names the current string action accurately")
                    check(self.outputMenu().items.allSatisfy { $0.action != #selector(self.collapseAll) && $0.action != #selector(self.expandAll) }, "context menu exposes local folding only")
                    self.output.text.scrollToBeginningOfDocument(nil)
                    capture("12-final-string-folding") { finish() }
                }
            }
        }
        func run(_ index: Int) {
            guard index < stages.count else { finish(); return }
            let stage = stages[index]; stage { run(index + 1) }
        }
        run(0)
    }
}
