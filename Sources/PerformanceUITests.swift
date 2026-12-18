import AppKit

enum PerformanceTrace {
    static let enabled = ProcessInfo.processInfo.environment["JSON_STUDIO_PERF_TRACE"] == "1"
    static func log(_ label: String, since: Double) {
        guard enabled else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - since
        if elapsed > 0.02 { FileHandle.standardOutput.write(Data(String(format: "TRACE %@ %.3fs\n", label, elapsed).utf8)) }
    }
}

extension AppDelegate {
    func runPerformanceTests() {
        let env = ProcessInfo.processInfo.environment
        let root = URL(fileURLWithPath: env["JSON_STUDIO_TEST_ROOT"] ?? FileManager.default.currentDirectoryPath)
        let name = env["JSON_STUDIO_PERF_LABEL"] ?? "current"
        let directory = root.appendingPathComponent("evidence/v1.6-performance")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let row = #"{"name":"JSON Studio","id":42,"ok":true,"empty":null,"summary":""# + String(repeating: "readable JSON data ", count: 18) + #"\nend"}"#
        let sample = "[" + Array(repeating: row, count: 12_500).joined(separator: ",") + "]"
        let oldClipboard = NSPasteboard.general.pasteboardItems?.map { item -> NSPasteboardItem in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        } ?? []
        var results: [[String: Any]] = []
        func save() {
            let report: [String: Any] = ["label": name, "bytes": sample.utf8.count, "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") ?? "", "measurements": results]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: directory.appendingPathComponent(name + ".json"))
            }
        }
        func measure(_ label: String, action: @escaping () -> Void, then: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                let start = ProcessInfo.processInfo.systemUptime
                var lastTick = start, maxGap = 0.0, ticks = 0
                let timer = Timer(timeInterval: 0.016, repeats: true) { _ in
                    let now = ProcessInfo.processInfo.systemUptime
                    maxGap = max(maxGap, now - lastTick); lastTick = now; ticks += 1
                }
                RunLoop.main.add(timer, forMode: .common)
                action()
                let command = ProcessInfo.processInfo.systemUptime - start
                maxGap = max(maxGap, command)
                func awaitPresentation() {
                    if (self.document == nil || self.presentationPending || self.output.text.string.isEmpty) && ProcessInfo.processInfo.systemUptime - start < 15 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { awaitPresentation() }; return
                    }
                    self.window.displayIfNeeded()
                    maxGap = max(maxGap, ProcessInfo.processInfo.systemUptime - lastTick)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                        timer.invalidate()
                        let elapsed = ProcessInfo.processInfo.systemUptime - start
                        var measurement: [String: Any] = ["operation": label, "commandSeconds": command, "settledSeconds": elapsed, "maxMainThreadGapSeconds": maxGap, "heartbeatTicks": ticks, "validDocument": self.document != nil && !self.output.text.string.isEmpty, "reading": self.readingMode, "visibleUnits": self.output.text.string.utf16.count]
                        if label.contains("tail"), let layout = self.output.text.layoutManager, let container = self.output.text.textContainer {
                            let visible = self.output.text.visibleRect.offsetBy(dx: -self.output.text.textContainerOrigin.x, dy: -self.output.text.textContainerOrigin.y)
                            let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
                            let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
                            measurement["tailVisible"] = NSMaxRange(characters) >= self.output.text.string.utf16.count - 1
                        }
                        results.append(measurement)
                        let line = String(format: "%@: command %.3fs; settled %.3fs; max main gap %.3fs\n", label, command, elapsed, maxGap)
                        FileHandle.standardOutput.write(Data(line.utf8)); save(); then()
                    }
                }
                awaitPresentation()
            }
        }
        window.setContentSize(NSSize(width: 1440, height: 1024)); fitWindowToScreen()
        split.setPosition(split.bounds.width / 2, ofDividerAt: 0)
        applyTheme(1); setReadingMode(true)
        formatPicker.selectItem(at: 0); loadSource("")
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(sample, forType: .string)
        let steps: [(String, () -> Void)] = [
            ("paste-5MB", { self.window.makeFirstResponder(self.source.text); self.source.text.pasteAsPlainText(nil) }),
            ("collapse-all", { self.collapseAll(nil) }),
            ("expand-all", { self.expandAll(nil) }),
            ("switch-JSON-cold", { self.setReadingMode(false) }),
            ("switch-reading-warm-1", { self.setReadingMode(true) }),
            ("switch-JSON-warm-1", { self.setReadingMode(false) }),
            ("switch-reading-warm-2", { self.setReadingMode(true) }),
            ("switch-JSON-warm-2", { self.setReadingMode(false) }),
            ("switch-reading-warm-3", { self.setReadingMode(true) }),
            ("fold-one", { self.toggle("0/0") }),
            ("unfold-one", { self.toggle("0/0") }),
            ("fold-string-cold", { if let id = self.output.stringProjection?.regions.first?.id { self.toggle(id) } }),
            ("switch-JSON-with-folded-string", { self.setReadingMode(false) }),
            ("switch-reading-with-folded-string", { self.setReadingMode(true) }),
            ("unfold-string", { if let id = self.collapsedStrings.first { self.toggle(id) } }),
            ("collapse-all-warm", { self.collapseAll(nil) }),
            ("expand-all-warm", { self.expandAll(nil) }),
            ("theme-dark", { self.applyTheme(2) }),
            ("theme-light", { self.applyTheme(1) }),
            ("scroll-reading-tail", {
                let range = NSRange(location: self.output.text.string.utf16.count, length: 0)
                self.output.text.setSelectedRange(range); self.output.text.scrollRangeToVisible(range)
            }),
            ("switch-JSON-at-tail", { self.setReadingMode(false) }),
            ("switch-reading-at-tail", { self.setReadingMode(true) }),
            ("return-reading-start", {
                self.output.text.setSelectedRange(NSRange(location: 0, length: 0)); self.output.text.scrollToBeginningOfDocument(nil)
            })
        ]
        func run(_ index: Int) {
            guard index < steps.count else {
                let expected = try? ReadingProjection(self.outputFullText).text
                let correct = self.source.text.string == sample && self.output.text.string == expected && self.output.text.string.utf16.count > 5_000_000 && self.document != nil
                results.append(["operation": "final-integrity", "passed": correct]); save()
                NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects(oldClipboard)
                NSApp.terminate(nil); return
            }
            measure(steps[index].0, action: steps[index].1) { run(index + 1) }
        }
        run(0)
    }
}
