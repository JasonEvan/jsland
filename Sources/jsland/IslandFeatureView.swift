import AppKit
import QuartzCore

@MainActor
final class IslandFeatureView: NSView {
    private nonisolated static let tabBarHeight: CGFloat = 32
    nonisolated static let preferredHeight = ClipboardHistoryView.preferredHeight + tabBarHeight

    private let tabBar = NSStackView()
    private let pages = NSTabView()
    private let hint = IslandTabHint()
    private weak var hoveredTab: IslandTabButton?

    init(pasteboard: NSPasteboard = .general) {
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)

        let clipboard = ClipboardHistoryView(pasteboard: pasteboard)
        let overview = IslandOverviewView()
        clipboard.onSummaryChange = { [weak overview] enabled, count in
            overview?.updateHistory(enabled: enabled, count: count)
        }
        let features: [(title: String, symbol: String, view: NSView)] = [
            ("Clipboard", "doc.on.clipboard", clipboard),
            ("Overview", "square.grid.2x2", overview),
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
            pages.topAnchor.constraint(equalTo: topAnchor, constant: Self.tabBarHeight),
            pages.leadingAnchor.constraint(equalTo: leadingAnchor),
            pages.trailingAnchor.constraint(equalTo: trailingAnchor),
            pages.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(pasteboard:)") }

    @objc private func selectTab(_ selected: IslandTabButton) {
        pages.selectTabViewItem(at: selected.tag)
        for case let button as IslandTabButton in tabBar.arrangedSubviews {
            button.setSelected(button === selected)
        }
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
        widthAnchor.constraint(equalToConstant: 32).isActive = true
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

@MainActor
private final class IslandOverviewView: NSView {
    private let state = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let note = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        let heading = NSTextField(labelWithString: "This session")
        heading.font = .systemFont(ofSize: 17, weight: .semibold)

        let card = NSView()
        card.wantsLayer = true
        card.layer?.cornerRadius = 8
        card.layer?.borderWidth = 1
        card.layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        card.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.09).cgColor

        let title = NSTextField(labelWithString: "Clipboard History")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        state.font = .systemFont(ofSize: 11, weight: .semibold)
        countLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor

        for view in [heading, card] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        for view in [title, state, countLabel, note] {
            view.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(view)
        }
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: topAnchor),
            heading.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 10),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            title.topAnchor.constraint(equalTo: card.topAnchor, constant: 11),
            title.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            state.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            state.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            countLabel.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 7),
            countLabel.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            note.topAnchor.constraint(equalTo: countLabel.bottomAnchor, constant: 4),
            note.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            note.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -11),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init()") }

    func updateHistory(enabled: Bool, count: Int) {
        state.stringValue = enabled ? "Recording" : "Off"
        state.textColor = enabled ? .systemGreen : .secondaryLabelColor
        countLabel.stringValue = count == 1 ? "1 text saved" : "\(count) texts saved"
        note.stringValue = enabled ? "Clears when jsland quits." : "Enable it from the Clipboard tab."
    }
}
