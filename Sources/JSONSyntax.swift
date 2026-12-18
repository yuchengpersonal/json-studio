import Foundation

enum JSONTokenKind: CaseIterable {
    case key, string, number, boolean, null, escape, punctuation
}

struct JSONSyntaxToken {
    let range: NSRange
    let kind: JSONTokenKind
}

// A tolerant lexer, independent of validation. Offsets always match TextKit's UTF-16
// coordinates; incomplete drafts, JSONL and folded projections can all be colored.
enum JSONSyntax {
    static func tokens(in text: String, cancelled: () -> Bool = { false }) -> [JSONSyntaxToken] {
        let units = Array(text.utf16)
        var result: [JSONSyntaxToken] = []
        var cursor = 0, nextCancellationCheck = 0
        func whitespace(_ c: UInt16) -> Bool { c == 32 || c == 9 || c == 10 || c == 13 }
        func delimiter(_ c: UInt16) -> Bool { whitespace(c) || [34, 44, 58, 91, 93, 123, 125].contains(c) }
        func digit(_ c: UInt16) -> Bool { c >= 48 && c <= 57 }
        func append(_ start: Int, _ end: Int, _ kind: JSONTokenKind) {
            if end > start { result.append(JSONSyntaxToken(range: NSRange(location: start, length: end - start), kind: kind)) }
        }
        func number(_ start: Int, _ end: Int) -> Bool {
            var i = start
            if units[i] == 45 { i += 1 }
            guard i < end else { return false }
            if units[i] == 48 { i += 1 }
            else {
                guard units[i] >= 49 && units[i] <= 57 else { return false }
                while i < end && digit(units[i]) { i += 1 }
            }
            if i < end && units[i] == 46 {
                i += 1
                let fraction = i
                while i < end && digit(units[i]) { i += 1 }
                if i == fraction { return false }
            }
            if i < end && (units[i] == 101 || units[i] == 69) {
                i += 1
                if i < end && (units[i] == 43 || units[i] == 45) { i += 1 }
                let exponent = i
                while i < end && digit(units[i]) { i += 1 }
                if i == exponent { return false }
            }
            return i == end
        }
        while cursor < units.count {
            if cursor >= nextCancellationCheck {
                if cancelled() { return [] }
                nextCancellationCheck = cursor + 16_384
            }
            let start = cursor, c = units[cursor]
            if whitespace(c) || c == 0xFEFF { cursor += 1; continue }
            if c == 34 {
                cursor += 1
                var escapes: [NSRange] = []
                var closed = false
                while cursor < units.count {
                    if cursor >= nextCancellationCheck {
                        if cancelled() { return [] }
                        nextCancellationCheck = cursor + 16_384
                    }
                    let char = units[cursor]
                    if char == 10 || char == 13 { break }
                    cursor += 1
                    if char == 34 { closed = true; break }
                    if char == 92 {
                        let escapeStart = cursor - 1
                        if cursor < units.count && units[cursor] != 10 && units[cursor] != 13 {
                            let unicode = units[cursor] == 117
                            cursor += 1
                            if unicode {
                                var digits = 0
                                while cursor < units.count && digits < 4 {
                                    let h = units[cursor]
                                    guard (48...57).contains(h) || (65...70).contains(h) || (97...102).contains(h) else { break }
                                    cursor += 1; digits += 1
                                }
                            }
                        }
                        escapes.append(NSRange(location: escapeStart, length: cursor - escapeStart))
                    }
                }
                var lookahead = cursor
                while lookahead < units.count && whitespace(units[lookahead]) { lookahead += 1 }
                let kind: JSONTokenKind = closed && lookahead < units.count && units[lookahead] == 58 ? .key : .string
                var segment = start
                for escape in escapes {
                    append(segment, escape.location, kind)
                    append(escape.location, NSMaxRange(escape), .escape)
                    segment = NSMaxRange(escape)
                }
                append(segment, cursor, kind)
            } else if [44, 58, 91, 93, 123, 125].contains(c) {
                cursor += 1; append(start, cursor, .punctuation)
            } else {
                while cursor < units.count && !delimiter(units[cursor]) {
                    cursor += 1
                    if cursor >= nextCancellationCheck {
                        if cancelled() { return [] }
                        nextCancellationCheck = cursor + 16_384
                    }
                }
                let atom = units[start..<cursor]
                if atom.elementsEqual([116, 114, 117, 101]) || atom.elementsEqual([102, 97, 108, 115, 101]) { append(start, cursor, .boolean) }
                else if atom.elementsEqual([110, 117, 108, 108]) { append(start, cursor, .null) }
                else if number(start, cursor) { append(start, cursor, .number) }
            }
        }
        return result
    }

    // Binary search also finds a long string that starts before the viewport.
    static func firstToken(in tokens: [JSONSyntaxToken], intersecting range: NSRange) -> Int {
        var low = 0, high = tokens.count
        while low < high {
            let mid = (low + high) / 2
            if NSMaxRange(tokens[mid].range) <= range.location { low = mid + 1 }
            else { high = mid }
        }
        return low
    }
}
