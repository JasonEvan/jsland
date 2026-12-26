import AppKit
import Foundation

@MainActor
final class LocalServerView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let client: any LocalServerMonitoring
    private let openURL: (URL) -> Bool
    private var snapshot = LocalServerSnapshot.loading
    private var active = false
    private var isLoading = false
    private var pendingRefresh = false
    private var refreshTimer: Timer?
    private var loadTask: Task<Void, Never>?
    private var feedback: String?

    private let heading = NSTextField(labelWithString: "Local Server")
    private let summary = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    private let table = LocalServerTable()
    private let emptyTitle = NSTextField(labelWithString: "")
    private let emptyMessage = NSTextField(wrappingLabelWithString: "")
    private let footer = NSTextField(labelWithString: "Auto-detect · refreshes every 2s")
    private let cellID = NSUserInterfaceItemIdentifier("LocalServerRow")

    override var isFlipped: Bool { true }

    init(client: any LocalServerMonitoring = LocalServerDetector(),
         openURL: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        self.client = client
        self.openURL = openURL
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)

        heading.font = .systemFont(ofSize: 17, weight: .semibold)
        summary.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        summary.textColor = .secondaryLabelColor
        summary.alignment = .right
        summary.setAccessibilityLabel("Local servers summary")
        emptyTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        emptyTitle.alignment = .center
        emptyMessage.font = .systemFont(ofSize: 11)
        emptyMessage.textColor = .secondaryLabelColor
        emptyMessage.alignment = .center
        emptyMessage.maximumNumberOfLines = 2
        footer.font = .systemFont(ofSize: 10)
        footer.textColor = .secondaryLabelColor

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
        table.action = #selector(openSelectedServer)
        table.setAccessibilityLabel("Local servers")
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        for view in [heading, summary, scroll, emptyTitle, emptyMessage, footer] as [NSView] {
            addSubview(view)
        }
        updatePresentation()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(client:openURL:)") }

    isolated deinit {
        refreshTimer?.invalidate()
        loadTask?.cancel()
    }

    func setActive(_ active: Bool) {
        guard self.active != active else { return }
        self.active = active
        if active {
            startTimer()
            if isLoading {
                pendingRefresh = true
            } else {
                startLoad()
            }
        } else {
            refreshTimer?.invalidate()
            refreshTimer = nil
            pendingRefresh = false
        }
    }

    func refreshNow() {
        if isLoading {
            pendingRefresh = active
        } else {
            startLoad()
        }
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let bodyTop: CGFloat = 30
        let bodyHeight = min(max(0, bounds.height - bodyTop - 18), 66)
        let body = CGRect(x: 0, y: bodyTop, width: width, height: bodyHeight)
        heading.frame = CGRect(x: 0, y: 3, width: min(112, width), height: 22)
        summary.frame = CGRect(x: max(0, width - 114), y: 6, width: min(114, width), height: 16)
        scroll.frame = body
        footer.frame = CGRect(x: 0, y: bounds.height - 15, width: width, height: 13)
        emptyTitle.frame = CGRect(x: 18, y: body.minY + max(4, bodyHeight * 0.18), width: max(0, width - 36), height: 18)
        emptyMessage.frame = CGRect(
            x: 18,
            y: emptyTitle.frame.maxY + 2,
            width: max(0, width - 36),
            height: min(30, max(0, body.maxY - emptyTitle.frame.maxY - 2))
        )
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        snapshot.status == .ready ? snapshot.servers.count : 0
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard snapshot.servers.indices.contains(row) else { return nil }
        let cell = tableView.makeView(withIdentifier: cellID, owner: self) as? LocalServerRowCell
            ?? LocalServerRowCell(identifier: cellID)
        cell.configure(snapshot.servers[row])
        return cell
    }

    @objc private func openSelectedServer() {
        let row = table.clickedRow
        guard snapshot.status == .ready, snapshot.servers.indices.contains(row) else { return }
        let server = snapshot.servers[row]
        if openURL(server.url) {
            feedback = "Opened \(server.displayAddress)"
        } else {
            feedback = "Couldn’t open \(server.displayAddress)"
        }
        updateFooter()
        table.deselectAll(nil)
    }

    private func startTimer() {
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.timerFired() }
        }
        timer.tolerance = 0.25
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func timerFired() {
        guard active, !isLoading else { return }
        startLoad()
    }

    private func startLoad() {
        guard !isLoading else {
            if active { pendingRefresh = true }
            return
        }
        isLoading = true
        pendingRefresh = false
        let client = self.client
        loadTask = Task { @MainActor [weak self] in
            let result = await client.load()
            guard let self else { return }
            self.isLoading = false
            self.loadTask = nil
            self.apply(result)
            if self.active && self.pendingRefresh {
                self.pendingRefresh = false
                self.startLoad()
            }
        }
    }

    private func apply(_ newSnapshot: LocalServerSnapshot) {
        let changed = newSnapshot != snapshot
        snapshot = newSnapshot
        feedback = nil
        if changed {
            table.reloadData()
            updatePresentation()
        } else {
            updateFooter()
        }
    }

    private func updatePresentation() {
        let servers = snapshot.status == .ready ? snapshot.servers : []
        let hasServers = !servers.isEmpty

        switch snapshot.status {
        case .loading:
            summary.stringValue = "Scanning…"
            emptyTitle.stringValue = "Scanning local servers…"
            emptyMessage.stringValue = "Looking for localhost web servers."
        case .ready:
            if hasServers {
                summary.stringValue = servers.count == 1 ? "1 running" : "\(servers.count) running"
            } else {
                summary.stringValue = "No servers"
                emptyTitle.stringValue = "No local servers running"
                emptyMessage.stringValue = "Start a dev server on localhost to see it here."
            }
        case .failed(let message):
            summary.stringValue = "Detection failed"
            emptyTitle.stringValue = "Couldn’t detect servers"
            emptyMessage.stringValue = message
        }

        scroll.isHidden = !hasServers
        emptyTitle.isHidden = hasServers
        emptyMessage.isHidden = hasServers
        summary.toolTip = summary.stringValue
        emptyMessage.toolTip = emptyMessage.stringValue
        updateFooter()
    }

    private func updateFooter() {
        footer.stringValue = feedback ?? "Auto-detect · refreshes every 2s"
    }
}

private final class LocalServerTable: NSTableView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
private final class LocalServerRowCell: NSTableCellView {
    private let nameLabel = NSTextField(labelWithString: "")
    private let addressLabel = NSTextField(labelWithString: "")
    private var server: LocalServer?

    override var isFlipped: Bool { true }

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        textField = nameLabel
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.09).cgColor
        nameLabel.font = .systemFont(ofSize: 13, weight: .medium)
        nameLabel.lineBreakMode = .byTruncatingTail
        addressLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        addressLabel.textColor = .systemCyan
        addressLabel.alignment = .right
        addressLabel.lineBreakMode = .byTruncatingTail
        for label in [nameLabel, addressLabel] {
            label.translatesAutoresizingMaskIntoConstraints = true
            addSubview(label)
        }
        setAccessibilityElement(true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(identifier:)") }

    // Let the table receive clicks anywhere on the row.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(_ server: LocalServer) {
        self.server = server
        nameLabel.stringValue = server.processName
        nameLabel.toolTip = server.processName
        addressLabel.stringValue = server.displayAddress
        addressLabel.toolTip = server.displayURL
        setAccessibilityLabel("Open \(server.processName) on \(server.displayAddress)")
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height
        let addressWidth: CGFloat = min(150, max(90, width * 0.38))
        let nameWidth = max(40, width - 20 - addressWidth - 8)
        nameLabel.frame = CGRect(x: 10, y: max(2, (height - 18) / 2), width: nameWidth, height: 18)
        addressLabel.frame = CGRect(
            x: nameLabel.frame.maxX + 8,
            y: max(3, (height - 16) / 2),
            width: max(0, width - (nameLabel.frame.maxX + 8) - 10),
            height: 16
        )
    }
}
