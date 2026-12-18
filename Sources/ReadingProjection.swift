import Foundation

// The editable JSON stays canonical. This projection decodes one JSON layer for
// reading, retaining UTF-16 mappings and syntax roles even around literal quotes.
struct ReadingProjection {
    struct LimitError: LocalizedError {
        var errorDescription: String? { "阅读排版超过 600 万字符或 25 万行，已切换到 JSON" }
    }
    struct Change {
        let source: NSRange
        let display: NSRange
    }
    struct StringRegion {
        let source: NSRange
        let display: NSRange
        let isKey: Bool
    }
    let source: String
    let text: String
    let changes: [Change]
    let strings: [StringRegion]
    let tokens: [JSONSyntaxToken]
    let lineIndex: TextLineIndex

    // Unpaired surrogates remain visible as escapes rather than being silently
    // replaced by U+FFFD. This also makes copying such non-Unicode input lossless.
    private static func escape(_ u: [UInt16], at i: Int) -> (units: [UInt16], end: Int)? {
        guard i + 1 < u.count, u[i] == 92 else { return nil }
        let simple: UInt16?
        switch u[i + 1] {
        case 34, 92, 47: simple = u[i + 1]
        case 98: simple = 8
        case 102: simple = 12
        case 110: simple = 10
        case 114: simple = 13
        case 116: simple = 9
        default: simple = nil
        }
        if let value = simple { return ([value], i + 2) }
        func hex(_ start: Int) -> UInt16? {
            guard start + 4 <= u.count else { return nil }
            var value: UInt16 = 0
            for c in u[start..<(start + 4)] {
                let digit: UInt16
                switch c { case 48...57: digit = c - 48; case 65...70: digit = c - 55; case 97...102: digit = c - 87; default: return nil }
                value = value * 16 + digit
            }
            return value
        }
        guard u[i + 1] == 117, let value = hex(i + 2) else { return nil }
        if (0xD800...0xDBFF).contains(value) {
            if i + 12 <= u.count, u[i + 6] == 92, u[i + 7] == 117,
               let low = hex(i + 8), (0xDC00...0xDFFF).contains(low) { return ([value, low], i + 12) }
            return (Array(u[i..<(i + 6)]), i + 6)
        }
        if (0xDC00...0xDFFF).contains(value) { return (Array(u[i..<(i + 6)]), i + 6) }
        return ([value], i + 6)
    }

    static func decodedString(_ literal: String) -> String? {
        let u = Array(literal.utf16)
        guard u.count >= 2, u.first == 34, u.last == 34 else { return nil }
        var decoded: [UInt16] = [], i = 1
        while i < u.count - 1 {
            if u[i] == 92 {
                guard let next = escape(u, at: i), next.end <= u.count - 1 else { return nil }
                decoded.append(contentsOf: next.units); i = next.end
            } else {
                guard u[i] != 34, u[i] >= 32 else { return nil }
                decoded.append(u[i]); i += 1
            }
        }
        return String(decoding: decoded, as: UTF16.self)
    }

    static func stringContent(in json: String, at selection: NSRange) -> String? {
        let u = Array(json.utf16)
        var i = 0
        while i < u.count {
            guard u[i] == 34 else { i += 1; continue }
            let start = i
            i += 1
            while i < u.count && u[i] != 34 {
                if u[i] == 92 { i = min(u.count, i + 2) } else { i += 1 }
            }
            guard i < u.count else { return nil }
            i += 1
            if selection.location >= start && selection.location < i && NSMaxRange(selection) <= i {
                return decodedString(String(decoding: u[start..<i], as: UTF16.self))
            }
        }
        return nil
    }

    init(_ source: String, indent: Int = 2, maxDisplayUnits: Int = 6_000_000, cancelled: () -> Bool = { false }) throws {
        self.source = source
        let u = Array(source.utf16)
        var out: [UInt16] = []; out.reserveCapacity(u.count)
        var changes: [Change] = [], regions: [(NSRange, Bool)] = []
        var i = 0, lineStart = 0, nextCheck = 0
        while i < u.count {
            if i >= nextCheck { if cancelled() { throw PresentationCancelled() }; nextCheck = i + 16_384 }
            if out.count >= maxDisplayUnits { throw LimitError() }
            if u[i] != 34 {
                out.append(u[i])
                if u[i] == 10 || u[i] == 13 { lineStart = i + 1 }
                i += 1; continue
            }
            let start = i
            var spaces = 0, lead = lineStart
            while lead < start && (u[lead] == 32 || u[lead] == 9) { spaces += u[lead] == 9 ? 4 : 1; lead += 1 }
            let padding = Array(repeating: UInt16(32), count: min(spaces + indent, 240))
            out.append(34); i += 1
            while i < u.count && u[i] != 34 {
                if i >= nextCheck { if cancelled() { throw PresentationCancelled() }; nextCheck = i + 16_384 }
                if u[i] == 92, let decoded = Self.escape(u, at: i) {
                    let from = i, displayStart = out.count
                    var units = decoded.units, end = decoded.end
                    // A CRLF pair is one line break, even if the two escapes use
                    // different spellings (for example, \u000d followed by \n).
                    if units == [13], let next = Self.escape(u, at: end), next.units == [10] {
                        units.append(10); end = next.end
                    }
                    if out.count + units.count + padding.count > maxDisplayUnits { throw LimitError() }
                    for unit in units {
                        if unit < 32 && ![9, 10, 13].contains(unit) { out.append(0x2400 + unit) }
                        else { out.append(unit) }
                    }
                    if let last = units.last, [10, 13, 0x2028, 0x2029].contains(last) { out.append(contentsOf: padding) }
                    changes.append(Change(source: NSRange(location: from, length: end - from), display: NSRange(location: displayStart, length: out.count - displayStart)))
                    i = end
                } else { out.append(u[i]); i += 1 }
            }
            if i < u.count { out.append(34); i += 1 }
            var after = i
            while after < u.count && [9, 10, 13, 32].contains(u[after]) { after += 1 }
            regions.append((NSRange(location: start, length: i - start), after < u.count && u[after] == 58))
        }
        self.text = String(decoding: out, as: UTF16.self)
        lineIndex = TextLineIndex(self.text)
        if out.count > maxDisplayUnits || lineIndex.starts.count > 250_000 { throw LimitError() }
        self.changes = changes
        self.strings = regions.map { StringRegion(source: $0.0, display: Self.mapRange($0.0, changes: changes, forward: true), isKey: $0.1) }
        var role: JSONTokenKind = .string
        if cancelled() { throw PresentationCancelled() }
        self.tokens = JSONSyntax.tokens(in: source, cancelled: cancelled).map { token in
            if token.kind == .key || token.kind == .string { role = token.kind }
            let kind = token.kind == .escape ? role : token.kind
            return JSONSyntaxToken(range: Self.mapRange(token.range, changes: changes, forward: true), kind: kind)
        }
    }

    // Folding changes structure, not string values. Project the already decoded
    // document instead of decoding megabytes of unchanged strings again.
    init(folding fold: FoldProjection, expanded: ReadingProjection, index: FoldIndex, collapsed: Set<String>) {
        if fold.gaps.isEmpty { self = expanded; return }
        let display = FoldProjection(index: FoldIndex(projecting: index, through: expanded), collapsed: collapsed)
        source = fold.text; text = display.text; lineIndex = TextLineIndex(text)
        func hidden(_ range: NSRange, in gaps: [FoldProjection.Gap]) -> Bool {
            var low = 0, high = gaps.count
            while low < high {
                let mid = (low + high) / 2
                if NSMaxRange(gaps[mid].full) <= range.location { low = mid + 1 } else { high = mid }
            }
            return low < gaps.count && gaps[low].full.location < NSMaxRange(range)
        }
        changes = expanded.changes.filter { !hidden($0.source, in: fold.gaps) }.map {
            Change(source: fold.visibleRange($0.source), display: display.visibleRange($0.display))
        }
        strings = expanded.strings.filter { !hidden($0.source, in: fold.gaps) }.map {
            StringRegion(source: fold.visibleRange($0.source), display: display.visibleRange($0.display), isKey: $0.isKey)
        }
        tokens = expanded.tokens.filter { !hidden($0.range, in: display.gaps) }.map {
            JSONSyntaxToken(range: display.visibleRange($0.range), kind: $0.kind)
        }
    }

    private static func mapOffset(_ offset: Int, changes: [Change], forward: Bool, trailing: Bool) -> Int {
        var low = 0, high = changes.count
        while low < high {
            let mid = (low + high) / 2
            let range = forward ? changes[mid].source : changes[mid].display
            if range.location < offset { low = mid + 1 } else { high = mid }
        }
        guard low > 0 else { return offset }
        let change = changes[low - 1]
        let from = forward ? change.source : change.display, to = forward ? change.display : change.source
        if offset < NSMaxRange(from) { return trailing ? NSMaxRange(to) : to.location }
        return offset + NSMaxRange(to) - NSMaxRange(from)
    }
    private static func mapRange(_ range: NSRange, changes: [Change], forward: Bool) -> NSRange {
        let start = mapOffset(range.location, changes: changes, forward: forward, trailing: false)
        let end = mapOffset(NSMaxRange(range), changes: changes, forward: forward, trailing: range.length > 0)
        return NSRange(location: start, length: max(0, end - start))
    }
    func sourceRange(_ displayRange: NSRange) -> NSRange { Self.mapRange(displayRange, changes: changes, forward: false) }
    func displayRange(_ sourceRange: NSRange) -> NSRange { Self.mapRange(sourceRange, changes: changes, forward: true) }
    func displayOffset(_ sourceOffset: Int) -> Int { Self.mapOffset(sourceOffset, changes: changes, forward: true, trailing: false) }
    func stringContent(at selection: NSRange) -> String? {
        var low = 0, high = strings.count
        while low < high {
            let mid = (low + high) / 2
            if strings[mid].display.location <= selection.location { low = mid + 1 } else { high = mid }
        }
        guard low > 0 else { return nil }
        let region = strings[low - 1]
        guard selection.location < NSMaxRange(region.display), NSMaxRange(selection) <= NSMaxRange(region.display) else { return nil }
        return Self.decodedString((source as NSString).substring(with: region.source))
    }
    func markers(from markers: [FoldMarker]) -> [FoldMarker] {
        let before = TextLineIndex(source), after = lineIndex
        return markers.map { FoldMarker(line: after.line(at: displayOffset(before.starts[$0.line])), path: $0.path, collapsed: $0.collapsed) }
    }
}
