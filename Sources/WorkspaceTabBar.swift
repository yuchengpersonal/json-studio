import AppKit

final class WorkspaceTabBar: NSView {
    struct Item: Equatable {
        let id: UUID
        let title: String
        let path: String?
        let edited: Bool
        let selected: Bool
    }

    private let row = NSStackView()
    private let track = NSView()
    private let scroll = NSScrollView()
    private let scrollbar = TabScrollbar()
    private var boundsObserver: NSObjectProtocol?
    private var items: [Item] = []
    private var tabs: [UUID: TabControl] = [:]
    let historyButton = NSButton(title: "历史", target: nil, action: nil)
    private let listButton = NSButton()
    private let addButton = NSButton()
    var onSelect: ((UUID) -> Void)?
    var onClose: ((UUID) -> Void)?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let background = NSVisualEffectView()
        background.material = .headerView
        background.blendingMode = .withinWindow
        background.state = .followsWindowActiveState
        let separator = NSBox()
        separator.boxType = .separator
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.borderType = .noBorder
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.documentView = track
        scrollbar.scrollView = scroll
        row.orientation = .horizontal
        row.spacing = 3
        row.detachesHiddenViews = false
        row.translatesAutoresizingMaskIntoConstraints = false
        track.addSubview(row)
        for button in [addButton, listButton, historyButton] {
            button.bezelStyle = .inline
            button.controlSize = .small
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.contentTintColor = .labelColor
            button.showsBorderOnlyWhileMouseInside = true
        }
        addButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "新建标签")
        addButton.toolTip = "新建标签（⌘T）"
        listButton.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "所有标签")
        listButton.toolTip = "显示所有标签"
        listButton.target = self
        listButton.action = #selector(showTabList)
        historyButton.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)
        historyButton.imagePosition = .imageLeading
        historyButton.showsBorderOnlyWhileMouseInside = false
        historyButton.toolTip = "查找已打开或粘贴的原文（⇧⌘H）"
        historyButton.setAccessibilityLabel("历史")

        for view in [background, scroll, scrollbar, addButton, listButton, historyButton, separator] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 40),
            background.topAnchor.constraint(equalTo: topAnchor), background.bottomAnchor.constraint(equalTo: bottomAnchor),
            background.leadingAnchor.constraint(equalTo: leadingAnchor), background.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10), scroll.trailingAnchor.constraint(equalTo: addButton.leadingAnchor, constant: -4),
            scroll.topAnchor.constraint(equalTo: topAnchor), scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            scrollbar.leadingAnchor.constraint(equalTo: scroll.leadingAnchor), scrollbar.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            scrollbar.bottomAnchor.constraint(equalTo: scroll.bottomAnchor), scrollbar.heightAnchor.constraint(equalToConstant: 5),
            row.leadingAnchor.constraint(equalTo: track.leadingAnchor), row.topAnchor.constraint(equalTo: track.topAnchor, constant: 5),
            row.heightAnchor.constraint(equalToConstant: 29),
            addButton.centerYAnchor.constraint(equalTo: centerYAnchor), addButton.widthAnchor.constraint(equalToConstant: 26),
            listButton.leadingAnchor.constraint(equalTo: addButton.trailingAnchor, constant: 2),
            listButton.centerYAnchor.constraint(equalTo: centerYAnchor), listButton.widthAnchor.constraint(equalToConstant: 26),
            historyButton.leadingAnchor.constraint(equalTo: listButton.trailingAnchor, constant: 7),
            historyButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -13), historyButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            historyButton.widthAnchor.constraint(equalToConstant: 65),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor), separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        boundsObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in
            self?.scrollbar.sync()
        }
    }

    required init?(coder: NSCoder) { nil }
    deinit { if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) } }

    func connect(_ target: AppDelegate) {
        addButton.target = target
        addButton.action = #selector(AppDelegate.newDocument)
        historyButton.target = target
        historyButton.action = #selector(AppDelegate.showHistory)
        onSelect = { [weak target] in target?.selectTab($0) }
        onClose = { [weak target] in target?.closeTab($0) }
    }

    func update(_ next: [Item], revealActive: Bool) {
        if items.map(\.id) != next.map(\.id) {
            for child in row.arrangedSubviews { row.removeArrangedSubview(child); child.removeFromSuperview() }
            tabs = Dictionary(uniqueKeysWithValues: next.map { item in
                let tab = tabs[item.id] ?? TabControl(select: { [weak self] in self?.onSelect?(item.id) },
                                                     close: { [weak self] in self?.onClose?(item.id) })
                row.addArrangedSubview(tab)
                return (item.id, tab)
            })
        }
        if items != next {
            for item in next { tabs[item.id]?.update(item) }
            items = next
            listButton.isEnabled = items.count > 1
            needsLayout = true
        }
        layoutSubtreeIfNeeded()
        scrollbar.sync()
        if revealActive {
            if let item = items.first(where: \.selected), let tab = tabs[item.id] {
                track.scrollToVisible(row.convert(tab.frame, to: track))
                scrollbar.sync()
            }
        }
    }

    override func layout() {
        super.layout()
        let width = max(scroll.contentSize.width, row.fittingSize.width)
        let size = NSSize(width: width.rounded(.up), height: scroll.contentSize.height)
        if track.frame.size != size { track.setFrameSize(size) }
        scrollbar.sync()
    }

    @objc private func showTabList() {
        let menu = NSMenu()
        for item in items {
            let option = NSMenuItem(title: item.title, action: #selector(selectFromList), keyEquivalent: "")
            option.target = self
            option.representedObject = item.id
            option.state = item.selected ? .on : .off
            option.toolTip = item.path
            menu.addItem(option)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: listButton)
    }

    @objc private func selectFromList(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { onSelect?(id) }
    }
}

final class TabScrollbar: NSView {
    weak var scrollView: NSScrollView?
    private(set) var knobRect = NSRect.zero
    private var dragOffset: CGFloat = 0
    private var dragging = false
    private var hovered = false
    private var tracking: NSTrackingArea?

    private static let knobHeight: CGFloat = 3
    private static let minimumKnobWidth: CGFloat = 24

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(true)
        setAccessibilityRole(.scrollBar)
        setAccessibilityLabel("标签栏滚动条")
        setAccessibilityHelp("横向滚动标签栏")
        setAccessibilityMinValue(0)
        setAccessibilityMaxValue(100)
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    func sync() {
        guard let scrollView, let document = scrollView.documentView else {
            hideKnob()
            return
        }
        let viewport = scrollView.contentView.bounds.width
        let contentWidth = document.frame.width
        guard contentWidth > 0, bounds.width > 0 else {
            hideKnob()
            return
        }
        let maxOffset = contentWidth - viewport
        guard maxOffset > 0.5 else {
            hideKnob()
            return
        }
        isHidden = false
        let proportion = min(1, max(0, viewport / contentWidth))
        let knobWidth = min(bounds.width, max(Self.minimumKnobWidth, floor(bounds.width * proportion)))
        let travel = max(0, bounds.width - knobWidth)
        let offset = min(max(0, scrollView.contentView.bounds.origin.x), maxOffset)
        let progress = offset / maxOffset
        let x = (progress * travel).rounded(.down)
        knobRect = NSRect(x: x, y: (bounds.height - Self.knobHeight) / 2, width: knobWidth, height: Self.knobHeight)
        setAccessibilityValue(Int((progress * 100).rounded()))
        needsDisplay = true
    }

    private func hideKnob() {
        guard !isHidden || knobRect != .zero else { return }
        isHidden = true
        dragging = false
        knobRect = .zero
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        guard !isHidden, knobRect.width > 0 else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let alpha: CGFloat = dragging ? 0.7 : hovered ? 0.56 : 0.38
            NSColor.secondaryLabelColor.withAlphaComponent(alpha).setFill()
            NSBezierPath(roundedRect: knobRect, xRadius: knobRect.height / 2, yRadius: knobRect.height / 2).fill()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard !isHidden, knobRect.width > 0 else { return }
        let point = convert(event.locationInWindow, from: nil)
        if point.x >= knobRect.minX - 2, point.x <= knobRect.maxX + 2 {
            dragOffset = point.x - knobRect.minX
            dragging = true
        } else {
            scrollPage(point.x < knobRect.midX ? -1 : 1)
            dragOffset = min(max(0, point.x - knobRect.minX), knobRect.width)
            dragging = true
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging, !isHidden else { return }
        let point = convert(event.locationInWindow, from: nil)
        let travel = max(1, bounds.width - knobRect.width)
        let x = min(max(0, point.x - dragOffset), travel)
        scroll(toKnobX: x)
    }

    override func mouseUp(with event: NSEvent) {
        dragging = false
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        if let scrollView { scrollView.scrollWheel(with: event) }
        else { super.scrollWheel(with: event) }
    }

    override func accessibilityPerformIncrement() -> Bool {
        guard !isHidden else { return false }
        scrollPage(1)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        guard !isHidden else { return false }
        scrollPage(-1)
        return true
    }

    private func scrollPage(_ direction: CGFloat) {
        guard let scrollView, let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let step = max(80, clip.bounds.width * 0.8)
        let maxOffset = max(0, document.frame.width - clip.bounds.width)
        let origin = NSPoint(x: min(max(0, clip.bounds.origin.x + direction * step), maxOffset), y: clip.bounds.origin.y)
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
        sync()
    }

    private func scroll(toKnobX x: CGFloat) {
        guard let scrollView, let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let travel = max(1, bounds.width - knobRect.width)
        let maxOffset = max(0, document.frame.width - clip.bounds.width)
        let origin = NSPoint(x: min(max(0, x / travel), 1) * maxOffset, y: clip.bounds.origin.y)
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
        sync()
    }
}

private final class TabControl: NSView {
    private let selectButton = NSButton()
    private let closeButton = NSButton()
    private let dirty = NSImageView()
    private let selectAction: () -> Void
    private let closeAction: () -> Void
    private var selected = false
    private var tracking: NSTrackingArea?
    private var hovered = false
    private var width: NSLayoutConstraint!

    init(select: @escaping () -> Void, close: @escaping () -> Void) {
        selectAction = select
        closeAction = close
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        selectButton.isBordered = false
        selectButton.alignment = .left
        selectButton.lineBreakMode = .byTruncatingMiddle
        selectButton.target = self
        selectButton.action = #selector(choose)
        closeButton.bezelStyle = .inline
        closeButton.controlSize = .mini
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 8, weight: .semibold))
        closeButton.showsBorderOnlyWhileMouseInside = true
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(closeTab)
        dirty.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)
        dirty.contentTintColor = .controlAccentColor
        dirty.setAccessibilityElement(false)
        for view in [selectButton, dirty, closeButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        width = widthAnchor.constraint(equalToConstant: 145)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 29), width,
            selectButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            selectButton.trailingAnchor.constraint(equalTo: dirty.leadingAnchor, constant: -4),
            selectButton.topAnchor.constraint(equalTo: topAnchor), selectButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            dirty.widthAnchor.constraint(equalToConstant: 6), dirty.heightAnchor.constraint(equalToConstant: 6),
            dirty.centerYAnchor.constraint(equalTo: centerYAnchor), dirty.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -4),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor), closeButton.widthAnchor.constraint(equalToConstant: 19)
        ])
    }

    required init?(coder: NSCoder) { nil }
    @objc private func choose() { selectAction() }
    @objc private func closeTab() { closeAction() }

    func update(_ item: WorkspaceTabBar.Item) {
        selected = item.selected
        let font = NSFont.systemFont(ofSize: 12, weight: item.selected ? .semibold : .regular)
        selectButton.font = font
        selectButton.title = item.title
        selectButton.contentTintColor = item.selected ? .labelColor : .secondaryLabelColor
        selectButton.setAccessibilityLabel(item.title)
        let state = [item.selected ? "当前标签" : "", item.edited ? "有未保存的更改" : ""].filter { !$0.isEmpty }
        selectButton.setAccessibilityHelp(state.isEmpty ? nil : state.joined(separator: "，"))
        selectButton.toolTip = item.path ?? item.title
        closeButton.setAccessibilityLabel("关闭标签 \(item.title)")
        closeButton.toolTip = "关闭标签"
        dirty.isHidden = !item.edited
        let titleWidth = (item.title as NSString).size(withAttributes: [.font: font]).width
        width.constant = min(200, max(104, titleWidth + 48))
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateColors() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; updateColors() }
    override func mouseExited(with event: NSEvent) { hovered = false; updateColors() }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = (selected ? NSColor.controlBackgroundColor : hovered ? NSColor.labelColor.withAlphaComponent(0.07) : NSColor.clear).cgColor
            layer?.borderColor = (selected ? NSColor.separatorColor : NSColor.clear).cgColor
        }
    }
}
