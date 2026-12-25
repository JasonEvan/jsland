import AppKit

@MainActor
final class ClipboardHistoryView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    nonisolated static let preferredHeight: CGFloat = 149

    var onSummaryChange: ((Bool, Int) -> Void)? {
        didSet { onSummaryChange?(history.isEnabled, history.items.count) }
    }

    private let history: ClipboardHistory
    private let table = ClipboardTable()
    private let scroll = NSScrollView()
    private let enableButton = ClipboardButton(title: "Enable History", target: nil, action: nil)
    private let clearButton = ClipboardButton(title: "Clear History", target: nil, action: nil)
    private let emptyState = NSView()
    private let emptyTitle = NSTextField(labelWithString: "")
    private let message = NSTextField(wrappingLabelWithString: "")
    private let copiedIcon = NSImageView()
    private let status = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")
    private let cellID = NSUserInterfaceItemIdentifier("ClipboardItem")
    private var pollTimer: Timer?

    init(pasteboard: NSPasteboard = .general) {
        history = ClipboardHistory(pasteboard: pasteboard)
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)

        let title = NSTextField(labelWithString: "Clipboard")
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        let mark = NSImageView()
        mark.image = clipboardSymbol("doc.on.clipboard", size: 14)
        mark.contentTintColor = .systemCyan
        mark.imageScaling = .scaleNone
        mark.wantsLayer = true
        mark.layer?.cornerRadius = 8
        mark.layer?.backgroundColor = NSColor.systemCyan.withAlphaComponent(0.16).cgColor

        emptyTitle.font = .systemFont(ofSize: 14, weight: .semibold)
        message.alignment = .center
        message.font = .systemFont(ofSize: 12)
        message.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 11)
        count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        count.textColor = .secondaryLabelColor
        copiedIcon.image = clipboardSymbol("checkmark.circle.fill", size: 11)
        copiedIcon.contentTintColor = .systemGreen
        let feedback = NSStackView(views: [copiedIcon, status])
        feedback.spacing = 5

        enableButton.target = self
        enableButton.action = #selector(enableHistory)
        enableButton.image = clipboardSymbol("plus.circle", size: 12)
        enableButton.imagePosition = .imageLeading
        clearButton.target = self
        clearButton.action = #selector(clearHistory)
        clearButton.image = clipboardSymbol("trash", size: 10)
        clearButton.imagePosition = .imageLeading
        clearButton.controlSize = .small

        let column = NSTableColumn(identifier: cellID)
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.autoresizingMask = .width
        table.headerView = nil
        table.style = .plain
        table.rowHeight = 29
        table.intercellSpacing = CGSize(width: 0, height: 4)
        table.selectionHighlightStyle = .none
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(copySelectedRow)
        table.setAccessibilityLabel("Clipboard history")
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false

        for view in [mark, title, clearButton, scroll, feedback, count, emptyState] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        for view in [emptyTitle, message, enableButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            emptyState.addSubview(view)
        }
        NSLayoutConstraint.activate([
            mark.leadingAnchor.constraint(equalTo: leadingAnchor),
            mark.topAnchor.constraint(equalTo: topAnchor),
            mark.widthAnchor.constraint(equalToConstant: 26),
            mark.heightAnchor.constraint(equalTo: mark.widthAnchor),
            title.leadingAnchor.constraint(equalTo: mark.trailingAnchor, constant: 8),
            title.centerYAnchor.constraint(equalTo: mark.centerYAnchor),
            clearButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            clearButton.centerYAnchor.constraint(equalTo: mark.centerYAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: mark.bottomAnchor, constant: 8),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -17),
            feedback.leadingAnchor.constraint(equalTo: leadingAnchor),
            feedback.bottomAnchor.constraint(equalTo: bottomAnchor),
            count.trailingAnchor.constraint(equalTo: trailingAnchor),
            count.bottomAnchor.constraint(equalTo: bottomAnchor),
            emptyState.topAnchor.constraint(equalTo: scroll.topAnchor),
            emptyState.bottomAnchor.constraint(equalTo: bottomAnchor),
            emptyState.leadingAnchor.constraint(equalTo: leadingAnchor),
            emptyState.trailingAnchor.constraint(equalTo: trailingAnchor),
            emptyTitle.centerXAnchor.constraint(equalTo: emptyState.centerXAnchor),
            emptyTitle.topAnchor.constraint(equalTo: emptyState.topAnchor, constant: 14),
            message.leadingAnchor.constraint(equalTo: emptyState.leadingAnchor, constant: 5),
            message.trailingAnchor.constraint(equalTo: emptyState.trailingAnchor, constant: -5),
            message.topAnchor.constraint(equalTo: emptyTitle.bottomAnchor, constant: 5),
            enableButton.centerXAnchor.constraint(equalTo: emptyState.centerXAnchor),
            enableButton.topAnchor.constraint(equalTo: message.bottomAnchor, constant: 10),
        ])
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(pasteboard:)") }

    isolated deinit { pollTimer?.invalidate() }

    func numberOfRows(in tableView: NSTableView) -> Int { history.items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: cellID, owner: self) as? ClipboardCard
            ?? ClipboardCard(identifier: cellID)
        let preview = String(history.items[row].prefix(120)).components(separatedBy: .newlines).joined(separator: " ")
        cell.setPreview(preview.trimmingCharacters(in: .whitespaces).isEmpty ? "Whitespace" : preview)
        return cell
    }

    @objc private func enableHistory() {
        history.enable()
        refresh()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.history.captureChange() else { return }
                self.refresh()
            }
        }
        pollTimer?.tolerance = 0.02
    }

    @objc private func clearHistory() {
        history.clear()
        refresh()
    }

    @objc private func copySelectedRow() {
        guard table.clickedRow >= 0 else { return }
        let copied = history.restore(at: table.clickedRow)
        refresh(copied: copied)
        if copied { table.scrollRowToVisible(0) }
    }

    private func refresh(copied: Bool? = nil) {
        let enabled = history.isEnabled
        let hasItems = !history.items.isEmpty
        enableButton.isHidden = enabled
        clearButton.isHidden = !enabled
        clearButton.isEnabled = hasItems
        scroll.isHidden = !hasItems
        emptyState.isHidden = hasItems
        emptyTitle.stringValue = enabled ? "Nothing copied yet" : "History is off"
        message.stringValue = enabled ? "Copy text in any app to see it here." : "Save copied text until jsland quits."
        count.stringValue = enabled ? "\(history.items.count) saved" : ""
        copiedIcon.isHidden = copied != true
        status.textColor = copied == true ? .systemGreen : .secondaryLabelColor
        switch copied {
        case true?: status.stringValue = "Copied"
        case false?: status.stringValue = "Couldn’t copy"
        case nil: status.stringValue = hasItems ? "Click a card to copy" : ""
        }
        table.reloadData()
        table.deselectAll(nil)
        onSummaryChange?(enabled, history.items.count)
    }
}

@MainActor
private final class ClipboardCard: NSTableCellView {
    private let preview = NSTextField(labelWithString: "")
    private let copyIcon = NSImageView()
    private var hovered = false

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        textField = preview
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        updateSurface()

        preview.font = .systemFont(ofSize: 13, weight: .medium)
        preview.lineBreakMode = .byTruncatingTail
        preview.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        copyIcon.image = clipboardSymbol("doc.on.doc", size: 13)
        copyIcon.contentTintColor = .systemCyan
        for view in [preview, copyIcon] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            preview.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            preview.centerYAnchor.constraint(equalTo: centerYAnchor),
            preview.trailingAnchor.constraint(equalTo: copyIcon.leadingAnchor, constant: -8),
            copyIcon.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            copyIcon.centerYAnchor.constraint(equalTo: centerYAnchor),
            copyIcon.widthAnchor.constraint(equalToConstant: 16),
            copyIcon.heightAnchor.constraint(equalTo: copyIcon.widthAnchor),
        ])
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited], owner: self, userInfo: nil
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(identifier:)") }

    func setPreview(_ text: String) {
        preview.stringValue = text
    }

    // The icon and text share the table row's click target.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        updateSurface()
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        updateSurface()
    }

    private func updateSurface() {
        layer?.backgroundColor = NSColor.white.withAlphaComponent(hovered ? 0.17 : 0.09).cgColor
    }
}

private func clipboardSymbol(_ name: String, size: CGFloat) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
}

private final class ClipboardButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class ClipboardTable: NSTableView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
