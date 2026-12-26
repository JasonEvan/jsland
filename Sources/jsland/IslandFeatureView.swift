import AppKit
import QuartzCore

@MainActor
final class IslandFeatureView: NSView {
    nonisolated static let preferredHeight: CGFloat = 118

    private let tabBar = NSStackView()
    private let pages = NSTabView()
    private let hint = IslandTabHint()
    private let shelf = ShelfView()
    private let notes: QuickNotesView
    private let timers: IslandTimerView
    private let docker: DockerMonitorView
    private let localServers: LocalServerView
    let timerStore: IslandTimerStore
    private var panelVisible = false
    private weak var hoveredTab: IslandTabButton?
    private weak var shelfTab: IslandTabButton?
    var onDragStateChange: (() -> Void)?
    var onTextEditingChange: ((Bool) -> Void)?
    var isDraggingFile: Bool { shelf.isDragging }
    var isEditingText: Bool { notes.isEditing || timers.isEditingDuration }

    init(pasteboard: NSPasteboard = .general, notesStore: QuickNotesStore = QuickNotesStore(),
         timerStore: IslandTimerStore = IslandTimerStore(),
         dockerClient: any DockerMonitoring = DockerCLI(),
         localServerClient: any LocalServerMonitoring = LocalServerDetector(),
         openLocalServer: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        notes = QuickNotesView(store: notesStore)
        timers = IslandTimerView(store: timerStore)
        docker = DockerMonitorView(client: dockerClient)
        localServers = LocalServerView(client: localServerClient, openURL: openLocalServer)
        self.timerStore = timerStore
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)

        let clipboard = ClipboardHistoryView(pasteboard: pasteboard)
        shelf.onDragStateChange = { [weak self] in self?.onDragStateChange?() }
        notes.onEditingChange = { [weak self] editing in self?.onTextEditingChange?(editing) }
        timers.onEditingChange = { [weak self] editing in self?.onTextEditingChange?(editing) }
        let features: [(title: String, symbol: String, view: NSView)] = [
            ("Clipboard", "doc.on.clipboard", clipboard),
            ("Shelf", "tray", shelf),
            ("Quick Notes", "note.text", notes),
            ("Timer", "timer", timers),
            ("Docker", "shippingbox", docker),
            ("Local Server", "network", localServers),
        ]

        pages.tabViewType = .noTabsNoBorder
        pages.drawsBackground = false
        tabBar.orientation = .horizontal
        tabBar.spacing = 2
        tabBar.edgeInsets = NSEdgeInsets(top: 2, left: 2, bottom: 2, right: 2)
        tabBar.wantsLayer = true
        tabBar.layer?.cornerRadius = 8
        tabBar.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.07).cgColor
        for (index, feature) in features.enumerated() {
            let page = NSTabViewItem(identifier: feature.title)
            page.view = feature.view
            pages.addTabViewItem(page)
            let button = IslandTabButton(featureTitle: feature.title, symbol: feature.symbol)
            button.tag = index
            button.target = self
            button.action = #selector(selectTab(_:))
            button.onHover = { [weak self] button, isInside in self?.updateHint(for: button, isInside: isInside) }
            button.setSelected(index == 0)
            tabBar.addArrangedSubview(button)
            if feature.view === shelf { shelfTab = button }
        }
        pages.selectTabViewItem(at: 0)

        tabBar.translatesAutoresizingMaskIntoConstraints = false
        pages.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pages)
        addSubview(tabBar)
        addSubview(hint)
        NSLayoutConstraint.activate([
            tabBar.topAnchor.constraint(equalTo: topAnchor),
            tabBar.centerXAnchor.constraint(equalTo: centerXAnchor),
            tabBar.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            tabBar.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            pages.topAnchor.constraint(equalTo: topAnchor),
            pages.leadingAnchor.constraint(equalTo: leadingAnchor),
            pages.trailingAnchor.constraint(equalTo: trailingAnchor),
            pages.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(pasteboard:)") }

    @objc private func selectTab(_ selected: IslandTabButton) {
        let destination = pages.tabViewItem(at: selected.tag)
        if destination !== pages.selectedTabViewItem {
            finishTextEditing()
            pages.selectTabViewItem(destination)
            if destination.view === notes { notes.showNotes() }
            refreshTimer()
            updateBackgroundMonitors()
        }
        for case let button as IslandTabButton in tabBar.arrangedSubviews {
            button.setSelected(button === selected)
        }
    }

    func setPanelVisible(_ visible: Bool) {
        guard panelVisible != visible else { return }
        panelVisible = visible
        updateBackgroundMonitors()
    }

    private func updateBackgroundMonitors() {
        let selected = pages.selectedTabViewItem?.view
        docker.setActive(panelVisible && selected === docker)
        localServers.setActive(panelVisible && selected === localServers)
    }

    func finishTextEditing() {
        if notes.isEditing { notes.finishEditing() }
        if timers.isEditingDuration { timers.finishEditingDuration() }
    }

    func refreshTimer() {
        if pages.selectedTabViewItem?.view === timers { timers.refresh() }
    }

    func saveNotesForTermination() -> Bool { notes.saveForTermination() }

    func updateFileDrop(_ sender: any NSDraggingInfo, isOverIsland: Bool) -> NSDragOperation {
        guard isOverIsland, sender.draggingSourceOperationMask.contains(.copy),
              shelf.isReceiving || shelf.canReceive(sender) else {
            endFileDrop()
            return []
        }
        if !shelf.isReceiving {
            if let shelfTab { selectTab(shelfTab) }
            shelf.setReceiving(true)
        }
        return .copy
    }

    func endFileDrop() { shelf.setReceiving(false) }

    func acceptFileDrop(_ sender: any NSDraggingInfo) -> Bool {
        guard shelf.isReceiving else { return false }
        endFileDrop()
        return shelf.receive(from: sender.draggingPasteboard)
    }

    private func updateHint(for button: IslandTabButton, isInside: Bool) {
        if isInside {
            hoveredTab = button
            hint.reveal(button.featureTitle, below: convert(button.bounds, from: button))
        } else if hoveredTab === button {
            hoveredTab = nil
            hint.dismiss()
        }
    }
}

@MainActor
private final class IslandTabButton: NSButton {
    let featureTitle: String
    var onHover: ((IslandTabButton, Bool) -> Void)?

    init(featureTitle: String, symbol: String) {
        self.featureTitle = featureTitle
        super.init(frame: .zero)
        title = ""
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        imagePosition = .imageOnly
        isBordered = false
        setButtonType(.onOff)
        setAccessibilityLabel(featureTitle)

        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 26).isActive = true
        heightAnchor.constraint(equalToConstant: 24).isActive = true
        wantsLayer = true
        layer?.cornerRadius = 6
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited], owner: self, userInfo: nil
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(featureTitle:symbol:)") }

    func setSelected(_ selected: Bool) {
        state = selected ? .on : .off
        contentTintColor = selected ? .systemCyan : .secondaryLabelColor
        layer?.backgroundColor = selected ? NSColor.systemCyan.withAlphaComponent(0.18).cgColor : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { onHover?(self, true) }
    override func mouseExited(with event: NSEvent) { onHover?(self, false) }
}

@MainActor
private final class IslandTabHint: NSView {
    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.backgroundColor = NSColor(white: 0.14, alpha: 1).cgColor
        layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        layer?.borderWidth = 1
        alphaValue = 0
        setAccessibilityElement(false)
        label.setAccessibilityElement(false)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init()") }

    // Floating labels never block the page or tab underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func reveal(_ title: String, below anchor: CGRect) {
        label.stringValue = title
        let size = CGSize(width: ceil(label.intrinsicContentSize.width) + 16, height: 21)
        let origin = CGPoint(x: anchor.midX - size.width / 2, y: anchor.minY - size.height - 4)
        frame = CGRect(origin: origin, size: size)
        alphaValue = 1
        animate(duration: 0.18, fromOpacity: 0, toOpacity: 1, offset: 4)
    }

    func dismiss() {
        let presentation = layer?.presentation()
        let opacity = presentation?.opacity ?? Float(alphaValue)
        let offset = presentation?.affineTransform().ty ?? 0
        alphaValue = 0
        animate(duration: 0.12, fromOpacity: opacity, toOpacity: 0, offset: offset)
    }

    private func animate(duration: TimeInterval, fromOpacity: Float, toOpacity: Float, offset: CGFloat) {
        let key = "tooltip"
        guard let layer else { return }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            layer.removeAnimation(forKey: key)
            return
        }

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = fromOpacity
        fade.toValue = toOpacity
        fade.duration = duration

        // Animate relative to the newly positioned label, not its previous frame.
        let slide = CABasicAnimation(keyPath: "transform.translation.y")
        slide.fromValue = offset
        slide.toValue = 0
        slide.duration = duration

        let group = CAAnimationGroup()
        group.animations = [fade, slide]
        group.duration = duration
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(group, forKey: key)
    }
}

