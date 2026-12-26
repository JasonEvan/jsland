import AppKit

@MainActor
final class DockerMonitorView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let client: any DockerMonitoring
    private var snapshot = DockerSnapshot.loading
    private var selectedID: String?
    private var active = false
    private var isLoading = false
    private var pendingRefresh = false
    private var refreshTimer: Timer?
    private var loadTask: Task<Void, Never>?

    private let heading = NSTextField(labelWithString: "Docker")
    private let summary = NSTextField(labelWithString: "")
    private let backButton = DockerButton(title: "Back", target: nil, action: nil)
    private let scroll = NSScrollView()
    private let table = DockerTable()
    private let emptyTitle = NSTextField(labelWithString: "")
    private let emptyMessage = NSTextField(wrappingLabelWithString: "")
    private let detailView = DockerDetailPanel()
    private let footer = NSTextField(labelWithString: "Read-only · auto-refresh")
    private let cellID = NSUserInterfaceItemIdentifier("DockerContainerRow")

    override var isFlipped: Bool { true }

    init(client: any DockerMonitoring = DockerCLI()) {
        self.client = client
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)

        heading.font = .systemFont(ofSize: 17, weight: .semibold)
        summary.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        summary.textColor = .secondaryLabelColor
        summary.alignment = .right
        summary.setAccessibilityLabel("Docker summary")
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        backButton.controlSize = .small
        backButton.bezelStyle = .rounded
        backButton.target = self
        backButton.action = #selector(showList)
        backButton.setAccessibilityLabel("Back to containers")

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
        table.action = #selector(openSelectedContainer)
        table.setAccessibilityLabel("Docker containers")
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        for view in [heading, summary, backButton, scroll, emptyTitle, emptyMessage, detailView, footer] as [NSView] {
            addSubview(view)
        }
        updatePresentation()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(client:)") }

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
        backButton.frame = CGRect(x: max(0, width - 96), y: 2, width: min(96, width), height: 24)
        scroll.frame = body
        detailView.frame = body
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
        snapshot.status == .ready ? snapshot.containers.count : 0
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard snapshot.containers.indices.contains(row) else { return nil }
        let cell = tableView.makeView(withIdentifier: cellID, owner: self) as? DockerRowCell
            ?? DockerRowCell(identifier: cellID)
        cell.configure(snapshot.containers[row])
        return cell
    }

    @objc private func openSelectedContainer() {
        let row = table.clickedRow
        guard snapshot.status == .ready, snapshot.containers.indices.contains(row) else { return }
        selectedID = snapshot.containers[row].id
        updatePresentation()
    }

    @objc private func showList() {
        selectedID = nil
        updatePresentation()
    }

    private func startTimer() {
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: 4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.timerFired() }
        }
        timer.tolerance = 0.3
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

    private func apply(_ newSnapshot: DockerSnapshot) {
        let changed = newSnapshot != snapshot
        snapshot = newSnapshot
        if let selectedID, !newSnapshot.containers.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
            updatePresentation()
        } else if changed {
            table.reloadData()
            updatePresentation()
        }
    }

    private func updatePresentation() {
        let isReady = snapshot.status == .ready
        let list = isReady ? snapshot.containers : []
        let selected = selectedID.flatMap { id in list.first(where: { $0.id == id }) }
        let hasList = !list.isEmpty
        let isDetail = selected != nil

        heading.stringValue = "Docker"
        summary.isHidden = isDetail
        backButton.isHidden = !isDetail
        scroll.isHidden = !(hasList && !isDetail)
        detailView.isHidden = !isDetail
        let isEmpty = !hasList && !isDetail
        emptyTitle.isHidden = !isEmpty
        emptyMessage.isHidden = !isEmpty
        footer.stringValue = "Read-only · auto-refresh"

        if let selected {
            detailView.show(selected)
        }

        switch snapshot.status {
        case .loading:
            summary.stringValue = "Loading…"
            emptyTitle.stringValue = "Checking Docker…"
            emptyMessage.stringValue = "Reading containers from the Docker CLI."
        case .ready:
            summary.stringValue = list.isEmpty ? "No containers" : "\(snapshot.runningCount) running · \(snapshot.totalCount) total"
            if list.isEmpty {
                emptyTitle.stringValue = "No containers"
                emptyMessage.stringValue = "No containers on this Docker context."
            }
        case .cliMissing:
            summary.stringValue = "CLI missing"
            emptyTitle.stringValue = "Docker CLI not found"
            emptyMessage.stringValue = "Install Docker Desktop or the Docker CLI."
        case .daemonUnavailable:
            summary.stringValue = "Engine unavailable"
            emptyTitle.stringValue = "Docker Engine unavailable"
            emptyMessage.stringValue = "Start Docker Engine or check your Docker context."
        case .failed(let message):
            summary.stringValue = "Docker error"
            emptyTitle.stringValue = "Couldn’t read Docker"
            emptyMessage.stringValue = message
        }
        summary.toolTip = summary.stringValue
        emptyMessage.toolTip = emptyMessage.stringValue
    }
}

private final class DockerTable: NSTableView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class DockerButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
private final class DockerRowCell: NSTableCellView {
    private let nameLabel = NSTextField(labelWithString: "")
    private let stateLabel = NSTextField(labelWithString: "")
    private let metricsLabel = NSTextField(labelWithString: "")
    private var showsMetrics = false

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
        stateLabel.font = .systemFont(ofSize: 11, weight: .medium)
        metricsLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        metricsLabel.textColor = .secondaryLabelColor
        metricsLabel.alignment = .right
        metricsLabel.lineBreakMode = .byTruncatingTail
        for label in [nameLabel, stateLabel, metricsLabel] {
            label.translatesAutoresizingMaskIntoConstraints = true
            addSubview(label)
        }
        setAccessibilityElement(true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(identifier:)") }

    // Let the table receive clicks anywhere on the row.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(_ container: DockerContainer) {
        nameLabel.stringValue = container.name
        nameLabel.toolTip = "\(container.name) · \(container.image)"
        stateLabel.stringValue = container.state.label
        stateLabel.textColor = Self.color(for: container.state)
        showsMetrics = container.isRunning
        if container.isRunning {
            let cpu = container.cpuPercent.map { String(format: "%.1f%%", $0) } ?? "—"
            let memory = container.memoryUsage ?? "—"
            metricsLabel.stringValue = "CPU \(cpu) · RAM \(memory)"
            metricsLabel.toolTip = metricsLabel.stringValue
        } else {
            metricsLabel.stringValue = ""
            metricsLabel.toolTip = nil
        }
        setAccessibilityLabel("Open \(container.name)")
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        let inset: CGFloat = 10
        let metricsWidth = showsMetrics ? min(170, max(90, bounds.width * 0.42)) : 0
        let stateWidth: CGFloat = 70
        let nameWidth = max(40, bounds.width - inset * 2 - stateWidth - 14 - metricsWidth)
        nameLabel.frame = CGRect(x: inset, y: max(2, (height - 18) / 2), width: nameWidth, height: 18)
        stateLabel.frame = CGRect(x: nameLabel.frame.maxX + 8, y: max(3, (height - 16) / 2), width: stateWidth, height: 16)
        metricsLabel.frame = CGRect(
            x: stateLabel.frame.maxX + 6,
            y: max(3, (height - 16) / 2),
            width: max(0, bounds.width - (stateLabel.frame.maxX + 6) - inset),
            height: 16
        )
    }

    private static func color(for state: DockerContainerState) -> NSColor {
        switch state {
        case .running: return .systemGreen
        case .paused, .restarting: return .systemOrange
        case .exited, .created: return .secondaryLabelColor
        case .dead: return .systemRed
        case .unknown: return .secondaryLabelColor
        }
    }
}

@MainActor
private final class DockerDetailPanel: NSView {
    private let nameLabel = NSTextField(labelWithString: "")
    private let stateLabel = NSTextField(labelWithString: "")
    private let imageLabel = NSTextField(labelWithString: "")
    private let portsLabel = NSTextField(labelWithString: "")
    private let memoryLabel = NSTextField(labelWithString: "")

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        nameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setAccessibilityLabel("Container name")
        stateLabel.font = .systemFont(ofSize: 11, weight: .medium)
        stateLabel.alignment = .right
        stateLabel.setAccessibilityLabel("Container state")
        for label in [imageLabel, portsLabel, memoryLabel] {
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
        }
        imageLabel.setAccessibilityLabel("Container image")
        portsLabel.setAccessibilityLabel("Container ports")
        memoryLabel.setAccessibilityLabel("Container memory")
        for label in [nameLabel, stateLabel, imageLabel, portsLabel, memoryLabel] {
            addSubview(label)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init()") }

    func show(_ container: DockerContainer) {
        nameLabel.stringValue = container.name
        nameLabel.toolTip = container.name
        stateLabel.stringValue = container.state.label
        stateLabel.toolTip = container.status
        stateLabel.textColor = container.isRunning ? .systemGreen : .secondaryLabelColor
        let image = container.image.isEmpty ? "—" : container.image
        imageLabel.stringValue = "Image  \(image)"
        imageLabel.toolTip = imageLabel.stringValue
        let portText = container.ports.isEmpty ? "None" : container.ports.map(\.display).joined(separator: ", ")
        portsLabel.stringValue = "Ports  \(portText)"
        portsLabel.toolTip = portsLabel.stringValue
        let memory = container.memoryUsage ?? "—"
        let limit = container.memoryLimit ?? "—"
        let memoryText = "Memory  \(memory) / \(limit)"
        if container.isRunning, let cpu = container.cpuPercent {
            memoryLabel.stringValue = "\(memoryText)  ·  CPU \(String(format: "%.1f%%", cpu))"
        } else {
            memoryLabel.stringValue = memoryText
        }
        memoryLabel.toolTip = memoryLabel.stringValue
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height
        let lineHeight: CGFloat = 18
        let stateWidth: CGFloat = 80
        nameLabel.frame = CGRect(x: 0, y: 0, width: max(0, width - stateWidth - 8), height: lineHeight)
        stateLabel.frame = CGRect(x: max(0, width - stateWidth), y: 0, width: stateWidth, height: lineHeight)
        let lines = [imageLabel, portsLabel, memoryLabel]
        for (index, label) in lines.enumerated() {
            let y = 16 + CGFloat(index) * 16
            label.frame = CGRect(x: 0, y: y, width: width, height: min(16, max(0, height - y)))
        }
    }
}
