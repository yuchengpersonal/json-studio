import AppKit

extension AppDelegate {
    func runViewportChecks() {
        let path = ProcessInfo.processInfo.environment["JSON_STUDIO_VIEWPORT_TEST_DIR"] ?? "build/viewport-regression"
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        let quitFromMenu = CommandLine.arguments.contains("--quit-via-menu")
        sessionStore = SessionStore(directory: directory.appendingPathComponent(quitFromMenu ? "quit-workspace" : "close-workspace"))
        try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let firstDraft = #"{"firstTab":"草稿"}"#
        loadSource(firstDraft)
        newDocument(nil)
        let fields = (1...36).map { index in
            let value = index == 10 ? String(repeating: "换行测试", count: 7) : "marker-\(index)"
            return "\"field_\(index)\":\"\(value)\""
        }
        let sample = "{" + fields.joined(separator: ",") + "}"
        applyTheme(1)
        window.setContentSize(NSSize(width: 1068, height: 843))
        fitWindowToScreen()
        window.contentView?.layoutSubtreeIfNeeded()
        split.setPosition(split.bounds.width / 2, ofDividerAt: 0)
        setReadingMode(false)
        loadSource(sample)
        pending?.cancel()
        generation += 1
        finishParse(Result { try ParsedDocument.parse(sample) }, source: sample)
        updateDirty()

        // Inspect WindowServer pixels. A fresh offscreen render would hide missing scroll backing.
        func hasDrawnString(_ marker: String, in name: String) -> Bool {
            let screenshot = directory.appendingPathComponent(name + ".png")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-o", "-l", String(window.windowNumber), screenshot.path]
            do { try process.run(); process.waitUntilExit() }
            catch { return false }
            let editor = output.text
            let range = (editor.string as NSString).range(of: "\"\(marker)\"")
            guard process.terminationStatus == 0, let data = try? Data(contentsOf: screenshot),
                  let image = NSBitmapImageRep(data: data), range.location != NSNotFound,
                  let layout = editor.layoutManager, let container = editor.textContainer else { return false }
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
                .offsetBy(dx: editor.textContainerOrigin.x, dy: editor.textContainerOrigin.y)
                .intersection(editor.visibleRect)
            guard !rect.isEmpty else { return false }
            let onScreen = window.convertToScreen(editor.convert(rect, to: nil))
            let scale = CGFloat(image.pixelsWide) / window.frame.width
            let pixels = NSRect(x: (onScreen.minX - window.frame.minX) * scale,
                                y: (window.frame.maxY - onScreen.maxY) * scale,
                                width: rect.width * scale, height: rect.height * scale).integral
                .intersection(NSRect(x: 0, y: 0, width: image.pixelsWide, height: image.pixelsHigh))
            guard !pixels.isEmpty else { return false }
            for y in Int(pixels.minY)..<Int(pixels.maxY) {
                for x in Int(pixels.minX)..<Int(pixels.maxX) {
                    guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    if color.greenComponent > color.redComponent + 0.15 && color.greenComponent > color.blueComponent + 0.15 { return true }
                }
            }
            return false
        }

        var failures = 0
        func check(_ condition: Bool, _ label: String) {
            if !condition { failures += 1 }
            FileHandle.standardOutput.write(Data(((condition ? "PASS " : "FAIL ") + label + "\n").utf8))
        }
        func finish() {
            guard failures == 0 else { exit(EXIT_FAILURE) }
            // Enable recovery immediately before exiting so the exit path must save the drafts.
            workspaceTestPersistence = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                FileHandle.standardError.write(Data("FAIL application stayed open\n".utf8))
                exit(EXIT_FAILURE)
            }
            if quitFromMenu { NSApp.sendAction(#selector(NSApplication.terminate(_:)), to: NSApp, from: nil) }
            else { window.standardWindowButton(.closeButton)?.performClick(nil) }
        }
        func checkMode(_ name: String, then: @escaping () -> Void) {
            output.text.scrollToBeginningOfDocument(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                let text = self.output.text
                let end = NSRange(location: text.string.utf16.count, length: 0)
                text.scrollRangeToVisible(end)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    check(text.visibleRect.minY > 0 && hasDrawnString("marker-36", in: name + "-bottom"),
                          "\(name) draws and colors the newly revealed bottom rows")
                    text.scrollToBeginningOfDocument(nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        check(text.visibleRect.minY == 0 && hasDrawnString("marker-1", in: name + "-top"),
                              "\(name) draws and colors the newly revealed top rows")
                        then()
                    }
                }
            }
        }
        if quitFromMenu { finish(); return }
        checkMode("JSON") {
            self.setReadingMode(true)
            checkMode("Reading", then: finish)
        }
    }

    // Opt-in integration harness, using the same native views and actions as the shipped app.
    func runUITests() {
        var checks: [String] = [], failures: [String] = []
        func check(_ condition: Bool, _ label: String) {
            checks.append((condition ? "PASS " : "FAIL ") + label)
            if !condition { failures.append(label) }
            if !condition { FileHandle.standardOutput.write(Data(("FAIL " + label + "\n").utf8)) }
        }
        check(readingMode, "fresh session defaults to automatic reading")
        setReadingMode(false)
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["JSON_STUDIO_TEST_ROOT"] ?? FileManager.default.currentDirectoryPath)
        let evidence = root.appendingPathComponent("build/ui-evidence")
        try? FileManager.default.createDirectory(at: evidence, withIntermediateDirectories: true)
        func capture(_ name: String) {
            guard let view = window.contentView else { return }
            view.layoutSubtreeIfNeeded()
            let layout = "content \(view.frame)\nsource \(source.view.frame) header \(source.header.frame) label \(source.label.frame) actions \(source.actions.frame) scroll \(source.scroll.frame) text \(source.text.frame) container \(String(describing: source.text.textContainer?.containerSize))\noutput \(output.view.frame) header \(output.header.frame) label \(output.label.frame) actions \(output.actions.frame) scroll \(output.scroll.frame) text \(output.text.frame) container \(String(describing: output.text.textContainer?.containerSize))\n"
            try? layout.write(to: evidence.appendingPathComponent("layout.txt"), atomically: true, encoding: .utf8)
            let clips = "source clip frame \(source.scroll.contentView.frame) bounds \(source.scroll.contentView.bounds) text bounds \(source.text.bounds) origin \(source.text.textContainerOrigin)\noutput clip frame \(output.scroll.contentView.frame) bounds \(output.scroll.contentView.bounds) text bounds \(output.text.bounds) origin \(output.text.textContainerOrigin)"
            try? clips.write(to: evidence.appendingPathComponent("clips.txt"), atomically: true, encoding: .utf8)
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) { try? data.write(to: evidence.appendingPathComponent(name + ".png")) }
        }
        let sample = #"{"id":"resp_01","object":"chat.completion","created":1730353210,"model":"local-model","choices":[{"finish_reason":"stop","index":0,"message":{"role":"assistant","content":"Hello"}}],"usage":{"prompt_tokens":87,"completion_tokens":27,"total_tokens":114}}"#
        window.setContentSize(NSSize(width: 1440, height: 1024)); fitWindowToScreen(); split.setPosition(split.bounds.width / 2, ofDividerAt: 0)
        applyTheme(1)
        loadSource(sample); pending?.cancel(); generation += 1
        let parsed = try! ParsedDocument.parse(sample)
        finishParse(.success(parsed), source: sample)
        check(source.text.string == sample, "source characters unchanged")
        check(output.text.string.contains("\n  \"id\""), "auto-rendered pretty JSON")
        let expanded = output.text.string
        collapseAll(nil)
        check(output.text.string == "{ … }", "collapse all")
        check(document?.exported(as: .json).contains("prompt_tokens") == true, "export includes hidden data")
        expandAll(nil)
        check(output.text.string == expanded, "expand all restores full text")
        toggle("0/5")
        check(output.text.string != expanded, "individual gutter fold")
        toggle("0/5")
        check(output.text.string == expanded, "individual gutter unfold")
        window.setContentSize(NSSize(width: 820, height: 460)); split.setPosition(410, ofDividerAt: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        check(source.actions.frame.maxX <= source.header.bounds.width && output.actions.frame.minX > output.label.frame.maxX, "compact window preserves visible toolbar actions")
        window.setContentSize(NSSize(width: 1440, height: 1024)); fitWindowToScreen(); split.setPosition(split.bounds.width / 2, ofDividerAt: 0)
        window.makeFirstResponder(source.text)
        source.text.setSelectedRange(NSRange(location: 0, length: (sample as NSString).length))
        source.text.insertText(sample.replacingOccurrences(of: "Hello", with: "你好"), replacementRange: source.text.selectedRange())
        check(source.text.string.contains("你好"), "editing original text")
        source.text.undoManager?.undo()
        check(source.text.string == sample, "native undo restores original")
        pending?.cancel(); generation += 1
        finishParse(.success(parsed), source: sample)
        findText(nil)
        check(source.scroll.isFindBarVisible, "Command-F action opens native find bar")
        replaceText(nil)
        check(source.scroll.isFindBarVisible, "replace action opens native replace bar")
        find(.hideFindInterface, sourceOnly: true)
        window.makeFirstResponder(output.text); lastEditor = output.text
        collapseAll(nil); findText(nil)
        check(collapsed.isEmpty && output.scroll.isFindBarVisible, "output search expands hidden content")
        find(.hideFindInterface)
        window.makeFirstResponder(source.text)
        loadSource(sample); pending?.cancel(); generation += 1
        finishParse(.success(parsed), source: sample)
        dirty = false; window.isDocumentEdited = false
        applyTheme(1)
        window.contentView?.layoutSubtreeIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            capture("light")
            self.applyTheme(2)
            check(self.window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, "manual dark appearance")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                capture("dark")
                self.applyTheme(0)
                check(NSApp.appearance == nil, "automatic appearance follows system")
                self.applyTheme(1)
                let jsonl = "{\"id\":1}\n{\"id\":2}\n"
                self.formatPicker.selectItem(at: 2)
                self.loadSource(jsonl); self.pending?.cancel(); self.generation += 1
                self.finishParse(Result { try ParsedDocument.parse(jsonl, hint: .jsonl) }, source: jsonl)
                check(self.document?.values.count == 2 && self.status.stringValue.contains("2 条"), "JSONL mode parses records")
                check(self.output.text.string.contains("\"id\": 2"), "JSONL rendered separately")
                let exported = self.document!.exported(as: .jsonl)
                try? exported.write(to: evidence.appendingPathComponent("roundtrip.jsonl"), atomically: true, encoding: .utf8)
                check((try? ParsedDocument.parse(exported, hint: .jsonl).values.count) == 2, "JSONL disk roundtrip")
                self.showParseError("第 2 行，第 4 列：测试错误")
                check(self.output.text.string.isEmpty && !self.saveButton.isEnabled, "invalid input clears stale output and disables export")
                self.formatPicker.selectItem(at: 0)
                self.loadSource(sample); self.pending?.cancel(); self.generation += 1
                self.finishParse(.success(parsed), source: sample)
                self.dirty = false; self.window.isDocumentEdited = false
                self.applyTheme(1)
                self.runRegressionChecks(root: root, check: check) {
                  self.runSyntaxHighlightChecks(root: root, check: check) {
                   self.runReadingChecks(root: root, check: check) {
                    self.runStabilityChecks(root: root, check: check) {
                     self.runStringFoldChecks(root: root, check: check) {
                      self.runWorkspaceChecks(root: root, evidence: evidence, check: check) {
                    let summary = checks.joined(separator: "\n") + "\n\(checks.count) checks; \(failures.count) failures\n"
                    try? summary.write(to: evidence.appendingPathComponent("ui-tests.txt"), atomically: true, encoding: .utf8)
                    print(summary)
                    if CommandLine.arguments.contains("--exit-after-tests") { NSApp.terminate(nil) }
                      }
                     }
                    }
                   }
                  }
                }
            }
        }
    }

    func runSyntaxHighlightChecks(root: URL, check: @escaping (Bool, String) -> Void, completion: @escaping () -> Void) {
        let sample = try! String(contentsOf: root.appendingPathComponent("samples/syntax-colors.json"), encoding: .utf8)
        let audit = root.appendingPathComponent("build/ui-evidence")
        try? FileManager.default.createDirectory(at: audit, withIntermediateDirectories: true)
        func capture(_ name: String) {
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: audit.appendingPathComponent(name + ".png"))
        }
        func captureNative(_ name: String, completion: @escaping () -> Void) {
            window.makeKeyAndOrderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                self.window.displayIfNeeded()
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                process.arguments = ["-x", "-o", "-l", String(self.window.windowNumber), audit.appendingPathComponent(name + ".png").path]
                do { try process.run(); process.waitUntilExit(); check(process.terminationStatus == 0, "capture native \(name) window") }
                catch { check(false, "capture native \(name) window: \(error)") }
                completion()
            }
        }
        func color(_ pane: EditorPane, at text: String) -> NSColor? {
            let range = (pane.text.string as NSString).range(of: text)
            guard range.location != NSNotFound else { return nil }
            pane.text.scrollRangeToVisible(range)
            pane.text.syntaxHighlighter.paintVisibleTokens()
            return pane.text.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: range.location, effectiveRange: nil) as? NSColor
        }
        let roles: [(String, JSONTokenKind)] = [("\"name\"", .key), ("\"JSON Studio\"", .string), ("-12345.678e+2", .number), ("true", .boolean), ("null", .null), (#"\n"#, .escape), ("{", .punctuation)]
        func inspect(_ dark: Bool) {
            applyTheme(dark ? 2 : 1)
            let palette = JSONSyntaxPalette(dark: dark)
            for (name, pane) in [("source", source), ("result", output)] {
                for (lexeme, role) in roles {
                    check(color(pane, at: lexeme) == palette.color(for: role), "\(dark ? "dark" : "light") \(name) draws \(role) syntax color")
                }
                pane.text.scrollToBeginningOfDocument(nil)
            }
            let colors = JSONTokenKind.allCases.map { palette.color(for: $0) }
            check(Set(colors).count == JSONTokenKind.allCases.count, "\(dark ? "dark" : "light") palette has seven distinct roles")
            func luminance(_ color: NSColor) -> Double {
                let rgb = color.usingColorSpace(.sRGB)!
                func linear(_ c: CGFloat) -> Double { let c = Double(c); return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
                return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
            }
            let background = dark ? NSColor(srgbRed: 30/255, green: 30/255, blue: 30/255, alpha: 1) : NSColor.white
            let bg = luminance(background)
            check(colors.allSatisfy { let value = luminance($0); return (max(value, bg) + 0.05) / (min(value, bg) + 0.05) >= 4.5 }, "\(dark ? "dark" : "light") syntax palette contrast at least 4.5:1")
        }
        formatPicker.selectItem(at: 0); loadSource(sample); pending?.cancel(); generation += 1
        finishParse(Result { try ParsedDocument.parse(sample) }, source: sample)
        source.text.setSelectedRange(NSRange(location: 4, length: 6))
        let selection = source.text.selectedRange(), original = source.text.string
        inspect(false)
        capture("01-light")
        inspect(true)
        capture("02-dark")
        check(source.text.string == original && source.text.selectedRange() == selection, "syntax themes preserve original characters and selection")
        check(!source.text.undoManager!.canUndo, "syntax coloring creates no text undo entries")
        let keyRange = (source.text.string as NSString).range(of: "\"name\"")
        check(source.text.textStorage?.attribute(.foregroundColor, at: keyRange.location, effectiveRange: nil) as? NSColor == NSColor.textColor, "syntax colors remain temporary and do not modify text storage")
        applyTheme(1)
        collapseAll(nil)
        check(output.text.string == "{ … }" && color(output, at: "{") == JSONSyntaxPalette(dark: false).color(for: .punctuation), "folded result retains punctuation color")
        expandAll(nil)
        check(color(output, at: "\"name\"") == JSONSyntaxPalette(dark: false).color(for: .key), "unfolding restores semantic colors")
        let row = #"{"name":"JSON Studio","id":42,"ok":true,"empty":null,"summary":""# + String(repeating: "readable JSON data ", count: 18) + #"\nend"}"#
        let large = "[" + Array(repeating: row, count: 12_500).joined(separator: ",") + "]"
        let start = Date()
        formatPicker.selectItem(at: 0); loadSource(large); pending?.cancel(); generation += 1
        finishParse(Result { try ParsedDocument.parse(large, hint: .json) }, source: large)
        func awaitColors(_ continuation: @escaping () -> Void) {
            if !presentationPending && source.text.syntaxHighlighter.isReady && output.text.syntaxHighlighter.isReady { continuation(); return }
            guard Date().timeIntervalSince(start) < 30 else { check(false, "large document background syntax completes"); completion(); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { awaitColors(continuation) }
        }
        awaitColors {
            check(large.utf8.count > 4_500_000 && self.output.text.string.utf16.count > 1_000_000, "large minified JSON fixture exceeds original highlighting cutoff in both panes")
            for (name, pane) in [("source", self.source), ("result", self.output)] {
                check(color(pane, at: "\"name\"") == JSONSyntaxPalette(dark: false).color(for: .key), "large \(name) starts with semantic colors")
                let tail = (pane.text.string as NSString).range(of: "\"name\"", options: .backwards)
                pane.text.scrollRangeToVisible(tail)
                pane.text.syntaxHighlighter.paintVisibleTokens()
                let actual = pane.text.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: tail.location, effectiveRange: nil) as? NSColor
                check(actual == JSONSyntaxPalette(dark: false).color(for: .key), "large \(name) scrolling to end paints newly visible tokens")
                check(pane.text.syntaxHighlighter.paintedRange.length < 100_000, "large \(name) applies colors only to viewport")
                pane.text.scrollToBeginningOfDocument(nil)
            }
            capture("03-large-json")
            print(String(format: "large UI syntax: %d bytes, %.3fs including parse, render and scroll", large.utf8.count, Date().timeIntervalSince(start)))
          captureNative("05-large-native") {
            // A replaced large snapshot must never repaint a newer short draft.
            self.loadSource(String(repeating: row + "\n", count: 12_500))
            self.loadSource(#"{"latest":true}"#); self.pending?.cancel(); self.generation += 1
            self.finishParse(Result { try ParsedDocument.parse(self.source.text.string) }, source: self.source.text.string)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                check(self.source.text.syntaxHighlighter.tokens.count == 5 && color(self.source, at: "true") == JSONSyntaxPalette(dark: false).color(for: .boolean), "cancelled large syntax task cannot overwrite newer draft colors")
                self.formatPicker.selectItem(at: 0); self.loadSource(sample); self.pending?.cancel(); self.generation += 1
                self.finishParse(Result { try ParsedDocument.parse(sample) }, source: sample)
                self.dirty = false; self.window.isDocumentEdited = false
                capture("04-final")
                captureNative("06-light-native") {
                    self.applyTheme(2)
                    captureNative("07-dark-native") {
                        self.applyTheme(1)
                        completion()
                    }
                }
            }
          }
        }
    }
    func runRegressionChecks(root: URL, check: @escaping (Bool, String) -> Void, completion: @escaping () -> Void) {
        let fixture = root.appendingPathComponent("build/UIFixtures")
        try? FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        let sample = #"{"a":{"b":1},"name":"测试"}"#
        savedText = sample; loadSource(sample); updateDirty()
        check(!dirty, "saved baseline is clean")
        writing = true
        check(applicationShouldTerminate(NSApp) == .terminateCancel, "quit waits for an in-flight atomic write")
        check(!windowShouldClose(window), "window cannot close during a file write")
        writing = false
        check(productAlert().icon === NSImage(named: "JSONStudioApplicationIcon"), "native alerts use the bundled application icon")
        source.text.setSelectedRange(NSRange(location: 0, length: sample.utf16.count))
        source.text.insertText("", replacementRange: source.text.selectedRange())
        check(dirty, "deleting all saved text still marks document dirty")
        source.text.undoManager?.undo()
        check(!dirty && source.text.string == sample, "undo to saved baseline clears dirty marker")
        pending?.cancel(); generation += 1
        finishParse(Result { try ParsedDocument.parse(sample) }, source: sample)
        toggle("0/0")
        finishParse(Result { try ParsedDocument.parse(sample) }, source: sample)
        check(collapsed.contains("0/0") && output.text.string.contains("…"), "fold state survives reparse")
        expandAll(nil)
        indentSize = 4
        renderOutput()
        check(output.text.string.contains("\n        \"b\""), "4-space output indentation")
        indentSize = 2; renderOutput()
        increaseFont(nil); check(editorFont.pointSize == 14, "font zoom action")
        resetFont(nil); check(editorFont.pointSize == 13, "font zoom reset")
        toggleWrapping(nil); check(!wrapLines && source.scroll.hasHorizontalScroller, "horizontal scroll mode")
        toggleWrapping(nil); check(wrapLines && source.text.textContainer!.widthTracksTextView, "wrap mode restored")
        formatSource(nil)
        check(source.text.string.contains("\n  \"a\""), "format original as undoable edit")
        source.text.undoManager?.undo()
        check(source.text.string == sample, "format undo restores raw original")
        loadSource("{"); source.text.setSelectedRange(NSRange(location: 1, length: 0)); source.text.insertNewline(nil)
        check(source.text.string == "{\n  ", "newline preserves and increases indentation")
        source.text.insertTab(nil); check(source.text.string == "{\n    ", "Tab inserts spaces")
        let invalid = "{\"a\":bad}"
        loadSource(invalid); pending?.cancel(); generation += 1
        finishParse(Result { try ParsedDocument.parse(invalid) }, source: invalid)
        revealError(nil)
        check(status.actionable && source.text.selectedRange().location == 5, "clickable error selects offending token")
        check(!saveButton.isEnabled, "invalid result cannot be exported")
        let saveItem = NSMenuItem(title: "", action: #selector(saveOriginalAction), keyEquivalent: "")
        check(validateMenuItem(saveItem), "invalid raw draft can still be saved")
        let draft = WorkspaceDraft(text: invalid, filePath: nil, savedText: "", format: .auto, modifiedAt: Date())
        restoreDraft(draft)
        check(source.text.string == invalid && dirty, "restore unsaved invalid draft without altering characters")
        restoring = false
        let rawURL = fixture.appendingPathComponent("raw.json")
        writeOriginal(to: rawURL) { okay in
            check(okay && (try? LocalFile.read(rawURL)) == invalid && !self.dirty, "save invalid raw draft atomically and mark clean")
            check(self.fileURL == rawURL && self.window.representedURL == rawURL, "save tracks filename and represented URL")
            let text = "{ \"n\": 9007199254740993123456789 }"
            self.loadSource(text); self.updateDirty(); self.pending?.cancel(); self.generation += 1
            let doc = try! ParsedDocument.parse(text)
            self.finishParse(.success(doc), source: text)
            let exportURL = fixture.appendingPathComponent("export.jsonl")
            self.writeExport(doc, format: .jsonl, to: exportURL) { success in
                check(success && (try? ParsedDocument.parse(LocalFile.read(exportURL), hint: .jsonl).values.count) == 1, "export JSONL through production write path")
                check(self.dirty && self.savedText == invalid, "export does not mark different raw original as saved")
                self.writeOriginal(to: rawURL) { success in
                    check(success && self.dirty, "edits during asynchronous save remain dirty")
                    check((try? LocalFile.read(rawURL)) == text, "save writes a consistent captured snapshot")
                    let before = self.source.text.string
                    let missing = fixture.appendingPathComponent("not-a-directory/no-file.json")
                    self.writeOriginal(to: missing) { success in
                        check(!success && self.source.text.string == before && self.dirty, "save failure preserves unsaved editor content")
                        check(self.testReportedErrors.contains { $0.contains("保存失败") }, "save failure reports actionable error")
                        let lines = "{\"id\":1}\n{\"id\":2}\n"
                        let linesURL = fixture.appendingPathComponent("open.jsonl")
                        try? LocalFile.write(lines, to: linesURL)
                        self.savedText = self.source.text.string; self.updateDirty()
                        self.openFile(linesURL)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                            check(self.document?.format == .jsonl && self.document?.values.count == 2, "native open path automatically parses JSONL")
                            check(!self.dirty && self.source.text.string == lines, "opening file retains exact source and clean state")
                            let image = NSImage(contentsOf: Bundle.main.url(forResource: "JSONStudioIcon", withExtension: "icns")!)
                            check(image != nil && (image!.representations.map(\.pixelsWide).max() ?? 0) >= 1024, "bundle icon is present and decodes")
                            self.fileURL = nil; self.savedText = ""; self.diskText = nil; self.collapsed.removeAll()
                            self.formatPicker.selectItem(at: 0); self.loadSource(""); self.updateDirty(); self.updateTitle()
                            self.pending?.cancel(); self.generation += 1
                            self.runResultEditingChecks(check: check, completion: completion)
                        }
                    }
                }
                self.source.text.setSelectedRange(NSRange(location: self.source.text.string.utf16.count, length: 0))
                self.source.text.insertText(" ", replacementRange: self.source.text.selectedRange())
            }
        }
    }
    func runResultEditingChecks(check: @escaping (Bool, String) -> Void, completion: @escaping () -> Void) {
        let sample = #"{"a":{"b":1},"name":"😀","tail":2}"#
        savedText = sample; loadSource(sample); pending?.cancel(); generation += 1
        finishParse(Result { try ParsedDocument.parse(sample) }, source: sample)
        let original = outputFullText
        check(output.text.isEditable, "result pane supports native text editing")
        collapseAll(nil)
        let ellipsis = (output.text.string as NSString).range(of: "…")
        _ = textView(output.text, shouldChangeTextIn: ellipsis, replacementString: "null")
        check(outputFullText == original && output.text.string == original && source.text.string == sample, "editing only an ellipsis reveals hidden data without deleting it")
        window.makeFirstResponder(output.text)
        let replace = (output.text.string as NSString).range(of: "\"tail\": 2")
        output.text.insertText("\"tail\": 3", replacementRange: replace)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            check(self.document != nil && self.source.text.string.contains("\"tail\": 3"), "valid result edit synchronizes raw text")
            check(self.outputFullText == self.output.text.string && self.dirty, "typing preserves result formatting and marks unsaved")
            check(self.validateMenuItem(NSMenuItem(title: "", action: #selector(self.undoEdit), keyEquivalent: "z")), "Command-Z menu is enabled for result edits")
            self.collapseAll(nil)
            self.undoEdit(nil)
            check(self.output.text.string == original && self.source.text.string == sample, "undo after folding restores complete result and original raw text")
            self.redoEdit(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                check(self.source.text.string.contains("\"tail\": 3"), "result redo restores edited data")
                self.toggle("0/0")
                let visible = (self.output.text.string as NSString).range(of: "\"tail\": 3")
                // Real NSTextView editing calls shouldChangeText, including folded mapping.
                if self.textView(self.output.text, shouldChangeTextIn: visible, replacementString: "\"tail\": 4") {
                    self.output.text.insertText("\"tail\": 4", replacementRange: visible)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    check(self.collapsed.isEmpty && self.document?.values[0].compact == #"{"a":{"b":1},"name":"😀","tail":4}"#, "editing after hidden subtree maps UTF-16 selection without data loss")
                    self.output.text.insertText("{", replacementRange: NSRange(location: 0, length: self.output.text.string.utf16.count))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        check(self.output.text.string == "{" && self.source.text.string == "{" && self.document == nil, "incomplete result draft is preserved in both panes")
                        check(!self.saveButton.isEnabled && self.output.text.isEditable && self.outputIssue, "invalid result disables export but remains editable")
                        self.revealError(nil)
                        check(self.window.firstResponder === self.output.text, "result parse error focuses the correct pane")
                        let snapshot = self.workspaceSnapshot()
                        self.loadSource(""); self.restoreDraft(snapshot)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                            check(self.output.text.string == "{" && self.outputSession, "recovery restores incomplete result draft")
                            let lines = "{\"a\":1}\n{\"a\":2}\n"
                            self.formatPicker.selectItem(at: 2); self.loadSource(lines); self.pending?.cancel(); self.generation += 1
                            self.finishParse(Result { try ParsedDocument.parse(lines, hint: .jsonl) }, source: lines)
                            let second = (self.output.text.string as NSString).range(of: "2")
                            self.output.text.insertText("9007199254740993123456789", replacementRange: second)
                            let testRoot = URL(fileURLWithPath: ProcessInfo.processInfo.environment["JSON_STUDIO_TEST_ROOT"] ?? FileManager.default.currentDirectoryPath)
                            let immediateURL = testRoot.appendingPathComponent("build/UIFixtures/immediate-result.jsonl")
                            self.writeOriginal(to: immediateURL) { success in
                                check(success && (try? ParsedDocument.parse(LocalFile.read(immediateURL), hint: .jsonl).values.count) == 2, "saving before debounce serializes valid pretty JSONL into legal records")
                            }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                check(self.document?.format == .jsonl && self.document?.values.count == 2, "pretty JSONL result remains editable as multiple records")
                                check(self.source.text.string == "{\"a\":1}\n{\"a\":9007199254740993123456789}\n", "JSONL edits serialize one record per raw line without precision loss")
                                self.window.makeKeyAndOrderFront(nil)
                                self.lastEditor = self.output.text; self.replaceText(nil)
                                check(self.output.scroll.isFindBarVisible, "replace operates on active result pane")
                                self.find(.hideFindInterface)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                    check(self.window.firstResponder === self.output.text, "closing result find bar restores result editing focus")
                                    self.loadSource(String(repeating: "0\n", count: 1000)); self.pending?.cancel(); self.generation += 1
                                    self.setFontSize(24)
                                    check((self.source.ruler.widthConstraint?.constant ?? 0) > 80, "large font and four-digit line numbers widen gutter without clipping")
                                    self.resetFont(nil)
                                    self.fileURL = nil; self.savedText = ""; self.diskText = nil; self.collapsed.removeAll()
                                    self.formatPicker.selectItem(at: 0); self.loadSource(""); self.updateDirty(); self.updateTitle()
                                    self.pending?.cancel(); self.generation += 1
                                    completion()
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
