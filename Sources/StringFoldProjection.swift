import Foundation

// A presentation-only layer above structural folding and optional string decoding.
// The canonical string and reading projection always retain the complete value.
struct StringFoldProjection {
    struct Region {
        let id: String
        let canonical: NSRange
        let full: NSRange
        let display: NSRange
        let collapsed: Bool
    }
    let projection: FoldProjection
    let regions: [Region]
    let placeholders: [FoldPlaceholder]
    let lines: TextLineIndex
    var text: String { projection.text }

    init(index: FoldIndex, fold: FoldProjection, reading: ReadingProjection?, collapsed: Set<String>, previewUnits: (NSRange) -> Int = { _ in 64 }) {
        let full = reading?.text ?? fold.text
        let ns = full as NSString
        var candidates: [(String, NSRange, NSRange)] = []
        var replacements: [(String, NSRange, String)] = []
        for value in index.strings {
            // A collapsed ancestor owns the hidden text; it has no visible child controls.
            var low = 0, high = fold.gaps.count
            while low < high {
                let mid = (low + high) / 2
                if NSMaxRange(fold.gaps[mid].full) <= value.range.location { low = mid + 1 } else { high = mid }
            }
            if low < fold.gaps.count && fold.gaps[low].full.location < NSMaxRange(value.range) { continue }
            let folded = fold.visibleRange(value.range)
            let range = reading?.displayRange(folded) ?? folded
            guard range.length > 2, NSMaxRange(range) <= ns.length,
                  value.hasLineBreak || range.length - 2 >= 80 || collapsed.contains("s:\(value.range.location)") else { continue }
            let id = "s:\(value.range.location)"
            candidates.append((id, value.range, range))
            guard collapsed.contains(id) else { continue }
            let body = NSRange(location: range.location + 1, length: range.length - 2)
            let firstBreak = ns.rangeOfCharacter(from: .newlines, options: [], range: body)
            var end = min(NSMaxRange(body), body.location + max(0, min(96, previewUnits(range))))
            if firstBreak.location != NSNotFound { end = min(end, firstBreak.location) }
            if reading == nil {
                // Never split a JSON escape or include an encoded line break in the preview.
                var cursor = body.location, safe = cursor
                while cursor < end {
                    var next = cursor + 1
                    if ns.character(at: cursor) == 92, cursor + 1 < NSMaxRange(body) {
                        let code = ns.character(at: cursor + 1)
                        if code == 110 || code == 114 { break }
                        next = cursor + (code == 117 ? 6 : 2)
                        if code == 117, next <= NSMaxRange(body) {
                            let hex = ns.substring(with: NSRange(location: cursor + 2, length: 4)).lowercased()
                            if ["000a", "000d", "2028", "2029"].contains(hex) { break }
                            if let high = UInt16(hex, radix: 16), (0xD800...0xDBFF).contains(high), next + 6 <= NSMaxRange(body),
                               ns.substring(with: NSRange(location: next, length: 2)) == "\\u",
                               let low = UInt16(ns.substring(with: NSRange(location: next + 2, length: 4)), radix: 16), (0xDC00...0xDFFF).contains(low) { next += 6 }
                        }
                    }
                    guard next <= end else { break }
                    safe = next; cursor = next
                }
                end = safe
            }
            if end > body.location {
                let composed = ns.rangeOfComposedCharacterSequences(for: NSRange(location: body.location, length: end - body.location))
                if NSMaxRange(composed) > end {
                    // Keep the whole final grapheme out rather than splitting Emoji or combining marks.
                    end = ns.rangeOfComposedCharacterSequence(at: end - 1).location
                }
            }
            end = max(body.location, min(end, NSMaxRange(body)))
            let hidden = NSRange(location: end, length: NSMaxRange(body) - end)
            guard hidden.length > 0 else { continue }
            replacements.append((id, hidden, end > body.location ? " …" : "…"))
        }
        var text = "", cursor = 0, visibleUnits = 0
        var gaps: [FoldProjection.Gap] = [], placeholders: [FoldPlaceholder] = []
        for (id, hidden, preview) in replacements {
            let fragment = ns.substring(with: NSRange(location: cursor, length: hidden.location - cursor))
            text += fragment; visibleUnits += fragment.utf16.count
            let visible = NSRange(location: visibleUnits, length: preview.utf16.count)
            text += preview; visibleUnits += visible.length
            gaps.append(FoldProjection.Gap(visible: visible, full: hidden))
            placeholders.append(FoldPlaceholder(id: id, range: visible))
            cursor = NSMaxRange(hidden)
        }
        if gaps.isEmpty { text = full }
        else { text += ns.substring(from: cursor) }
        let projection = FoldProjection(fullText: full, text: text, gaps: gaps)
        self.projection = projection
        self.placeholders = placeholders
        self.lines = gaps.isEmpty && fold.gaps.isEmpty ? (reading?.lineIndex ?? index.lines) : TextLineIndex(text)
        self.regions = candidates.map {
            Region(id: $0.0, canonical: $0.1, full: $0.2, display: projection.visibleRange($0.2), collapsed: collapsed.contains($0.0))
        }
    }

    func fullRange(_ range: NSRange) -> NSRange { projection.fullRange(range) }
    func visibleRange(_ range: NSRange) -> NSRange { projection.visibleRange(range) }

    func region(at selection: NSRange, onSameLine: Bool = true) -> Region? {
        var low = 0, high = regions.count
        while low < high {
            let mid = (low + high) / 2
            if regions[mid].display.location <= selection.location { low = mid + 1 } else { high = mid }
        }
        if low > 0, NSMaxRange(selection) <= NSMaxRange(regions[low - 1].display), selection.location < NSMaxRange(regions[low - 1].display) { return regions[low - 1] }
        if onSameLine, low < regions.count, lines.line(at: selection.location) == lines.line(at: regions[low].display.location) { return regions[low] }
        return nil
    }

    func markers(from structural: [FoldMarker], baseLines: TextLineIndex) -> [FoldMarker] {
        var markers: [Int: FoldMarker] = [:]
        for item in structural {
            guard item.line < baseLines.starts.count else { continue }
            let line = lines.line(at: projection.visibleOffset(baseLines.starts[item.line]))
            markers[line] = FoldMarker(line: line, path: item.path, collapsed: item.collapsed)
        }
        for region in regions {
            let line = lines.line(at: region.display.location)
            if markers[line] == nil { markers[line] = FoldMarker(line: line, path: region.id, collapsed: region.collapsed) }
        }
        return markers.values.sorted { $0.line < $1.line }
    }

    func tokens(from tokens: [JSONSyntaxToken]) -> [JSONSyntaxToken] {
        let gaps = projection.gaps
        if gaps.isEmpty { return tokens }
        var result: [JSONSyntaxToken] = []
        for token in tokens {
            let end = NSMaxRange(token.range)
            var cursor = token.range.location, low = 0, high = gaps.count
            while low < high {
                let mid = (low + high) / 2
                if NSMaxRange(gaps[mid].full) <= cursor { low = mid + 1 } else { high = mid }
            }
            while low < gaps.count && gaps[low].full.location < end {
                if gaps[low].full.location > cursor {
                    result.append(JSONSyntaxToken(range: visibleRange(NSRange(location: cursor, length: min(end, gaps[low].full.location) - cursor)), kind: token.kind))
                }
                cursor = max(cursor, NSMaxRange(gaps[low].full)); low += 1
            }
            if cursor < end { result.append(JSONSyntaxToken(range: visibleRange(NSRange(location: cursor, length: end - cursor)), kind: token.kind)) }
        }
        result += placeholders.map { JSONSyntaxToken(range: $0.range, kind: .null) }
        return result.sorted { $0.range.location < $1.range.location }
    }
}
