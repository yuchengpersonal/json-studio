import Foundation

@main struct CoreTests {
    static func main() throws {
        var count = 0, failures: [String] = []
        func test(_ label: String, _ body: () throws -> Bool) {
            count += 1
            do { if try !body() { failures.append(label); print("FAIL \(label)") } }
            catch { failures.append(label); print("FAIL \(label): \(error)") }
        }
        let valid = ["{}", "[]", "null", "true", "false", "0", "-0", "-12.25e+07", "1E-10", #""hello\n世界\uD83D\uDE00""#, " { \"a\" : [1, true, null, {}] } ", #"{"quote":"a\"b","slash":"\\/","x":"\b\f\r\t"}"#]
        for text in valid {
            test("valid \(text)") {
                let doc = try ParsedDocument.parse(text, hint: .json)
                _ = try JSONSerialization.jsonObject(with: Data(doc.exported(as: .json).utf8), options: [.fragmentsAllowed])
                return doc.values.count == 1
            }
        }
        let invalid = ["", " ", "{", "[", "{a:1}", "{'a':1}", "[1,]", "{\"a\":1,}", "01", "-01", "+1", ".2", "1.", "1e", "1e+", "NaN", "Infinity", "undefined", "true false", "{}{}", #""\q""#, #""\uZZZZ""#, "\"a\nb\"", "{\"a\" 1}", "[1 2]", "/*comment*/{}"]
        for text in invalid {
            test("invalid \(text.debugDescription)") {
                do { _ = try ParsedDocument.parse(text, hint: .json); return false } catch { return error is JSONIssue }
            }
        }
        test("preserve large integers, exponent, negative zero, decimal precision") {
            let text = "[9007199254740993123456789,1.2345678901234567890123456789,1e999,-0]"
            return try ParsedDocument.parse(text).values[0].compact == text
        }
        test("preserve duplicate keys and ordering") {
            let text = #"{"a":1,"a":2,"z":0}"#
            return try ParsedDocument.parse(text).values[0].compact == text
        }
        test("preserve string escapes verbatim") {
            let text = #"{"x":"\u4e2d\u6587\n\/"}"#
            return try ParsedDocument.parse(text).values[0].compact == text
        }
        test("UTF-8 BOM JSON") { try ParsedDocument.parse("\u{FEFF}{\"a\":1}").values[0].compact == "{\"a\":1}" }
        test("auto JSONL") {
            let doc = try ParsedDocument.parse("{\"a\":1}\n{\"a\":2}\n")
            return doc.format == .jsonl && doc.values.count == 2
        }
        test("JSONL CRLF, blank lines and BOM") {
            let doc = try ParsedDocument.parse("\u{FEFF}{\"a\":1}\r\n\r\n {\"a\":2}\r\n", hint: .jsonl)
            return doc.values.count == 2
        }
        test("single-line JSONL respects explicit hint") { try ParsedDocument.parse("42", hint: .jsonl).format == .jsonl }
        test("JSONL allows scalar and null records") { try ParsedDocument.parse("1\nnull\n\"str\"\ntrue", hint: .jsonl).values.count == 4 }
        test("invalid JSONL reports original line") {
            do { _ = try ParsedDocument.parse("{}\n\n{bad}\n", hint: .jsonl); return false }
            catch let e as JSONIssue { return e.line == 3 && e.offset == 5 && e.column == 2 }
        }
        test("forced JSON rejects JSONL") {
            do { _ = try ParsedDocument.parse("{}\n{}", hint: .json); return false } catch { return true }
        }
        test("multiline malformed JSON uses sensible error") {
            do { _ = try ParsedDocument.parse("{\n  \"x\": 1,\n}"); return false }
            catch let e as JSONIssue { return e.line == 3 }
        }
        test("depth limit protects stack") {
            do { _ = try ParsedDocument.parse(String(repeating: "[", count: 300) + "0" + String(repeating: "]", count: 300)); return false }
            catch let e as JSONIssue { return e.message.contains("256") }
        }
        test("JSONL to JSON array") {
            let doc = try ParsedDocument.parse("{\"n\":1}\n{\"n\":2}", hint: .jsonl)
            return try ParsedDocument.parse(doc.exported(as: .json)).values[0].compact == "[{\"n\":1},{\"n\":2}]"
        }
        test("JSON array to JSONL records") {
            let doc = try ParsedDocument.parse("[1,{\"x\":2},null]")
            return doc.exported(as: .jsonl) == "1\n{\"x\":2}\nnull\n"
        }
        test("empty JSON array becomes empty JSONL") { try ParsedDocument.parse("[]").exported(as: .jsonl) == "" }
        test("single JSON object to one JSONL record") { try ParsedDocument.parse("{\"a\":1}").exported(as: .jsonl) == "{\"a\":1}\n" }
        test("fold metadata and output do not mutate source AST") {
            let doc = try ParsedDocument.parse(#"{"a":[1,{"b":2}],"c":{}}"#)
            let expanded = RenderedJSON(values: doc.values, collapsed: [])
            let folded = RenderedJSON(values: doc.values, collapsed: ["0/0"])
            return expanded.markers.count == 3 && folded.text.contains("\"a\": [ … ]") && doc.values[0].compact == #"{"a":[1,{"b":2}],"c":{}}"#
        }
        test("Unicode error offsets use UTF-16") {
            do { _ = try ParsedDocument.parse("{\"😀\":bad}", hint: .json); return false }
            catch let e as JSONIssue { return e.offset == 6 && e.column == 7 }
        }
        test("BOM error maps to original source offset") {
            do { _ = try ParsedDocument.parse("\u{FEFF}{bad}", hint: .json); return false }
            catch let e as JSONIssue { return e.offset == 2 }
        }
        test("invalid escape points at offending character") {
            do { _ = try ParsedDocument.parse(#""\q""#, hint: .json); return false }
            catch let e as JSONIssue { return e.offset == 2 }
        }
        test("unescaped newline points at original character") {
            do { _ = try ParsedDocument.parse("\"a\nb\"", hint: .json); return false }
            catch let e as JSONIssue { return e.offset == 2 && e.line == 1 }
        }
        test("4-space rendering and export remain valid") {
            let doc = try ParsedDocument.parse(#"{"a":{"b":1}}"#)
            let text = doc.exported(as: .json, indent: 4)
            let roundtrip = try ParsedDocument.parse(text).values[0].compact
            return text.contains("\n        \"b\": 1") && roundtrip == doc.values[0].compact
        }
        test("ordinary data passes rendering budget") {
            let doc = try ParsedDocument.parse(#"{"a":[1,2,3]}"#)
            try doc.validateRenderingBudget(indent: 4); return true
        }
        test("small but deeply indented data cannot expand without bound") {
            let text = String(repeating: "[", count: 200) + "[" + Array(repeating: "0", count: 20_000).joined(separator: ",") + "]" + String(repeating: "]", count: 200)
            let doc = try ParsedDocument.parse(text)
            do { try doc.validateRenderingBudget(); return false }
            catch let e as JSONIssue { return e.message.contains("展开后") }
        }
        test("node cap stops extremely wide arrays") {
            let text = "[" + Array(repeating: "0", count: 500_001).joined(separator: ",") + "]"
            do { _ = try ParsedDocument.parse(text, hint: .json); return false }
            catch let e as JSONIssue { return e.message.contains("500,000") }
        }
        test("line index handles CRLF, CR, LF and UTF-16 emoji") {
            let index = TextLineIndex("😀\r\nx\ry\nz")
            return index.starts == [0,4,6,8] && index.position(at: 4).line == 2 && index.position(at: 2).column == 3 && index.line(at: 8) == 3
        }
        test("line index includes final empty line") { TextLineIndex("a\n").position(at: 2).line == 2 }
        let testDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("build/CoreFixtures", isDirectory: true)
        try FileManager.default.createDirectory(at: testDirectory, withIntermediateDirectories: true)
        test("atomic raw save preserves whitespace and invalid drafts") {
            let url = testDirectory.appendingPathComponent("raw.json")
            let raw = " {\n  \"draft\": \n"
            try LocalFile.write(raw, to: url)
            return try LocalFile.read(url) == raw
        }
        test("atomic overwrite and empty raw save") {
            let url = testDirectory.appendingPathComponent("raw.json")
            try LocalFile.write("first", to: url); try LocalFile.write("", to: url)
            return try LocalFile.read(url) == ""
        }
        test("UTF-8 BOM file is not silently rewritten on read") {
            let url = testDirectory.appendingPathComponent("bom.json")
            try LocalFile.write("\u{FEFF}{}\r\n", to: url)
            return try LocalFile.read(url) == "\u{FEFF}{}\r\n"
        }
        test("invalid UTF-8 file fails with clear error") {
            let url = testDirectory.appendingPathComponent("bad-utf8.json")
            try Data([0xFF,0xFE,0x80]).write(to: url)
            do { _ = try LocalFile.read(url); return false } catch { return error.localizedDescription.contains("UTF-8") }
        }
        test("file size guard enforced before decoding") {
            let url = testDirectory.appendingPathComponent("size.json")
            try LocalFile.write("123456", to: url)
            do { _ = try LocalFile.read(url, maxBytes: 5); return false } catch { return true }
        }
        test("failed save does not destroy existing file") {
            let url = testDirectory.appendingPathComponent("protected.json")
            try LocalFile.write("original", to: url)
            do { try LocalFile.write("new", to: testDirectory.appendingPathComponent("missing/target.json")); return false }
            catch { return try LocalFile.read(url) == "original" }
        }
        test("legacy workspace reads raw content, path, format and saved baseline") {
            let directory = testDirectory.appendingPathComponent("legacy-roundtrip-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = SessionStore(directory: directory)
            let draft = WorkspaceDraft(text: "{\"draft\":", filePath: "/tmp/example.json", savedText: "{}", format: .jsonl, modifiedAt: Date())
            try PrivateStorage.prepare(directory)
            try PrivateStorage.write(JSONEncoder().encode(draft), to: store.url)
            let recovered = store.loadLegacyDraft()
            return recovered?.text == draft.text && recovered?.filePath == draft.filePath && recovered?.savedText == "{}" && recovered?.format == .jsonl
        }
        test("corrupt workspace does not crash startup") {
            let directory = testDirectory.appendingPathComponent("corrupt-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = SessionStore(directory: directory)
            try PrivateStorage.prepare(directory)
            try Data([0xFF,0x00]).write(to: store.url)
            return store.loadLegacyDraft() == nil
        }
        test("legacy workspace recovers incomplete pretty JSONL in the result pane") {
            let directory = testDirectory.appendingPathComponent("legacy-result-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = SessionStore(directory: directory)
            let draft = WorkspaceDraft(text: "{\n\"a\":", filePath: nil, savedText: "{}", format: .jsonl, modifiedAt: Date(), resultDraft: "{\n\"a\":", resultFormat: .jsonl)
            try PrivateStorage.prepare(directory)
            try PrivateStorage.write(JSONEncoder().encode(draft), to: store.url)
            let recovered = store.loadLegacyDraft()
            return recovered?.resultDraft == draft.resultDraft && recovered?.resultFormat == .jsonl
        }
        test("older workspace schema without result fields remains readable") {
            let store = SessionStore(directory: testDirectory.appendingPathComponent("legacy-session"))
            try FileManager.default.createDirectory(at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(#"{"text":"{}","savedText":"","format":"自动","modifiedAt":0}"#.utf8).write(to: store.url)
            return store.loadLegacyDraft()?.text == "{}" && store.loadLegacyDraft()?.resultDraft == nil
        }
        test("editable JSONL accepts pretty records and preserves raw numeric tokens") {
            let doc = try ParsedDocument.parseResult("{\n  \"n\": 9007199254740993123456789\n}\n\n{\n  \"ok\": true\n}", format: .jsonl)
            return doc.values.count == 2 && doc.exported(as: .jsonl) == "{\"n\":9007199254740993123456789}\n{\"ok\":true}\n"
        }
        for bad in ["{}{}", "truefalse", "1{}", "{\n\"x\":\n}"] {
            test("editable JSONL rejects malformed sequence \(bad)") {
                do { _ = try ParsedDocument.parseResult(bad, format: .jsonl); return false } catch { return true }
            }
        }
        test("fold projection hides nested data without modifying full text") {
            let full = "{\n  \"😀\": {\n    \"x\": 1\n  },\n  \"z\": 2\n}"
            let p = FoldProjection(full, collapsed: ["0/0"])
            return p.fullText == full && p.text == "{\n  \"😀\": { … },\n  \"z\": 2\n}" && p.markers.count == 2
        }
        test("fold mapping after emoji and hidden subtree") {
            let full = "{\n  \"😀\": {\n    \"x\": 1\n  },\n  \"z\": 2\n}"
            let p = FoldProjection(full, collapsed: ["0/0"])
            let visible = (p.text as NSString).range(of: "2")
            return p.fullRange(visible) == (full as NSString).range(of: "2") && p.fullRange(NSRange(location: 0, length: p.text.utf16.count)).length == full.utf16.count
        }
        test("fold scanner ignores braces commas escaped quotes inside strings") {
            let full = #"{"s":"} [, \\\"","a":{"b":1},"z":[2,3]}"#
            let p = FoldProjection(full, collapsed: ["0/1"])
            return p.paths == ["0", "0/1", "0/2"] && p.text.contains("\"a\":{ … }") && p.text.contains("[2,3]")
        }
        test("folded root hides descendant controls") {
            let p = FoldProjection("{\n\"a\": {\"b\": 1}\n}", collapsed: ["0", "0/0"])
            return p.text == "{ … }" && p.markers.count == 1 && p.gaps.count == 1
        }
        test("fold ellipses identify visible containers even when they share a line") {
            let projection = FoldProjection(#"{"😀…":{"hidden":[1]},"b":[2]}"#, collapsed: ["0/0", "0/0/0", "0/1"])
            let text = projection.text as NSString
            let object = text.range(of: "{ … }")
            let array = text.range(of: "[ … ]")
            return object.location != NSNotFound && array.location != NSNotFound &&
                projection.placeholders.map(\.id) == ["0/0", "0/1"] &&
                projection.placeholders.map(\.range) == [
                    NSRange(location: object.location + 2, length: 1),
                    NSRange(location: array.location + 2, length: 1),
                ]
        }
        test("fold paths account for scalar JSONL records") {
            let p = FoldProjection("1\n\"x\"\n{\n\"a\": [2]\n}", collapsed: ["2/0"])
            return p.paths == ["2", "2/0"] && p.text.contains("[ … ]")
        }
        func tokenPairs(_ text: String) -> [(String, JSONTokenKind)] {
            let ns = text as NSString
            return JSONSyntax.tokens(in: text).map { (ns.substring(with: $0.range), $0.kind) }
        }
        test("syntax distinguishes all JSON types") {
            let tokens = tokenPairs(#"{"key":"value","n":-1.25e+9,"b":true,"f":false,"nil":null}"#)
            return tokens.contains { $0 == "\"key\"" && $1 == .key } &&
                tokens.contains { $0 == "\"value\"" && $1 == .string } &&
                tokens.contains { $0 == "-1.25e+9" && $1 == .number } &&
                tokens.filter { $1 == .boolean }.map { $0.0 } == ["true", "false"] &&
                tokens.contains { $0 == "null" && $1 == .null } && tokens.first?.1 == .punctuation
        }
        test("syntax key lookahead handles CRLF and whitespace") {
            tokenPairs("{\"a\" \r\n\t : \"b\"}").filter { $1 == .key }.map { $0.0 } == ["\"a\""]
        }
        test("syntax strings containing JSON keywords stay strings") {
            tokenPairs(#"["true false null 123 : {} []"]"#).filter { $1 != .punctuation }.map { $0.1 } == [.string]
        }
        test("syntax escaped quotes cannot end a string or create keys") {
            let tokens = tokenPairs(#"{"a":"\"fake\": true","b":2}"#)
            return tokens.filter { $1 == .key }.map { $0.0 } == ["\"a\"", "\"b\""] && tokens.filter { $1 == .boolean }.isEmpty
        }
        test("syntax differentiates escape sequences and preserves UTF-16 positions") {
            let text = #"{"中文😀":"你好😀\n\u4e2d\\\/\""}"#
            let tokens = JSONSyntax.tokens(in: text)
            let pairs = tokenPairs(text)
            return pairs.filter { $1 == .escape }.map { $0.0 } == [#"\n"#, #"\u4e2d"#, #"\\"#, #"\/"#, #"\""#] &&
                tokens.last.map { NSMaxRange($0.range) == text.utf16.count } == true
        }
        test("syntax handles root scalars, JSONL and BOM") {
            tokenPairs("\u{FEFF}true\r\nnull\n42\n\"text\"").map { $0.1 } == [.boolean, .null, .number, .string]
        }
        test("syntax handles incomplete string draft and recovers on next line") {
            let tokens = tokenPairs("{\"a\": \"unfinished\n\"b\": false}")
            return tokens.contains { $0 == "\"unfinished" && $1 == .string } && tokens.contains { $0 == "\"b\"" && $1 == .key } && tokens.contains { $1 == .boolean }
        }
        test("syntax does not accept malformed atom prefixes") {
            JSONSyntax.tokens(in: "[truefalse, nullish, 01, 1e, +2, NaN, undefined]").allSatisfy { $0.kind == .punctuation }
        }
        test("syntax accepts precise numbers without conversion") {
            tokenPairs("[-0,9007199254740993123456789,1.234567890123456789,1E-999]").filter { $1 == .number }.map { $0.0 } == ["-0", "9007199254740993123456789", "1.234567890123456789", "1E-999"]
        }
        test("syntax handles folded projection without changing it") {
            tokenPairs(#"{"a": [ … ], "b": null}"#).contains { $0 == "null" && $1 == .null }
        }
        test("syntax cancellation discards partial results") {
            JSONSyntax.tokens(in: String(repeating: "[1,true,null]", count: 50_000), cancelled: { true }).isEmpty
        }
        test("syntax 4.5 MB document retains tokens beyond former cutoff") {
            let row = #"{"name":"中文😀","count":123,"active":true,"empty":null,"text":"line\nnext"}"#
            let large = "[" + Array(repeating: row, count: 60_000).joined(separator: ",") + "]"
            let start = Date()
            let tokens = JSONSyntax.tokens(in: large)
            let tail = tokens.suffix(30)
            print(String(format: "syntax large: %d bytes, %d tokens, %.3fs", large.utf8.count, tokens.count, Date().timeIntervalSince(start)))
            return large.utf8.count > 4_500_000 && tokens.last.map { NSMaxRange($0.range) == large.utf16.count } == true && tail.contains { $0.kind == .key } && tail.contains { $0.kind == .string }
        }
        test("syntax viewport finds a string beginning before the visible area") {
            let tokens = JSONSyntax.tokens(in: "[\"" + String(repeating: "x", count: 1_100_000) + "\",true]")
            let i = JSONSyntax.firstToken(in: tokens, intersecting: NSRange(location: 1_000_001, length: 500))
            return tokens[i].kind == .string && tokens[i].range.location == 1 && tokens[i].range.length == 1_100_002
        }
        test("syntax viewport search handles gaps and end of document") {
            let tokens = JSONSyntax.tokens(in: "  true   false  ")
            return JSONSyntax.firstToken(in: tokens, intersecting: NSRange(location: 0, length: 1)) == 0 &&
                JSONSyntax.firstToken(in: tokens, intersecting: NSRange(location: 6, length: 2)) == 1 &&
                JSONSyntax.firstToken(in: tokens, intersecting: NSRange(location: 16, length: 0)) == tokens.count
        }
        for i in 0..<250 {
            test("generated roundtrip \(i)") {
                let object: [String: Any] = ["id": i, "name": "中文😀\n\(i)", "enabled": i % 2 == 0, "values": [i, i + 1, i + 2], "nested": ["nil": NSNull(), "amount": Double(i) / 10]]
                let original = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
                let parsed = try ParsedDocument.parse(String(decoding: original, as: UTF8.self))
                let pretty = parsed.exported(as: .json)
                let recovered = try JSONSerialization.jsonObject(with: Data(pretty.utf8)) as! NSDictionary
                return recovered == object as NSDictionary
            }
        }
        test("10,000 JSONL record parse / render / export roundtrip") {
            let text = (0..<10_000).map { "{\"id\":\($0),\"name\":\"record\",\"ok\":true}" }.joined(separator: "\n")
            let start = Date()
            let doc = try ParsedDocument.parse(text, hint: .jsonl)
            let rendered = RenderedJSON(values: doc.values, collapsed: [])
            let exported = doc.exported(as: .jsonl)
            let result = try ParsedDocument.parse(exported, hint: .jsonl)
            print(String(format: "10k records: %.3fs; rendered %d UTF-16 units", Date().timeIntervalSince(start), rendered.text.utf16.count))
            return result.values.count == 10_000 && doc.values.count == 10_000
        }
        try runReadingTests(test)
        runPerformanceCoreTests(test)
        runStringFoldTests(test)
        runWorkspaceTests(directory: testDirectory, test: test)
        print("\(count) checks; \(failures.count) failures")
        if !failures.isEmpty { exit(1) }
    }
}
