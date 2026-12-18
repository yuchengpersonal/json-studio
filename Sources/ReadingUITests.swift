import AppKit

extension AppDelegate {
    func runModePositionChecks() {
        let rows = (0..<320).map { index in
            "{\"item_\(index)\":{\"body\":\"\(String(repeating: #"\u4e2d\u6587段落\n"#, count: 16))anchor_\(index)\\nnext line\",\"end_\(index)\":true}}"
        }
        let sample = "[\n" + rows.joined(separator: ",\n") + "\n]"
        var failures = 0
        func check(_ condition: Bool, _ message: String) {
            if !condition { failures += 1 }
            FileHandle.standardOutput.write(Data(((condition ? "PASS " : "FAIL ") + message + "\n").utf8))
        }
        func wait(_ next: @escaping () -> Void) {
            let deadline = ProcessInfo.processInfo.systemUptime + 10
            func poll() {
                if self.document != nil && !self.presentationPending {
                    self.window.displayIfNeeded()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
                        if self.presentationPending { poll() } else { next() }
                    }
                } else if ProcessInfo.processInfo.systemUptime < deadline {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: poll)
                } else {
                    check(false, "mode presentation completed")
                    exit(EXIT_FAILURE)
                }
            }
            poll()
        }
        func row(_ marker: String) -> (range: NSRange, y: CGFloat)? {
            let editor = output.text
            let range = (editor.string as NSString).range(of: marker)
            guard range.location != NSNotFound, let layout = editor.layoutManager else { return nil }
            let glyph = layout.glyphIndexForCharacter(at: range.location)
            let y = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + editor.textContainerOrigin.y
            return (range, y - editor.visibleRect.minY)
        }
        func position(_ marker: String) {
            guard let target = row(marker) else { check(false, "find \(marker)"); exit(EXIT_FAILURE) }
            output.text.scrollRangeToVisible(target.range)
            guard let visible = row(marker) else { exit(EXIT_FAILURE) }
            let clip = output.scroll.contentView
            var bounds = clip.bounds
            bounds.origin.y += visible.y + 7
            clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
            output.scroll.reflectScrolledClipView(clip)
            window.displayIfNeeded()
        }
        func switchMode(_ reading: Bool, then: @escaping () -> Void) {
            resultMode.selectedSegment = reading ? 0 : 1
            resultMode.performClick(nil)
            wait(then)
        }
        func checkRow(_ marker: String, at before: CGFloat, label: String) {
            let after = row(marker)?.y ?? .infinity
            check(abs(after - before) <= 1, "\(label) keeps \(marker) in place (\(before) → \(after))")
        }
        func roundTrip(_ marker: String, from reading: Bool, label: String, then: @escaping () -> Void) {
            position(marker)
            guard let before = row(marker)?.y else { exit(EXIT_FAILURE) }
            switchMode(!reading) {
                checkRow(marker, at: before, label: label + " switch")
                switchMode(reading) {
                    checkRow(marker, at: before, label: label + " return")
                    then()
                }
            }
        }
        window.setContentSize(NSSize(width: 1068, height: 685))
        fitWindowToScreen()
        window.contentView?.layoutSubtreeIfNeeded()
        split.setPosition(split.bounds.width / 2, ofDividerAt: 0)
        loadSource(sample)
        source.text.isEditable = false
        wait {
            // The selection can be far from what the user scrolled to.
            self.output.text.setSelectedRange(NSRange(location: 0, length: 1))
            roundTrip("anchor_230", from: true, label: "cold JSON layout inside decoded text") {
                switchMode(false) {
                    roundTrip("\"end_143\"", from: false, label: "cached layouts after scrolling in JSON") {
                        self.toggle("0/12/0")
                        wait {
                            roundTrip("\"end_221\"", from: false, label: "folded content above the viewport") {
                                check(self.collapsed.contains("0/12/0"), "mode changes keep folded items")
                                check(self.resultFullSelection() == NSRange(location: 0, length: 1), "mode changes preserve the independent selection")
                                check(self.source.text.string == sample, "mode changes preserve the complete source")
                                if failures > 0 { exit(EXIT_FAILURE) }
                                NSApp.terminate(nil)
                            }
                        }
                    }
                }
            }
        }
    }

    func runReadingChecks(root: URL, check: @escaping (Bool, String) -> Void, completion: @escaping () -> Void) {
        let audit = root.appendingPathComponent("build/ui-evidence")
        try? FileManager.default.createDirectory(at: audit, withIntermediateDirectories: true)
        let sample = try! String(contentsOf: root.appendingPathComponent("samples/reading.json"), encoding: .utf8)
        let expected = try! JSONSerialization.jsonObject(with: Data(sample.utf8)) as! [String: Any]
        let markdown = (expected["data"] as! [String: Any])["markdown"] as! String
        let clipboard = NSPasteboard.general.pasteboardItems?.map { item -> NSPasteboardItem in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        } ?? []
        func finish() {
            NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects(clipboard)
            self.dirty = false; self.window.isDocumentEdited = false
            completion()
        }
        func capture(_ name: String, then: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                self.window.displayIfNeeded()
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                process.arguments = ["-x", "-o", "-l", String(self.window.windowNumber), audit.appendingPathComponent(name + ".png").path]
                do { try process.run(); process.waitUntilExit(); check(process.terminationStatus == 0, "capture reading \(name)") }
                catch { check(false, "capture reading \(name): \(error)") }
                then()
            }
        }
        func afterPresentation(_ then: @escaping () -> Void) {
            let start = ProcessInfo.processInfo.systemUptime
            func poll() {
                if !self.presentationPending { then(); return }
                guard ProcessInfo.processInfo.systemUptime - start < 30 else { check(false, "reading presentation completes"); finish(); return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { poll() }
            }
            poll()
        }
        func load() {
            self.formatPicker.selectItem(at: 0); self.loadSource(sample); self.pending?.cancel(); self.generation += 1
            self.finishParse(Result { try ParsedDocument.parse(sample) }, source: sample)
        }
        load(); applyTheme(1)
        check(readingMode == false, "existing JSON editing mode retained before reading switch")
        let canonical = outputFullText
        let selected = (output.text.string as NSString).range(of: #"\u521d\u59cb\u95ee\u5019"#)
        output.text.setSelectedRange(selected)
        resultMode.selectedSegment = 0; resultMode.performClick(nil)
        check(!output.text.isEditable && resultMode.selectedSegment == 0, "reading mode is selectable and read-only")
        check((output.text.string as NSString).substring(with: output.text.selectedRange()) == "初始问候", "mode switch maps selected Unicode escapes to readable Chinese")
        output.text.copy(nil)
        check(NSPasteboard.general.string(forType: .string) == "初始问候", "copy selected reading text copies decoded Chinese")
        let nameRange = (output.text.string as NSString).range(of: "初始问候")
        output.text.scrollRangeToVisible(nameRange)
        let layout = output.text.layoutManager!, container = output.text.textContainer!
        let glyph = layout.glyphIndexForCharacter(at: nameRange.location)
        let box = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        let point = output.text.convert(NSPoint(x: box.midX + output.text.textContainerOrigin.x, y: box.midY + output.text.textContainerOrigin.y), to: nil)
        output.text.setSelectedRange(NSRange(location: 0, length: 0))
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        _ = output.text.menu(for: event)
        check(selectedStringContent() == "初始问候", "context menu targets the string under the right click")
        check(output.text.string.contains("(耐用)") || output.text.string.contains("（耐用）"), "reading renders Chinese inside summary")
        check(output.text.string.contains("\n      | 调用方"), "reading expands Markdown newline escapes")
        check(outputFullText == canonical && source.text.string == sample, "reading preserves both canonical JSON and exact original input")
        check(!textView(output.text, shouldChangeTextIn: NSRange(location: 0, length: 1), replacementString: "bad"), "reading view rejects document mutation")
        let body = output.readingProjection!.strings.last!
        output.text.setSelectedRange(NSRange(location: body.display.location + 1, length: 0))
        check(selectedStringContent() == markdown, "string copy removes only display indentation and outer quotes")
        copyStringContent(nil)
        check(NSPasteboard.general.string(forType: .string) == markdown, "copy string action copies exact decoded Markdown with all blank lines")
        copyResult(nil)
        let copied = NSPasteboard.general.string(forType: .string)!
        let copiedData = try! JSONSerialization.jsonObject(with: Data(copied.utf8)) as! [String: Any]
        check((copiedData["data"] as! [String: Any])["markdown"] as? String == markdown && copied.contains(#"\u521d"#), "copy JSON action stays valid and preserves raw escapes in reading mode")
        let quote = (output.text.string as NSString).range(of: "quoted")
        output.text.scrollRangeToVisible(quote); output.text.syntaxHighlighter.paintVisibleTokens()
        check(output.text.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: quote.location, effectiveRange: nil) as? NSColor == JSONSyntaxPalette(dark: false).color(for: .string), "decoded literal quotes do not corrupt semantic string coloring")
        let nested = output.ruler.foldMarkers.first { $0.path == "0/4" }
        check(nested?.line == output.ruler.lineIndex.line(at: (output.text.string as NSString).range(of: "\"data\"").location), "fold markers follow lines after decoded blank lines")
        collapseAll(nil); check(output.text.string == "{ … }", "reading collapse hides decoded multiline content")
        expandAll(nil); check(output.text.string.contains("初始问候") && output.text.string.contains("| 调用方"), "reading expand restores Unicode and Markdown")
        window.makeFirstResponder(output.text); lastEditor = output.text
        findText(nil)
        check(output.scroll.isFindBarVisible && readingMode, "find searches decoded reading text without switching mode")
        find(.hideFindInterface)
        replaceText(nil)
        check(!readingMode && output.text.isEditable && output.scroll.isFindBarVisible, "replace switches to editable canonical JSON")
        find(.hideFindInterface)
        check(outputFullText == canonical && output.text.string == canonical, "switching back restores all original escape spellings")
        setReadingMode(true)
        window.setContentSize(NSSize(width: 820, height: 460)); split.setPosition(410, ofDividerAt: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        check(resultMode.frame.maxX + 8 <= output.actions.frame.minX && output.actions.frame.maxX <= output.header.bounds.width, "reading and JSON controls fit compact window without overlapping actions")
        capture("03-compact") {
            self.window.setContentSize(NSSize(width: 1440, height: 1024)); self.fitWindowToScreen(); self.split.setPosition(self.split.bounds.width / 2, ofDividerAt: 0)
            self.source.text.scrollToBeginningOfDocument(nil); self.output.text.scrollToBeginningOfDocument(nil)
            self.output.text.setSelectedRange(NSRange(location: 0, length: 0))
            capture("01-reading-light") {
                self.applyTheme(2)
                capture("02-reading-dark") {
                    self.applyTheme(1)
                    let tail = (self.output.text.string as NSString).range(of: "机器学习", options: .backwards)
                    self.output.text.scrollRangeToVisible(tail)
                    capture("04-markdown") {
                        let fixture = root.appendingPathComponent("build/UIFixtures/reading-export.json")
                        self.writeExport(self.document!, format: .json, to: fixture) { success in
                            let exported = try? LocalFile.read(fixture)
                            check(success && exported == canonical + "\n", "reading export writes canonical JSON with unchanged escape spellings")
                            let rawFile = root.appendingPathComponent("build/UIFixtures/reading-raw.json")
                            self.writeOriginal(to: rawFile) { success in
                                check(success && (try? LocalFile.read(rawFile)) == sample, "reading raw save preserves exact original bytes")
                                // A real left-pane keystroke triggers the production debounce.
                                let range = (self.source.text.string as NSString).range(of: #"\u521d\u59cb\u95ee\u5019"#)
                                self.window.makeFirstResponder(self.source.text)
                                self.source.text.insertText("新的问候", replacementRange: range)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                    check(self.readingMode && self.output.text.string.contains("新的问候") && !self.output.text.isEditable, "source edit automatically refreshes decoded reading view")
                                    self.source.text.undoManager?.undo()
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                        check(self.source.text.string == sample && self.output.text.string.contains("初始问候"), "source undo restores original escapes and readable output")
                                        self.setReadingMode(false)
                                        self.window.makeFirstResponder(self.output.text); self.lastEditor = self.output.text
                                        let value = (self.output.text.string as NSString).range(of: #"\u521d\u59cb\u95ee\u5019"#)
                                        self.output.text.insertText("编辑后的问候", replacementRange: value)
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                            self.setReadingMode(true); self.setReadingMode(false); self.undoEdit(nil)
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                                check(self.output.text.string == canonical && self.source.text.string == sample, "result undo survives reading and JSON mode switches")
                                                self.output.text.insertText("{", replacementRange: NSRange(location: 0, length: self.output.text.string.utf16.count))
                                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                                    self.setReadingMode(true)
                                                    check(!self.readingMode && self.output.text.string == "{" && self.output.text.isEditable, "incomplete JSON draft cannot be replaced by a reading projection")
                                                    let snapshot = self.workspaceSnapshot()
                                                    self.readingMode = true; self.restoreDraft(snapshot)
                                                    check(!self.readingMode && self.outputSession && self.output.text.string == "{", "recovering incomplete result draft opens JSON editing automatically")
                                                    let jsonl = #"{"name":"\u521d","text":"a\nb"}"# + "\n" + #"{"name":"\u95ee","ok":true}"# + "\n"
                                                    self.formatPicker.selectItem(at: 2); self.loadSource(jsonl); self.pending?.cancel(); self.generation += 1
                                                    self.finishParse(Result { try ParsedDocument.parse(jsonl, hint: .jsonl) }, source: jsonl)
                                                    self.setReadingMode(true)
                                                    check(self.output.text.string.contains("初") && self.output.text.string.contains("问") && self.output.text.string.contains("a\n    b"), "JSONL reading decodes strings across records")
                                                    check(self.document?.exported(as: .jsonl) == jsonl, "JSONL reading export retains exactly one escaped record per line")
                                                    let overBudget = "\"" + String(repeating: #"\n"#, count: 250_001) + "\""
                                                    self.formatPicker.selectItem(at: 0); self.loadSource(overBudget); self.pending?.cancel(); self.generation += 1
                                                    self.finishParse(Result { try ParsedDocument.parse(overBudget) }, source: overBudget)
                                                    afterPresentation {
                                                    check(!self.readingMode && self.output.text.string == overBudget && self.output.text.isEditable && self.document != nil, "over-budget reading safely falls back to complete editable JSON")
                                                    load(); self.setReadingMode(true)
                                                    let large = "[" + Array(repeating: #"{"name":"\u521d\u59cb","summary":"(\u8010\u7528)\n\n"# + String(repeating: "readable ", count: 35) + #""}"#, count: 14_000).joined(separator: ",") + "]"
                                                    self.loadSource(large); self.pending?.cancel(); self.generation += 1
                                                    self.finishParse(Result { try ParsedDocument.parse(large) }, source: large)
                                                    afterPresentation {
                                                    check(large.utf8.count > 5_000_000 && self.readingMode && self.output.text.string.contains("初始"), "5 MB document automatically renders Unicode and newlines in reading view")
                                                    let end = (self.output.text.string as NSString).range(of: "初始", options: .backwards)
                                                    self.output.text.scrollRangeToVisible(end); self.output.text.syntaxHighlighter.paintVisibleTokens()
                                                    check(self.output.text.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: end.location, effectiveRange: nil) as? NSColor == JSONSyntaxPalette(dark: false).color(for: .string), "large reading view retains colors after scrolling to the tail")
                                                    load(); self.setReadingMode(true)
                                                    self.source.text.scrollToBeginningOfDocument(nil); self.output.text.scrollToBeginningOfDocument(nil)
                                                    capture("05-final-reading") {
                                                        self.setReadingMode(false)
                                                        capture("06-json-edit") { self.setReadingMode(true); finish() }
                                                    }
                                                    }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
