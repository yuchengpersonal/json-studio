import AppKit

final class HistoryPanel: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    let search = NSSearchField()
    let table = HistoryTableView()
    private let empty = NSTextField(labelWithString: "")
    private let removeButton = NSButton(title: "移除", target: nil, action: nil)
    private let clearButton = NSButton(title: "清空历史…", target: nil, action: nil)
    private let openButton = NSButton(title: "在新标签打开", target: nil, action: nil)
    private let dateFormat = DateFormatter()
    private var entries: [ImportHistoryEntry] = []
    private(set) var visibleEntries: [ImportHistoryEntry] = []
    var onOpen: ((ImportHistoryEntry) -> Void)?
    var onRemove: ((ImportHistoryEntry) -> Void)?
    var onClear: (() -> Void)?

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 448, height: 422))
        preferredContentSize = view.frame.size
        dateFormat.dateStyle = .medium
        dateFormat.timeStyle = .short
        dateFormat.doesRelativeDateFormatting = true
        let title = NSTextField(labelWithString: "导入历史")
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        search.placeholderString = "搜索文件名、路径或内容预览"
        search.setAccessibilityLabel("搜索导入历史")
        search.delegate = self
        search.sendsSearchStringImmediately = true

        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("history")))
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 49
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.backgroundColor = .clear
        table.setAccessibilityLabel("导入历史列表")
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(openSelected)
        table.onReturn = { [weak self] in self?.openSelected() }
        table.onDelete = { [weak self] in self?.removeSelected() }
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        empty.textColor = .secondaryLabelColor
        empty.font = .systemFont(ofSize: 12)
        empty.alignment = .center

        for button in [removeButton, clearButton, openButton] {
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.target = self
        }
        removeButton.action = #selector(removeSelected)
        clearButton.action = #selector(clearHistory)
        openButton.action = #selector(openSelected)
        openButton.bezelColor = .controlAccentColor
        let actions = NSStackView(views: [removeButton, openButton])
        actions.spacing = 8
        let separator = NSBox()
        separator.boxType = .separator
        for child in [title, search, scroll, empty, separator, clearButton, actions] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: view.topAnchor, constant: 15), title.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            search.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 9),
            search.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 15), search.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -15),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
            scroll.bottomAnchor.constraint(equalTo: separator.topAnchor, constant: -5),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor), empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            separator.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 15), separator.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -15),
            separator.bottomAnchor.constraint(equalTo: actions.topAnchor, constant: -10),
            clearButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 15), clearButton.centerYAnchor.constraint(equalTo: actions.centerYAnchor),
            actions.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -15), actions.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -11)
        ])
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(search)
    }

    func update(_ entries: [ImportHistoryEntry]) {
        _ = view
        self.entries = entries
        applySearch()
    }

    func controlTextDidChange(_ notification: Notification) { applySearch() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.moveDown(_:)), !visibleEntries.isEmpty {
            view.window?.makeFirstResponder(table)
            if table.selectedRow < 0 { table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)), !visibleEntries.isEmpty {
            openSelected()
            return true
        }
        return false
    }

    private func applySearch() {
        let previous = selectedEntry?.id
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        visibleEntries = query.isEmpty ? entries : entries.filter { $0.matches(query) }
        table.reloadData()
        if !visibleEntries.isEmpty {
            let row = visibleEntries.firstIndex { $0.id == previous } ?? 0
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        empty.stringValue = entries.isEmpty ? "打开文件或粘贴文本后，记录会出现在这里。" : "没有匹配的记录"
        empty.isHidden = !visibleEntries.isEmpty
        clearButton.isEnabled = !entries.isEmpty
        updateActions()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { visibleEntries.count }
    func tableViewSelectionDidChange(_ notification: Notification) { updateActions() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = visibleEntries[row]
        let kind = entry.origin == .file ? "文件" : "粘贴"
        let detail = "\(kind) · \(dateFormat.string(from: entry.date)) · \(ByteCountFormatter.string(fromByteCount: Int64(entry.byteCount), countStyle: .file))"
        let item = HistoryRow(title: entry.title, detail: detail, isFile: entry.origin == .file)
        item.toolTip = entry.path.map { $0 + "\n" + entry.preview } ?? entry.preview
        return item
    }

    private var selectedEntry: ImportHistoryEntry? {
        visibleEntries.indices.contains(table.selectedRow) ? visibleEntries[table.selectedRow] : nil
    }

    private func updateActions() {
        openButton.isEnabled = selectedEntry != nil
        removeButton.isEnabled = selectedEntry != nil
    }

    @objc private func openSelected() { if let selectedEntry { onOpen?(selectedEntry) } }
    @objc private func removeSelected() { if let selectedEntry { onRemove?(selectedEntry) } }
    @objc private func clearHistory() { onClear?() }
}

final class HistoryTableView: NSTableView {
    var onReturn: (() -> Void)?
    var onDelete: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: onReturn?()
        case 51, 117: onDelete?()
        default: super.keyDown(with: event)
        }
    }
}

private final class HistoryRow: NSTableCellView {
    init(title: String, detail: String, isFile: Bool) {
        super.init(frame: .zero)
        let icon = NSImageView(image: NSImage(systemSymbolName: isFile ? "doc.text" : "clipboard", accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .secondaryLabelColor
        let primary = NSTextField(labelWithString: title)
        primary.font = isFile ? .systemFont(ofSize: 13, weight: .medium) : .monospacedSystemFont(ofSize: 12, weight: .medium)
        primary.lineBreakMode = isFile ? .byTruncatingMiddle : .byTruncatingTail
        primary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let secondary = NSTextField(labelWithString: detail)
        secondary.font = .systemFont(ofSize: 11)
        secondary.textColor = .secondaryLabelColor
        textField = primary
        for item in [icon, primary, secondary] {
            item.translatesAutoresizingMaskIntoConstraints = false
            addSubview(item)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9), icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 17), icon.heightAnchor.constraint(equalToConstant: 18),
            primary.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 9), primary.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -9),
            primary.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            secondary.leadingAnchor.constraint(equalTo: primary.leadingAnchor), secondary.topAnchor.constraint(equalTo: primary.bottomAnchor, constant: 3),
            secondary.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -9)
        ])
        setAccessibilityLabel(title + "，" + detail)
    }

    required init?(coder: NSCoder) { nil }
}
