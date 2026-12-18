import Foundation

func runPerformanceCoreTests(_ test: (String, () throws -> Bool) -> Void) {
    let source = "{\n  \"intro\": \"\\u521d\\u59cb😀\\n\\n正文\",\n  \"items\": [\n    {\"name\":\"\\u95ee\\u5019\",\"text\":\"a\\r\\nb\\t\\\"quoted\\\"\"},\n    {\"text\":\"literal \\\\n and [ } ]\",\"n\":9007199254740993123456789}\n  ],\n  \"tail\": {\"ok\":true}\n}"
    for collapsed: Set<String> in [[], ["0"], ["0/1"], ["0/1/0"], ["0/1/1"], ["0/2"], ["0/1/0", "0/2"]] {
        test("cached reading fold equals fresh decoding: \(collapsed.sorted())") {
            let index = FoldIndex(source), expanded = try ReadingProjection(source)
            let fold = FoldProjection(index: index, collapsed: collapsed)
            let fast = ReadingProjection(folding: fold, expanded: expanded, index: index, collapsed: collapsed)
            let fresh = try ReadingProjection(fold.text)
            return fast.text == fresh.text && fast.tokens.map(\.range) == fresh.tokens.map(\.range) &&
                fast.tokens.map(\.kind) == fresh.tokens.map(\.kind) &&
                fast.strings.map(\.source) == fresh.strings.map(\.source) && fast.strings.map(\.display) == fresh.strings.map(\.display) &&
                fast.changes.map(\.source) == fresh.changes.map(\.source) && fast.changes.map(\.display) == fresh.changes.map(\.display)
        }
    }
    test("cached JSONL fold retains root numbering and decoded copy") {
        let text = "\"a\\nline\"\n\n{\"name\":\"\\u521d\",\"child\":[1,2]}\n\n{\"name\":\"\\u95ee\"}"
        let index = FoldIndex(text), base = try ReadingProjection(text), collapsed: Set<String> = ["1/1"]
        let fold = FoldProjection(index: index, collapsed: collapsed)
        let fast = ReadingProjection(folding: fold, expanded: base, index: index, collapsed: collapsed)
        let fresh = try ReadingProjection(fold.text)
        return fast.text == fresh.text && fast.strings.indices.allSatisfy { fast.stringContent(at: fast.strings[$0].display) == fresh.stringContent(at: fresh.strings[$0].display) }
    }
    test("binary fold mapping matches linear reference at every boundary") {
        let fold = FoldProjection(source, collapsed: ["0/1/0", "0/2"])
        for offset in 0...fold.text.utf16.count {
            for trailing in [false, true] {
                var delta = 0, expected: Int?
                for gap in fold.gaps {
                    if offset <= gap.visible.location { break }
                    if offset < NSMaxRange(gap.visible) { expected = trailing ? NSMaxRange(gap.full) : gap.full.location; break }
                    delta += gap.full.length - gap.visible.length
                }
                if fold.fullOffset(offset, trailing: trailing) != (expected ?? min(source.utf16.count, offset + delta)) { return false }
            }
        }
        for offset in 0...source.utf16.count {
            for trailing in [false, true] {
                var delta = 0, expected: Int?
                for gap in fold.gaps {
                    if offset <= gap.full.location { break }
                    if offset < NSMaxRange(gap.full) { expected = trailing ? NSMaxRange(gap.visible) : gap.visible.location; break }
                    delta += gap.full.length - gap.visible.length
                }
                if fold.visibleOffset(offset, trailing: trailing) != (expected ?? min(fold.text.utf16.count, offset - delta)) { return false }
            }
        }
        return true
    }
    test("background reading cancellation returns no partial projection") {
        do { _ = try ReadingProjection(String(repeating: #""value\ntext""#, count: 100_000), cancelled: { true }); return false }
        catch { return error is PresentationCancelled }
    }
    test("cached large local fold preserves exact content and projection ranges") {
        let row = #"{"name":"\u521d\u59cb","summary":"line\n\n"# + String(repeating: "text ", count: 80) + #""}"#
        let text = "[" + Array(repeating: row, count: 12_000).joined(separator: ",") + "]"
        let index = FoldIndex(text), base = try ReadingProjection(text), collapsed: Set<String> = ["0/6000"]
        let fold = FoldProjection(index: index, collapsed: collapsed)
        let start = Date(), fast = ReadingProjection(folding: fold, expanded: base, index: index, collapsed: collapsed)
        print(String(format: "cached local fold: %d bytes, %.3fs", text.utf8.count, Date().timeIntervalSince(start)))
        return fast.text == (try ReadingProjection(fold.text)).text && fast.tokens.allSatisfy { NSMaxRange($0.range) <= fast.text.utf16.count }
    }
}
