import Foundation

func runStringFoldTests(_ test: (String, () throws -> Bool) -> Void) {
    let source = "{\n  \"summary\": \"**Sample Overview**\\n\\n第一段：耐用 😀。\\n第二段\",\n  \"markdown\": \"Report\\n\\n| 模型 | 用量 |\\n| --- | --- |\\n| qwen | 42 |\\n\",\n  \"tail\": 9007199254740993123456789\n}"
    func project(_ source: String, reading: Bool = true, ids: Set<String>? = nil, containers: Set<String> = [], limit: Int = 64) throws -> (FoldIndex, ReadingProjection?, StringFoldProjection) {
        let index = FoldIndex(source), fold = FoldProjection(index: index, collapsed: containers)
        let readable = reading ? try ReadingProjection(fold.text) : nil
        let selected = ids ?? Set(index.strings.filter { $0.hasLineBreak || $0.range.length >= 82 }.map { "s:\($0.range.location)" })
        return (index, readable, StringFoldProjection(index: index, fold: fold, reading: readable, collapsed: selected, previewUnits: { _ in limit }))
    }
    test("multiline string fold retains heading, quotes and following fields") {
        let (_, reading, folded) = try project(source)
        return folded.text.contains("\"summary\": \"**Sample Overview** …\"") &&
            folded.text.contains("\"markdown\": \"Report …\"") &&
            !folded.text.contains("第一段") && folded.text.contains("9007199254740993123456789") &&
            reading!.text.contains("第一段") && folded.lines.starts.count == 5
    }
    test("folded body copy maps back to the exact decoded multiline string") {
        let (_, reading, folded) = try project(source)
        let value = folded.regions[0]
        return reading!.stringContent(at: folded.fullRange(NSRange(location: value.display.location + 1, length: 0))) == "**Sample Overview**\n\n第一段：耐用 😀。\n第二段"
    }
    test("unfold restores every decoded character without changing canonical JSON") {
        let (_, reading, expanded) = try project(source, ids: [])
        return expanded.text == reading!.text && expanded.placeholders.isEmpty && expanded.regions.count == 2 && reading!.source == source
    }
    test("long soft-wrapped strings can fold without newline escapes") {
        let text = #"{"summary":""# + String(repeating: "长内容 😀 ", count: 40) + #"","tail":true}"#
        let (_, _, folded) = try project(text, limit: 18)
        return folded.regions.count == 1 && folded.placeholders.count == 1 && folded.text.utf16.count < 65 && !folded.text.contains("\u{FFFD}") && folded.text.hasSuffix(",\"tail\":true}")
    }
    test("short plain values and literal backslash n have no fold controls") {
        let text = #"{"name":"初始问候","literal":"\\n and \\u000a","empty":""}"#
        let (_, _, folded) = try project(text)
        return folded.regions.isEmpty && folded.placeholders.isEmpty
    }
    test("encoded newline detection distinguishes escapes from escaped backslashes") {
        let text = #"["a\nb","a\rb","a\u000Ab","a\u2028b","a\\nb","a\\u000ab"]"#
        let index = FoldIndex(text)
        return index.strings.map(\.hasLineBreak) == [true, true, true, true, false, false]
    }
    test("root multiline scalar supports an empty first line preview") {
        let (_, reading, folded) = try project(#""\n\n正文""#)
        return folded.text == "\"…\"" && folded.lines.starts.count == 1 &&
            reading!.stringContent(at: folded.fullRange(NSRange(location: 1, length: 1))) == "\n\n正文"
    }
    test("collapsed JSON preview never cuts through a Unicode escape") {
        let text = #"{"summary":"\u521d\u59cb\n完整正文","tail":42}"#
        let (_, _, folded) = try project(text, reading: false, limit: 8)
        return folded.text == #"{"summary":"\u521d …","tail":42}"# &&
            (try? ParsedDocument.parse(folded.text)) != nil
    }
    test("composed characters remain whole at the preview boundary") {
        let text = #"{"summary":""# + "Cafe\u{0301}😀" + String(repeating: "text", count: 30) + #""}"#
        let (_, _, folded) = try project(text, limit: 4)
        return folded.text.contains("\"Caf …\"") && !folded.text.contains("\u{FFFD}")
    }
    test("JSON Emoji surrogate pairs stay together in abbreviated previews") {
        let text = #"{"summary":"\uD83D\uDE00\nbody"}"#
        let (_, _, short) = try project(text, reading: false, limit: 6)
        let (_, _, longer) = try project(text, reading: false, limit: 12)
        return short.text == #"{"summary":"…"}"# && longer.text == #"{"summary":"\uD83D\uDE00 …"}"#
    }
    test("multiple folds retain exact following-field UTF-16 mappings") {
        let (_, reading, folded) = try project(source)
        let tail = (folded.text as NSString).range(of: "9007199254740993123456789")
        let actual = reading!.sourceRange(folded.fullRange(tail))
        return actual == (source as NSString).range(of: "9007199254740993123456789") &&
            folded.visibleRange(reading!.displayRange(actual)) == tail
    }
    test("folded preview tokens are ordered, nonoverlapping and accurately typed") {
        let (_, reading, folded) = try project(source)
        let tokens = folded.tokens(from: reading!.tokens)
        var end = 0
        for token in tokens {
            if token.range.location < end || NSMaxRange(token.range) > folded.text.utf16.count { return false }
            end = NSMaxRange(token.range)
        }
        return folded.placeholders.allSatisfy { preview in tokens.contains { $0.kind == .null && $0.range == preview.range } } &&
            tokens.contains { $0.kind == .number && (folded.text as NSString).substring(with: $0.range) == "9007199254740993123456789" }
    }
    test("collapsed ancestors hide string controls and restore their state on reopening") {
        let text = #"{"data":{"summary":"first\nsecond"},"tail":1}"#
        let (index, _, hidden) = try project(text, containers: ["0/0"])
        let (_, _, visible) = try project(text, ids: Set(index.strings.map { "s:\($0.range.location)" }))
        return hidden.regions.isEmpty && hidden.text == #"{"data":{ … },"tail":1}"# && visible.text.contains("first …")
    }
    test("string markers track decoded and hidden line changes") {
        let index = FoldIndex(source), fold = FoldProjection(index: index, collapsed: [])
        let reading = try ReadingProjection(source)
        let strings = StringFoldProjection(index: index, fold: fold, reading: reading, collapsed: Set(index.strings.map { "s:\($0.range.location)" }))
        let markers = strings.markers(from: reading.markers(from: fold.markers), baseLines: reading.lineIndex)
        return Set(markers.map(\.line)).count == markers.count && markers.count == 3 && strings.regions.allSatisfy { value in
            markers.contains { $0.path == value.id && $0.line == strings.lines.line(at: value.display.location) && $0.collapsed }
        }
    }
    test("JSONL string identities remain independent across records") {
        let text = "\"first\\nsecond\"\n{\"summary\":\"head\\nbody\"}\n{\"n\":42}"
        let (_, _, folded) = try project(text)
        return folded.regions.count == 2 && Set(folded.regions.map(\.id)).count == 2 && folded.text == "\"first …\"\n{\"summary\":\"head …\"}\n{\"n\":42}"
    }
    test("escaped field names never become value fold targets") {
        let text = #"{"a\nb":"short","summary":"heading\nbody"}"#
        let index = FoldIndex(text)
        return index.strings.count == 2 && index.strings.filter(\.hasLineBreak).count == 1 && (text as NSString).substring(with: index.strings.last!.range) == #""heading\nbody""#
    }
}
