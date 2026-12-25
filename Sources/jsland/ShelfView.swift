import AppKit
import QuickLookThumbnailing

@MainActor
final class ShelfView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var onDragStateChange: (() -> Void)?
    private(set) var isReceiving = false
    private var isDraggingOut = false
    var isDragging: Bool { isReceiving || isDraggingOut }

    private var files = ShelfFiles()
    private let table = ShelfTable()
    private let scroll = NSScrollView()
    private let dropZone = NSView()
    private let dropTitle = NSTextField(labelWithString: "Drop files here")
    private let status = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")
    private let cellID = NSUserInterfaceItemIdentifier("ShelfFile")

    init() {
        super.init(frame: .zero)
        let mark = NSImageView()
        mark.image = shelfSymbol("tray", size: 14)
        mark.imageScaling = .scaleNone
        mark.contentTintColor = .systemCyan
        mark.wantsLayer = true
        mark.layer?.cornerRadius = 8
        mark.layer?.backgroundColor = NSColor.systemCyan.withAlphaComponent(0.16).cgColor
        let title = NSTextField(labelWithString: "Shelf")
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        count.textColor = .secondaryLabelColor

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
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.setDraggingSourceOperationMask(.copy, forLocal: true)
        table.setAccessibilityLabel("Shelf files")
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false

        dropZone.wantsLayer = true
        dropZone.layer?.cornerRadius = 8
        dropZone.layer?.borderWidth = 1
        let dropIcon = NSImageView()
        dropIcon.image = shelfSymbol("arrow.down.to.line", size: 20)
        dropIcon.contentTintColor = .systemCyan
        dropTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        let dropPrompt = NSStackView(views: [dropIcon, dropTitle])
        dropPrompt.orientation = .vertical
        dropPrompt.alignment = .centerX
        dropPrompt.spacing = 6
        dropPrompt.translatesAutoresizingMaskIntoConstraints = false
        dropZone.addSubview(dropPrompt)

        for view in [mark, title, scroll, dropZone, status, count] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            mark.topAnchor.constraint(equalTo: topAnchor),
            mark.leadingAnchor.constraint(equalTo: leadingAnchor),
            mark.widthAnchor.constraint(equalToConstant: 26),
            mark.heightAnchor.constraint(equalTo: mark.widthAnchor),
            title.leadingAnchor.constraint(equalTo: mark.trailingAnchor, constant: 8),
            title.centerYAnchor.constraint(equalTo: mark.centerYAnchor),
            scroll.topAnchor.constraint(equalTo: mark.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -17),
            dropZone.topAnchor.constraint(equalTo: scroll.topAnchor),
            dropZone.leadingAnchor.constraint(equalTo: leadingAnchor),
            dropZone.trailingAnchor.constraint(equalTo: trailingAnchor),
            dropZone.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
            dropPrompt.centerXAnchor.constraint(equalTo: dropZone.centerXAnchor),
            dropPrompt.centerYAnchor.constraint(equalTo: dropZone.centerYAnchor),
            status.leadingAnchor.constraint(equalTo: leadingAnchor),
            status.bottomAnchor.constraint(equalTo: bottomAnchor),
            status.trailingAnchor.constraint(lessThanOrEqualTo: count.leadingAnchor, constant: -8),
            count.trailingAnchor.constraint(equalTo: trailingAnchor),
            count.centerYAnchor.constraint(equalTo: status.centerYAnchor),
        ])
        updatePresentation()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init()") }

    func canReceive(_ sender: any NSDraggingInfo) -> Bool {
        !isDraggingOut && sender.draggingSourceOperationMask.contains(.copy) && ShelfFiles.canRead(sender.draggingPasteboard)
    }

    func setReceiving(_ receiving: Bool) {
        guard isReceiving != receiving else { return }
        isReceiving = receiving
        updatePresentation()
        onDragStateChange?()
    }

    func receive(from pasteboard: NSPasteboard) -> Bool {
        let previousCount = files.urls.count
        let accepted = files.receive(from: pasteboard)
        if previousCount != files.urls.count { table.reloadData() }
        updatePresentation(feedback: accepted ? nil : "No available files in this drop")
        if files.urls.count > previousCount { table.scrollRowToVisible(files.urls.count - 1) }
        return accepted
    }

    func numberOfRows(in tableView: NSTableView) -> Int { files.urls.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: cellID, owner: self) as? ShelfCard
            ?? ShelfCard(identifier: cellID, target: self, removeAction: #selector(removeFile(_:)))
        cell.showFile(files.urls[row])
        return cell
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        let writer = files.writer(at: row)
        if writer == nil { updatePresentation(feedback: "File is no longer available") }
        return writer
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                   willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
        isDraggingOut = true
        onDragStateChange?()
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                   endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isDraggingOut = false
        table.deselectAll(nil)
        onDragStateChange?()
    }

    @objc private func removeFile(_ button: NSButton) {
        let row = table.row(for: button)
        guard row >= 0 else { return }
        files.remove(at: row)
        table.reloadData()
        updatePresentation()
    }

    private func updatePresentation(feedback: String? = nil) {
        let total = files.urls.count
        dropZone.isHidden = total > 0 && !isReceiving
        scroll.isHidden = !dropZone.isHidden
        dropTitle.stringValue = isReceiving ? "Release to add to Shelf" : "Drop files here"
        dropZone.layer?.backgroundColor = isReceiving ? NSColor.systemCyan.withAlphaComponent(0.13).cgColor
            : NSColor.white.withAlphaComponent(0.06).cgColor
        dropZone.layer?.borderColor = isReceiving ? NSColor.systemCyan.withAlphaComponent(0.62).cgColor
            : NSColor.white.withAlphaComponent(0.12).cgColor
        status.stringValue = feedback ?? (total == 0 ? "Drag files from Finder" : "Drag a file into another app")
        count.stringValue = total == 1 ? "1 file" : "\(total) files"
    }
}

private final class ShelfTable: NSTableView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class ShelfRemoveButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
private final class ShelfCard: NSTableCellView {
    private let thumbnail = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let remove = ShelfRemoveButton()
    private var url: URL?
    private var thumbnailTask: Task<Void, Never>?

    init(identifier: NSUserInterfaceItemIdentifier, target: AnyObject, removeAction: Selector) {
        super.init(frame: .zero)
        self.identifier = identifier
        textField = name
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.09).cgColor
        thumbnail.imageScaling = .scaleProportionallyDown
        name.font = .systemFont(ofSize: 13, weight: .medium)
        name.lineBreakMode = .byTruncatingMiddle
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        remove.title = ""
        remove.image = shelfSymbol("xmark", size: 10)
        remove.imagePosition = .imageOnly
        remove.isBordered = false
        remove.contentTintColor = .secondaryLabelColor
        remove.target = target
        remove.action = removeAction
        remove.toolTip = "Remove from Shelf"
        for view in [thumbnail, name, remove] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            thumbnail.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            thumbnail.centerYAnchor.constraint(equalTo: centerYAnchor),
            thumbnail.widthAnchor.constraint(equalToConstant: 22),
            thumbnail.heightAnchor.constraint(equalTo: thumbnail.widthAnchor),
            name.leadingAnchor.constraint(equalTo: thumbnail.trailingAnchor, constant: 8),
            name.trailingAnchor.constraint(equalTo: remove.leadingAnchor, constant: -4),
            name.centerYAnchor.constraint(equalTo: centerYAnchor),
            remove.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            remove.centerYAnchor.constraint(equalTo: centerYAnchor),
            remove.widthAnchor.constraint(equalToConstant: 22),
            remove.heightAnchor.constraint(equalToConstant: 24),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(identifier:target:removeAction:)") }

    isolated deinit { thumbnailTask?.cancel() }

    // Forward presses on the file name and thumbnail to the table's drag handling.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === remove ? hit : nil
    }

    func showFile(_ url: URL) {
        guard self.url != url else { return }
        self.url = url
        name.stringValue = url.lastPathComponent
        remove.setAccessibilityLabel("Remove \(name.stringValue) from Shelf")
        thumbnailTask?.cancel()
        thumbnail.image = NSWorkspace.shared.icon(forFile: url.path)
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 22, height: 22),
                                                  scale: window?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        thumbnailTask = Task { [weak self] in
            guard let preview = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request),
                  !Task.isCancelled, self?.url == url else { return }
            self?.thumbnail.image = preview.nsImage
        }
    }
}

private func shelfSymbol(_ name: String, size: CGFloat) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
}
