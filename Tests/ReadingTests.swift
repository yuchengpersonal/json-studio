import Foundation

func runReadingTests(_ test: (String, () throws -> Bool) -> Void) throws {
    test("reading decodes requested Chinese fields") {
        let p = try ReadingProjection(#"{"name":"\u521d\u59cb\u95ee\u5019","summary":"(\u8010\u7528)"}"#)
        return p.text == #"{"name":"初始问候","summary":"(耐用)"}"#
    }
    test("reading decodes string keys and keeps key color") {
        let p = try ReadingProjection(#"{"\u540d\u5b57":"中文"}"#)
        let range = (p.text as NSString).range(of: "名字")
        return p.text == #"{"名字":"中文"}"# && p.tokens.contains { $0.kind == .key && NSIntersectionRange($0.range, range).length > 0 }
    }
    test("reading expands two newline escapes into a blank line") {
        let p = try ReadingProjection(#"{"summary":"标题\n\n正文"}"#)
        return p.text.contains("标题\n  \n  正文") && p.stringContent(at: NSRange(location: 13, length: 0)) == "标题\n\n正文"
    }
    test("reading handles all simple escapes exactly once") {
        ReadingProjection.decodedString(#""\"\\\/\b\f\n\r\t""#) == "\"\\/\u{8}\u{C}\n\r\t"
    }
    test("reading never recursively interprets literal backslashes") {
        let p = try ReadingProjection(#"{"literal":"\\u521d\\n","newline":"\n"}"#)
        return p.text.contains(#""literal":"\u521d\n""#) && p.strings.count == 4 && p.stringContent(at: p.strings[1].display) == #"\u521d\n"#
    }
    test("reading combines surrogate pairs into Emoji") {
        try ReadingProjection(#"{"emoji":"\uD83D\uDE00"}"#).text == #"{"emoji":"😀"}"#
    }
    test("reading preserves unpaired surrogates visibly") {
        try ReadingProjection(#"["\uD800","\uDC00","\uD800x"]"#).text == #"["\uD800","\uDC00","\uD800x"]"#
    }
    test("reading represents invisible controls without losing copied bytes") {
        let p = try ReadingProjection(#""\u0000\b\f""#)
        return p.text == "\"␀␈␌\"" && p.stringContent(at: NSRange(location: 1, length: 0)) == "\u{0}\u{8}\u{C}"
    }
    test("reading preserves CRLF as a single break with no injected space") {
        let p = try ReadingProjection(#""a\r\nb\u000d\nend""#)
        return p.text == "\"a\r\n  b\r\n  end\"" && TextLineIndex(p.text).starts.count == 3 &&
            p.stringContent(at: NSRange(location: 1, length: 0)) == "a\r\nb\r\nend"
    }
    test("reading tab is a real tab") { try ReadingProjection(#""a\tb""#).text == "\"a\tb\"" }
    test("reading Unicode line and paragraph separators count as lines") {
        let p = try ReadingProjection(#""a\u2028b\u2029c""#)
        return TextLineIndex(p.text).starts.count == 3 && p.stringContent(at: NSRange(location: 1, length: 0)) == "a\u{2028}b\u{2029}c"
    }
    test("reading quote and brace content cannot create false folds or colors") {
        let source = #"{"summary":"\"quoted\" { } [ ] \n正文","nested":{"ok":true}}"#
        let fold = FoldProjection(source, collapsed: [])
        let p = try ReadingProjection(fold.text)
        let quote = (p.text as NSString).range(of: "quoted")
        return fold.paths == ["0", "0/1"] && p.tokens.contains { $0.kind == .string && NSIntersectionRange($0.range, quote).length > 0 } &&
            p.tokens.filter { $0.kind == .key }.count == 3
    }
    test("reading maps selections around Chinese, Emoji and newlines") {
        let raw = #"{"x":"\u521d\u59cb😀\n后","tail":123}"#
        let p = try ReadingProjection(raw)
        let selected = (p.text as NSString).range(of: "初始😀\n  后")
        let mapped = p.sourceRange(selected)
        return (raw as NSString).substring(with: mapped) == #"\u521d\u59cb😀\n后"# && p.displayRange(mapped) == selected
    }
    test("reading full selection maps back to the entire canonical source") {
        let raw = #"["a\n\n\u521d\uD83D\uDE00",null]"#
        let p = try ReadingProjection(raw)
        return p.sourceRange(NSRange(location: 0, length: p.text.utf16.count)) == NSRange(location: 0, length: raw.utf16.count)
    }
    test("reading token ranges are valid and monotonically ordered") {
        let p = try ReadingProjection(#"{"a":"x\r\n\"q\"\\","n":-0,"b":false,"v":null}"#)
        return p.tokens.allSatisfy { $0.range.location >= 0 && NSMaxRange($0.range) <= p.text.utf16.count } && zip(p.tokens, p.tokens.dropFirst()).allSatisfy { $0.range.location <= $1.range.location }
    }
    test("reading remaps gutter folds after decoded newlines") {
        let source = "{\n  \"text\": \"a\\n\\nb\",\n  \"nested\": {\n    \"ok\": true\n  }\n}"
        let fold = FoldProjection(source, collapsed: []), p = try ReadingProjection(source)
        let marker = p.markers(from: fold.markers).first { $0.path == "0/1" }
        return marker?.line == 4 && marker?.collapsed == false
    }
    test("reading JSONL string values keep record boundaries") {
        let source = "\"first\\nline\"\n\n{\"name\":\"\\u521d\"}"
        let p = try ReadingProjection(source)
        return p.text.contains("first\n  line") && p.text.contains("\"初\"") && p.strings.count == 3
    }
    test("JSON mode copies one JSONL scalar string without merging adjacent records") {
        let json = #""first\nline""# + "\n\n" + #""\u95ee\u5019""#
        return ReadingProjection.stringContent(in: json, at: NSRange(location: 2, length: 0)) == "first\nline" &&
            ReadingProjection.stringContent(in: json, at: NSRange(location: json.utf16.count - 2, length: 0)) == "问候"
    }
    test("reading copy ignores display indentation and quotes") {
        let raw = "{\n  \"markdown\": \"header\\n\\n| a | b |\\n| 1 | 2 |\\n\"\n}"
        let p = try ReadingProjection(raw)
        let value = p.strings.last!
        return p.stringContent(at: NSRange(location: value.display.location + 1, length: 0)) == "header\n\n| a | b |\n| 1 | 2 |\n"
    }
    test("reading copy rejects selection crossing two strings") {
        let p = try ReadingProjection(#"["one","two"]"#)
        return p.stringContent(at: NSRange(location: 2, length: 9)) == nil
    }
    test("reading decoded data and export stay separate") {
        let raw = #"{"name":"\u521d\u59cb","n":9007199254740993123456789,"a":"one\ntwo"}"#
        let doc = try ParsedDocument.parse(raw), p = try ReadingProjection(RenderedJSON(values: doc.values, collapsed: []).text)
        return p.text.contains("初始") && doc.values[0].compact == raw && doc.exported(as: .json).contains(#"one\ntwo"#)
    }
    test("reading projection enforces display expansion budget") {
        do { _ = try ReadingProjection(#""a\n\n\n\n\n\n\n\n""#, indent: 240, maxDisplayUnits: 100); return false }
        catch { return error is ReadingProjection.LimitError }
    }
    test("reading projection enforces line budget") {
        do { _ = try ReadingProjection("\"" + String(repeating: #"\n"#, count: 250_001) + "\""); return false }
        catch { return error is ReadingProjection.LimitError }
    }
    test("fold reverse mapping restores selected tail around a hidden subtree") {
        let full = #"{"a":[1,2,3],"tail":"😀"}"#, fold = FoldProjection(full, collapsed: ["0/0"])
        let tail = (full as NSString).range(of: "\"tail\"")
        return fold.fullRange(fold.visibleRange(tail)) == tail
    }
    test("reading 5 MB document retains decoded content and token bounds") {
        let row = #"{"name":"\u521d\u59cb\u95ee\u5019","summary":"(\u8010\u7528)\n\n"# + String(repeating: "readable ", count: 33) + #""}"#
        let source = "[" + Array(repeating: row, count: 15_000).joined(separator: ",") + "]"
        let start = Date(), p = try ReadingProjection(source)
        print(String(format: "reading large: %d bytes, %d display units, %.3fs", source.utf8.count, p.text.utf16.count, Date().timeIntervalSince(start)))
        return source.utf8.count > 5_000_000 && p.text.hasSuffix("\"}]") && p.text.contains("初始问候") && p.text.contains("(耐用)\n  \n  ") && p.tokens.allSatisfy { NSMaxRange($0.range) <= p.text.utf16.count }
    }
}
