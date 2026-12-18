import Foundation

struct FoldPlaceholder {
    let id: String
    let range: NSRange
}

// Folding is a projection of the full editable text, never the document itself.
// UTF-16 mapping keeps selections correct around emoji and hidden subtrees.
struct FoldProjection {
    struct Region {
        let path: String
        let range: NSRange
    }
    struct Gap {
        let visible: NSRange
        let full: NSRange
    }
    let fullText: String
    let text: String
    let markers: [FoldMarker]
    let gaps: [Gap]
    let placeholders: [FoldPlaceholder]
    let paths: Set<String>

    init(fullText: String, text: String, gaps: [Gap]) {
        self.fullText = fullText; self.text = text; self.gaps = gaps
        markers = []; placeholders = []; paths = []
    }

    init(_ fullText: String, collapsed: Set<String>) {
        self.init(index: FoldIndex(fullText), collapsed: collapsed)
    }
    init(index: FoldIndex, collapsed: Set<String>) {
        let fullText = index.fullText, regions = index.regions
        self.fullText = fullText
        self.paths = index.paths
        if collapsed.isEmpty {
            self.text = fullText; self.gaps = []; self.placeholders = []
            var markers: [FoldMarker] = []
            for region in regions {
                let line = index.lines.line(at: region.range.location)
                if markers.last?.line != line { markers.append(FoldMarker(line: line, path: region.path, collapsed: false)) }
            }
            self.markers = markers
            return
        }
        let ns = fullText as NSString
        var visible = "", cursor = 0, gaps: [Gap] = [], markers: [FoldMarker] = []
        var placeholders: [FoldPlaceholder] = []
        var visibleLine = 0, visibleUnits = 0
        func append(_ fragment: String) {
            visible += fragment
            visibleLine += fragment.utf16.reduce(0) { $0 + ($1 == 10 ? 1 : 0) }
            visibleUnits += fragment.utf16.count
        }
        // A folded ancestor hides all descendants, including their gutter controls.
        for region in regions where region.range.location >= cursor {
            append(ns.substring(with: NSRange(location: cursor, length: region.range.location - cursor)))
            let isCollapsed = collapsed.contains(region.path)
            // Several inline containers on one line share a single outer gutter control.
            if markers.last?.line != visibleLine { markers.append(FoldMarker(line: visibleLine, path: region.path, collapsed: isCollapsed)) }
            cursor = region.range.location
            if isCollapsed {
                let placeholder = " … "
                gaps.append(Gap(visible: NSRange(location: visibleUnits, length: placeholder.utf16.count), full: region.range))
                placeholders.append(FoldPlaceholder(id: region.path, range: NSRange(location: visibleUnits + 1, length: 1)))
                append(placeholder)
                cursor = NSMaxRange(region.range)
            }
        }
        append(ns.substring(from: cursor))
        self.text = visible; self.markers = markers; self.gaps = gaps; self.placeholders = placeholders
    }
    func fullOffset(_ visibleOffset: Int, trailing: Bool = false) -> Int {
        var low = 0, high = gaps.count
        while low < high {
            let mid = (low + high) / 2
            if gaps[mid].visible.location < visibleOffset { low = mid + 1 } else { high = mid }
        }
        guard low > 0 else { return max(0, min(fullText.utf16.count, visibleOffset)) }
        let gap = gaps[low - 1]
        if visibleOffset < NSMaxRange(gap.visible) { return trailing ? NSMaxRange(gap.full) : gap.full.location }
        return max(0, min(fullText.utf16.count, visibleOffset + NSMaxRange(gap.full) - NSMaxRange(gap.visible)))
    }
    func fullRange(_ visibleRange: NSRange) -> NSRange {
        let start = fullOffset(visibleRange.location)
        let end = fullOffset(NSMaxRange(visibleRange), trailing: visibleRange.length > 0)
        return NSRange(location: start, length: max(0, end - start))
    }
    func visibleOffset(_ fullOffset: Int, trailing: Bool = false) -> Int {
        var low = 0, high = gaps.count
        while low < high {
            let mid = (low + high) / 2
            if gaps[mid].full.location < fullOffset { low = mid + 1 } else { high = mid }
        }
        guard low > 0 else { return max(0, min(text.utf16.count, fullOffset)) }
        let gap = gaps[low - 1]
        if fullOffset < NSMaxRange(gap.full) { return trailing ? NSMaxRange(gap.visible) : gap.visible.location }
        return max(0, min(text.utf16.count, fullOffset + NSMaxRange(gap.visible) - NSMaxRange(gap.full)))
    }
    func visibleRange(_ fullRange: NSRange) -> NSRange {
        let start = visibleOffset(fullRange.location)
        let end = visibleOffset(NSMaxRange(fullRange), trailing: fullRange.length > 0)
        return NSRange(location: start, length: max(0, end - start))
    }
}
struct FoldIndex {
    struct StringValue {
        let range: NSRange
        let hasLineBreak: Bool
    }
    let fullText: String
    let regions: [FoldProjection.Region]
    let paths: Set<String>
    let lines: TextLineIndex
    let strings: [StringValue]
    init(projecting index: FoldIndex, through reading: ReadingProjection) {
        fullText = reading.text; paths = index.paths; lines = reading.lineIndex
        regions = index.regions.map { FoldProjection.Region(path: $0.path, range: reading.displayRange($0.range)) }
        strings = index.strings.map { StringValue(range: reading.displayRange($0.range), hasLineBreak: $0.hasLineBreak) }
    }
    init(_ fullText: String) {
        self.fullText = fullText
        let chars = Array(fullText.utf16)
        struct Frame { let start: Int; let path: String; var child = 0 }
        var stack: [Frame] = [], regions: [FoldProjection.Region] = []
        var quoted = false, escaped = false, root = 0, inScalar = false
        var stringStart = 0, stringBreak = false, strings: [StringValue] = []
        for (i, c) in chars.enumerated() {
            if quoted {
                if escaped {
                    if c == 110 || c == 114 { stringBreak = true }
                    if c == 117, i + 4 < chars.count {
                        let hex = String(decoding: chars[(i + 1)...(i + 4)], as: UTF16.self).lowercased()
                        if ["000a", "000d", "2028", "2029"].contains(hex) { stringBreak = true }
                    }
                    escaped = false
                }
                else if c == 92 { escaped = true }
                else if c == 34 {
                    quoted = false
                    var after = i + 1
                    while after < chars.count && [9, 10, 13, 32].contains(chars[after]) { after += 1 }
                    if after == chars.count || chars[after] != 58 {
                        strings.append(StringValue(range: NSRange(location: stringStart, length: i + 1 - stringStart), hasLineBreak: stringBreak))
                    }
                } else if c == 0x2028 || c == 0x2029 { stringBreak = true }
                continue
            }
            if c == 34 {
                quoted = true; stringStart = i; stringBreak = false
                if stack.isEmpty { root += 1 }
            } else if c == 123 || c == 91 {
                let path = stack.last.map { $0.path + "/\($0.child)" } ?? "\(root)"
                if stack.isEmpty { root += 1 }
                stack.append(Frame(start: i, path: path))
            } else if c == 125 || c == 93 {
                if let frame = stack.popLast(), i > frame.start + 1,
                   chars[(frame.start + 1)..<i].contains(where: { ![9, 10, 13, 32].contains($0) }) {
                    regions.append(FoldProjection.Region(path: frame.path, range: NSRange(location: frame.start + 1, length: i - frame.start - 1)))
                }
            } else if c == 44, !stack.isEmpty { stack[stack.count - 1].child += 1 }
            else if stack.isEmpty && ![9, 10, 13, 32].contains(c) {
                if !inScalar { root += 1; inScalar = true }
            }
            if [9, 10, 13, 32].contains(c) { inScalar = false }
        }
        regions.sort { $0.range.location < $1.range.location }
        paths = Set(regions.map(\.path))
        self.regions = regions
        self.lines = TextLineIndex(fullText)
        self.strings = strings
    }
}
