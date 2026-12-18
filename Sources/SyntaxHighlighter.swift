import AppKit

struct JSONSyntaxPalette {
    let dark: Bool
    func color(for kind: JSONTokenKind) -> NSColor {
        let hex: UInt32
        switch (dark, kind) {
        case (false, .key): hex = 0x8F149F
        case (false, .string): hex = 0x147D28
        case (false, .number): hex = 0x175CD3
        case (false, .boolean): hex = 0x006D77
        case (false, .null): hex = 0x6B647C
        case (false, .escape): hex = 0xB04B00
        case (false, .punctuation): hex = 0x404550
        case (true, .key): hex = 0xD6A0F0
        case (true, .string): hex = 0x98D88E
        case (true, .number): hex = 0x82B5FF
        case (true, .boolean): hex = 0x66D9CF
        case (true, .null): hex = 0xB0A6C4
        case (true, .escape): hex = 0xF0B06D
        case (true, .punctuation): hex = 0xC7CBD1
        }
        return NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                       green: CGFloat((hex >> 8) & 255) / 255,
                       blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

private final class SyntaxRequest {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
}

// Keep syntax colors out of the document and its undo history. Only the visible
// characters receive temporary drawing attributes, regardless of document size.
final class SyntaxHighlighter {
    weak var textView: NSTextView?
    private let queue = DispatchQueue(label: "local.jsonstudio.syntax", qos: .userInitiated)
    private var request: SyntaxRequest?
    private(set) var contentRevision = 0
    private var snapshotRevision: Int?
    private var observation: NSObjectProtocol?
    private(set) var tokens: [JSONSyntaxToken] = []
    private(set) var isReady = false
    private(set) var paintedRange = NSRange(location: 0, length: 0)
    private var paintedDark: Bool?

    init(textView: NSTextView) {
        self.textView = textView
        observation = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: textView.textStorage, queue: nil) { [weak self] notification in
            guard let self, let storage = notification.object as? NSTextStorage, storage.editedMask.contains(.editedCharacters) else { return }
            self.contentRevision &+= 1
            self.request?.cancel(); self.isReady = false
        }
    }
    deinit {
        request?.cancel()
        if let observation { NotificationCenter.default.removeObserver(observation) }
    }

    func refresh() { clearPaint(all: true); update() }
    func install(_ tokens: [JSONSyntaxToken], for text: String) {
        request?.cancel(); request = nil; clearPaint(all: true)
        snapshotRevision = contentRevision; self.tokens = tokens; isReady = true
        paintVisibleTokens()
    }

    func update() {
        guard let textView, !textView.hasMarkedText() else { return }
        if snapshotRevision == contentRevision { paintVisibleTokens(); return }
        let text = textView.string
        request?.cancel()
        let current = SyntaxRequest()
        request = current
        clearPaint(all: true)
        snapshotRevision = contentRevision; tokens = []; isReady = false
        if text.utf16.count <= 65_536 {
            tokens = JSONSyntax.tokens(in: text); isReady = true
            paintVisibleTokens()
        } else {
            queue.async { [weak self] in
                guard !current.isCancelled else { return }
                let tokens = JSONSyntax.tokens(in: text, cancelled: { current.isCancelled })
                DispatchQueue.main.async { [weak self] in
                    guard let self, !current.isCancelled, self.request === current else { return }
                    self.tokens = tokens; self.isReady = true
                    self.paintVisibleTokens()
                    self.textView?.needsDisplay = true
                }
            }
        }
    }

    private func clearPaint(all: Bool = false) {
        if paintedRange.length > 0, let textView, let layout = textView.layoutManager {
            let full = NSRange(location: 0, length: textView.textStorage?.length ?? 0)
            let range = all ? full : NSIntersectionRange(paintedRange, full)
            if range.length > 0 { layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range) }
        }
        paintedRange = NSRange(location: 0, length: 0); paintedDark = nil
    }

    func paintVisibleTokens() {
        guard isReady, let textView, !textView.hasMarkedText(),
              let storage = textView.textStorage, storage.length > 0,
              let layout = textView.layoutManager, let container = textView.textContainer else { return }
        let rect = textView.visibleRect.offsetBy(dx: -textView.textContainerOrigin.x, dy: -textView.textContainerOrigin.y)
        let glyphs = layout.glyphRange(forBoundingRect: rect, in: container)
        let visible = NSIntersectionRange(layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil), NSRange(location: 0, length: storage.length))
        let dark = textView.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        guard paintedRange != visible || paintedDark != dark else { return }
        clearPaint()
        paintedRange = visible; paintedDark = dark
        let palette = JSONSyntaxPalette(dark: dark)
        var index = JSONSyntax.firstToken(in: tokens, intersecting: visible)
        while index < tokens.count && tokens[index].range.location < NSMaxRange(visible) {
            let token = tokens[index]
            let range = NSIntersectionRange(token.range, visible)
            if range.length > 0 { layout.addTemporaryAttribute(.foregroundColor, value: palette.color(for: token.kind), forCharacterRange: range) }
            index += 1
        }
    }
}
