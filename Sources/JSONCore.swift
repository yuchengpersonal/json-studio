import Foundation

struct JSONIssue: Error, CustomStringConvertible {
    let message: String
    let offset: Int
    let line: Int
    let column: Int
    var description: String { "第 \(line) 行，第 \(column) 列：\(message)" }
}

indirect enum JSONValue {
    case object([(String, JSONValue)])
    case array([JSONValue])
    case scalar(String)

    var children: [(String?, JSONValue)] {
        switch self {
        case .object(let pairs): return pairs.map { ($0.0, $0.1) }
        case .array(let items): return items.map { (nil, $0) }
        case .scalar: return []
        }
    }
    var isContainer: Bool {
        switch self { case .scalar: return false; default: return true }
    }
    var delimiters: (String, String) {
        if case .object = self { return ("{", "}") }
        return ("[", "]")
    }
    var compact: String {
        switch self {
        case .scalar(let raw): return raw
        case .array(let items): return "[" + items.map(\.compact).joined(separator: ",") + "]"
        case .object(let pairs): return "{" + pairs.map { $0.0 + ":" + $0.1.compact }.joined(separator: ",") + "}"
        }
    }
}

// UTF-16 offsets match NSTextView; scalar tokens stay verbatim to avoid numeric rounding.
struct JSONParser {
    private let chars: [UInt16]
    private var cursor = 0
    private var nodeCount = 0
    init(_ source: String) { chars = Array(source.utf16) }
    mutating func parse() throws -> JSONValue {
        whitespace()
        let value = try value(depth: 0)
        whitespace()
        guard cursor == chars.count else { throw issue("JSON 末尾存在多余字符") }
        return value
    }
    // The result pane displays JSONL records as separate, pretty-printed values.
    // This reader accepts whitespace between records, never concatenated tokens.
    mutating func parseSequence() throws -> [JSONValue] {
        var values: [JSONValue] = []
        whitespace()
        while cursor < chars.count {
            values.append(try value(depth: 0))
            let end = cursor
            whitespace()
            if cursor < chars.count && cursor == end { throw issue("记录之间需要换行或空白") }
        }
        guard !values.isEmpty else { throw issue("没有可解析的 JSON 记录") }
        return values
    }
    private func issue(_ message: String) -> JSONIssue {
        var line = 1, column = 1
        for c in chars.prefix(cursor) {
            if c == 10 { line += 1; column = 1 } else { column += 1 }
        }
        return JSONIssue(message: message, offset: cursor, line: line, column: column)
    }
    private mutating func whitespace() {
        while cursor < chars.count && [9, 10, 13, 32].contains(chars[cursor]) { cursor += 1 }
    }
    private mutating func consume(_ c: UInt16) -> Bool {
        guard cursor < chars.count && chars[cursor] == c else { return false }
        cursor += 1
        return true
    }
    private func slice(_ start: Int) -> String { String(decoding: chars[start..<cursor], as: UTF16.self) }
    private mutating func string() throws -> String {
        let start = cursor
        guard consume(34) else { throw issue("对象的键必须使用双引号") }
        while cursor < chars.count {
            let c = chars[cursor]; cursor += 1
            if c == 34 { return slice(start) }
            if c < 32 { cursor -= 1; throw issue("字符串中存在未转义的控制字符") }
            if c == 92 {
                guard cursor < chars.count else { throw issue("转义序列未完成") }
                let escape = chars[cursor]; cursor += 1
                if escape == 117 {
                    for _ in 0..<4 {
                        guard cursor < chars.count && isHex(chars[cursor]) else { throw issue("Unicode 转义需要 4 位十六进制数字") }
                        cursor += 1
                    }
                } else if ![34, 92, 47, 98, 102, 110, 114, 116].contains(escape) { cursor -= 1; throw issue("无效的转义字符") }
            }
        }
        throw issue("字符串缺少结束双引号")
    }
    private func isHex(_ c: UInt16) -> Bool { (48...57).contains(c) || (65...70).contains(c) || (97...102).contains(c) }
    private func isDigit(_ c: UInt16) -> Bool { (48...57).contains(c) }
    private mutating func number() throws -> String {
        let start = cursor
        _ = consume(45)
        guard cursor < chars.count else { throw issue("数字不完整") }
        if !consume(48) {
            guard cursor < chars.count && (49...57).contains(chars[cursor]) else { throw issue("无效的数字") }
            while cursor < chars.count && isDigit(chars[cursor]) { cursor += 1 }
        }
        if consume(46) {
            let digits = cursor
            while cursor < chars.count && isDigit(chars[cursor]) { cursor += 1 }
            guard digits != cursor else { throw issue("小数点后缺少数字") }
        }
        if consume(101) || consume(69) {
            if !consume(43) { _ = consume(45) }
            let digits = cursor
            while cursor < chars.count && isDigit(chars[cursor]) { cursor += 1 }
            guard digits != cursor else { throw issue("指数部分缺少数字") }
        }
        return slice(start)
    }
    private mutating func value(depth: Int) throws -> JSONValue {
        guard depth < 256 else { throw issue("嵌套超过 256 层，请简化数据结构") }
        nodeCount += 1
        guard nodeCount <= 500_000 else { throw issue("数据节点超过 500,000 个，请拆分文件") }
        whitespace()
        guard cursor < chars.count else { throw issue("需要 JSON 值") }
        switch chars[cursor] {
        case 123:
            cursor += 1; whitespace()
            var pairs: [(String, JSONValue)] = []
            if consume(125) { return .object(pairs) }
            while true {
                whitespace(); let key = try string(); whitespace()
                guard consume(58) else { throw issue("键后缺少冒号") }
                pairs.append((key, try value(depth: depth + 1))); whitespace()
                if consume(125) { break }
                guard consume(44) else { throw issue("需要逗号或右花括号") }
            }
            return .object(pairs)
        case 91:
            cursor += 1; whitespace()
            var items: [JSONValue] = []
            if consume(93) { return .array(items) }
            while true {
                items.append(try value(depth: depth + 1)); whitespace()
                if consume(93) { break }
                guard consume(44) else { throw issue("需要逗号或右方括号") }
            }
            return .array(items)
        case 34: return .scalar(try string())
        case 45, 48...57: return .scalar(try number())
        default:
            for literal in ["true", "false", "null"] {
                let units = Array(literal.utf16)
                if chars.count - cursor >= units.count && Array(chars[cursor..<(cursor + units.count)]) == units {
                    cursor += units.count; return .scalar(literal)
                }
            }
            throw issue("无效的 JSON 值")
        }
    }
}

enum InputFormat: String, Codable { case auto = "自动", json = "JSON", jsonl = "JSONL" }
struct ParsedDocument {
    let values: [JSONValue]
    let format: InputFormat
    static func parseResult(_ text: String, format: InputFormat) throws -> ParsedDocument {
        if format != .jsonl { return try parse(text, hint: .json) }
        var parser = JSONParser(text)
        return ParsedDocument(values: try parser.parseSequence(), format: .jsonl)
    }
    static func parse(_ text: String, hint: InputFormat = .auto) throws -> ParsedDocument {
        let source = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let bomOffset = text.hasPrefix("\u{FEFF}") ? 1 : 0
        var wholeError: Error?
        if hint != .jsonl {
            do {
                var parser = JSONParser(source)
                return ParsedDocument(values: [try parser.parse()], format: .json)
            } catch {
                if let issue = error as? JSONIssue {
                    wholeError = JSONIssue(message: issue.message, offset: issue.offset + bomOffset, line: issue.line, column: issue.column + (issue.line == 1 ? bomOffset : 0))
                } else { wholeError = error }
                if hint == .json || !source.contains("\n") { throw wholeError! }
            }
        }
        var values: [JSONValue] = [], offset = text.hasPrefix("\u{FEFF}") ? 1 : 0
        for (index, raw) in source.components(separatedBy: "\n").enumerated() {
            defer { offset += raw.utf16.count + 1 }
            if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            do {
                var parser = JSONParser(raw)
                values.append(try parser.parse())
            } catch let error as JSONIssue {
                // For malformed multiline JSON, report the original whole-document error.
                if hint == .auto && values.isEmpty {
                    throw wholeError ?? error
                }
                throw JSONIssue(message: "JSONL：" + error.message, offset: offset + error.offset, line: index + 1, column: error.column)
            }
        }
        guard !values.isEmpty else { throw JSONIssue(message: "没有可解析的 JSON 记录", offset: 0, line: 1, column: 1) }
        return ParsedDocument(values: values, format: .jsonl)
    }
    func exported(as format: InputFormat, indent: Int = 2) -> String {
        if format == .jsonl {
            // A JSON array converts to one JSONL record per array element.
            if self.format == .json, values.count == 1, case .array(let items) = values[0] {
                return items.map(\.compact).joined(separator: "\n") + (items.isEmpty ? "" : "\n")
            }
            return values.map(\.compact).joined(separator: "\n") + "\n"
        }
        let root: JSONValue = self.format == .jsonl ? .array(values) : values[0]
        return RenderedJSON(values: [root], collapsed: [], indent: indent).text + "\n"
    }
    func validateRenderingBudget(indent: Int = 2) throws {
        var units = 0, nodes = 0
        func visit(_ value: JSONValue, depth: Int, keyLength: Int = 0) throws {
            nodes += 1
            units += depth * indent + keyLength + 8
            if case .scalar(let text) = value { units += text.utf16.count }
            guard units <= 6_000_000 && nodes <= 500_000 else {
                throw JSONIssue(message: "展开后内容过大，请拆分文件后查看（最多 600 万字符 / 50 万节点）", offset: 0, line: 1, column: 1)
            }
            switch value {
            case .object(let pairs): for (key, child) in pairs { try visit(child, depth: depth + 1, keyLength: key.utf16.count) }
            case .array(let children): for child in children { try visit(child, depth: depth + 1) }
            case .scalar: break
            }
        }
        for value in values { try visit(value, depth: 0) }
    }
}

struct FoldMarker {
    let line: Int
    let path: String
    let collapsed: Bool
}
struct RenderedJSON {
    var text = ""
    var markers: [FoldMarker] = []
    init(values: [JSONValue], collapsed: Set<String>, indent: Int = 2) {
        var lines: [String] = []
        func render(_ value: JSONValue, key: String?, depth: Int, path: String, comma: Bool) {
            let padding = String(repeating: " ", count: depth * indent)
            let prefix = padding + (key.map { $0 + ": " } ?? "")
            let suffix = comma ? "," : ""
            guard value.isContainer else { lines.append(prefix + value.compact + suffix); return }
            let (open, close) = value.delimiters
            let children = value.children
            if children.isEmpty { lines.append(prefix + open + close + suffix); return }
            let isCollapsed = collapsed.contains(path)
            markers.append(FoldMarker(line: lines.count, path: path, collapsed: isCollapsed))
            if isCollapsed { lines.append(prefix + open + " … " + close + suffix); return }
            lines.append(prefix + open)
            for (index, child) in children.enumerated() {
                render(child.1, key: child.0, depth: depth + 1, path: path + "/\(index)", comma: index < children.count - 1)
            }
            lines.append(padding + close + suffix)
        }
        for (index, value) in values.enumerated() {
            if index > 0 { lines.append("") }
            render(value, key: nil, depth: 0, path: "\(index)", comma: false)
        }
        text = lines.joined(separator: "\n")
    }
    static func allPaths(_ values: [JSONValue]) -> Set<String> {
        var result: Set<String> = []
        func walk(_ value: JSONValue, _ path: String) {
            if value.isContainer && !value.children.isEmpty { result.insert(path) }
            for (i, child) in value.children.enumerated() { walk(child.1, path + "/\(i)") }
        }
        for (i, value) in values.enumerated() { walk(value, "\(i)") }
        return result
    }
}

struct TextLineIndex {
    let starts: [Int]
    init(_ text: String) {
        let units = Array(text.utf16)
        var result = [0]
        for (i, unit) in units.enumerated() {
            if unit == 10 || unit == 0x2028 || unit == 0x2029 || (unit == 13 && (i + 1 == units.count || units[i + 1] != 10)) { result.append(i + 1) }
        }
        starts = result
    }
    func line(at offset: Int) -> Int {
        var low = 0, high = starts.count
        while low < high {
            let mid = (low + high) / 2
            if starts[mid] <= offset { low = mid + 1 } else { high = mid }
        }
        return max(0, low - 1)
    }
    func position(at offset: Int) -> (line: Int, column: Int) {
        let index = line(at: offset)
        return (index + 1, max(0, offset - starts[index]) + 1)
    }
}
