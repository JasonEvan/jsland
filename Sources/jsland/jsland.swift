import AppKit

@main
struct JSLand {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = IslandController()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

struct IslandPlacement {
    static let bodyHeight = IslandFeatureView.preferredHeight + 27
    static let minimumWidth: CGFloat = 460
    let frame: CGRect
    let notchHeight: CGFloat
    private let collapsedSize: CGSize
    private let activationArea: CGRect
    private let retentionArea: CGRect

    // Keep the extra width from the opening bounce inside the window.
    var panelFrame: CGRect {
        let padding = max(20, ceil((frame.width - collapsedSize.width) * 0.06))
        return frame.insetBy(dx: -padding, dy: 0)
    }

    init(screenFrame: CGRect, visibleFrame: CGRect, notchHeight: CGFloat, notchWidth: CGFloat?) {
        self.notchHeight = notchHeight
        let notchWidth = notchWidth ?? 180
        let width = notchHeight > 0 ? max(Self.minimumWidth, notchWidth + 276) : Self.minimumWidth
        collapsedSize = notchHeight > 0 ? CGSize(width: notchWidth, height: notchHeight) : CGSize(width: 120, height: 28)
        let triggerWidth = notchHeight > 0 ? max(312, notchWidth + 156) : 204
        let top = notchHeight > 0 ? screenFrame.maxY : visibleFrame.maxY - 8
        let bodyTop = top - notchHeight
        let body = CGRect(
            x: screenFrame.midX - width / 2,
            y: bodyTop - Self.bodyHeight,
            width: width,
            height: Self.bodyHeight
        )
        frame = CGRect(x: body.minX, y: body.minY, width: width, height: Self.bodyHeight + notchHeight)
        activationArea = CGRect(
            x: screenFrame.midX - triggerWidth / 2,
            y: bodyTop - 16,
            width: triggerWidth,
            height: screenFrame.maxY - bodyTop + 16
        )
        retentionArea = body.insetBy(dx: -12, dy: -12)
    }

    func shouldShow(at pointer: CGPoint, isVisible: Bool) -> Bool {
        activationArea.contains(pointer) || (isVisible && retentionArea.contains(pointer))
    }

    func outline(in bounds: CGRect, expansion: CGFloat) -> CGRect {
        let width = collapsedSize.width + (frame.width - collapsedSize.width) * expansion
        let height = collapsedSize.height + (bounds.height - collapsedSize.height) * min(1, expansion)
        return CGRect(x: bounds.midX - width / 2, y: bounds.minY, width: width, height: height)
    }
}

struct IslandTransition {
    let from: CGFloat
    let to: CGFloat
    let startedAt: TimeInterval

    var duration: TimeInterval { to > from ? 0.32 : 0.24 }

    func expansion(at time: TimeInterval) -> CGFloat {
        let t = min(1, max(0, (time - startedAt) / duration))
        if t == 1 { return to }
        let remaining = 1 - t
        // Ease past the target once on opening; close without bouncing.
        let eased = to > from
            ? 1 - remaining * remaining * (2.8 * remaining - 1.8)
            : 1 - remaining * remaining * remaining
        return from + (to - from) * eased
    }
}

@MainActor
private final class IslandView: NSView {
    override var isFlipped: Bool { true }
    weak var fileDropTarget: IslandFeatureView?

    var placement: IslandPlacement? {
        didSet { needsDisplay = true }
    }
    var expansion: CGFloat = 0 {
        didSet { needsDisplay = true }
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let placement, let fileDropTarget else { return [] }
        let pointer = convert(sender.draggingLocation, from: nil)
        let isOverIsland = placement.outline(in: bounds, expansion: expansion).contains(pointer)
        return fileDropTarget.updateFileDrop(sender, isOverIsland: isOverIsland)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { fileDropTarget?.endFileDrop() }

    override func draggingEnded(_ sender: any NSDraggingInfo) { fileDropTarget?.endFileDrop() }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        draggingUpdated(sender) == .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        fileDropTarget?.acceptFileDrop(sender) ?? false
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(dirtyRect)
        guard let placement else { return }

        let outline = placement.outline(in: bounds, expansion: expansion)
        let path = CGMutablePath()
        if placement.notchHeight > 0 {
            let depth = min(1, expansion)
            let topRadius = min(5 + 5 * depth, outline.height / 3)
            let bottomRadius = min(8 + 10 * depth, outline.height / 3)
            let top = outline.minY
            let bottom = outline.maxY
            let left = outline.minX + topRadius
            let right = outline.maxX - topRadius

            path.move(to: CGPoint(x: outline.minX, y: top))
            path.addLine(to: CGPoint(x: outline.maxX, y: top))
            path.addQuadCurve(to: CGPoint(x: right, y: top + topRadius), control: CGPoint(x: right, y: top))
            path.addArc(tangent1End: CGPoint(x: right, y: bottom),
                        tangent2End: CGPoint(x: left, y: bottom), radius: bottomRadius)
            path.addArc(tangent1End: CGPoint(x: left, y: bottom),
                        tangent2End: CGPoint(x: left, y: top), radius: bottomRadius)
            path.addLine(to: CGPoint(x: left, y: top + topRadius))
            path.addQuadCurve(to: CGPoint(x: outline.minX, y: top), control: CGPoint(x: left, y: top))
            path.closeSubpath()
        } else {
            let radius = min(20, outline.height / 2)
            path.addRoundedRect(in: outline, cornerWidth: radius, cornerHeight: radius)
        }
        context.addPath(path)
        context.setFillColor(NSColor.black.cgColor)
        context.fillPath()
    }
}

@MainActor
private final class IslandController: NSObject, NSApplicationDelegate {
    private let panel = NSPanel(
        contentRect: .zero,
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    private let content = IslandView()
    private let features = IslandFeatureView()
    private lazy var featureTop = features.topAnchor.constraint(equalTo: content.topAnchor)
    private lazy var featureWidth = features.widthAnchor.constraint(equalToConstant: IslandPlacement.minimumWidth - 44)
    private var hoverTimer: Timer?
    private var animationTimer: Timer?
    private var transition: IslandTransition?
    private var wantsIsland = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel.title = "jsland"
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        if #available(macOS 13.0, *) {
            panel.collectionBehavior.insert(.canJoinAllApplications)
        }

        content.wantsLayer = true
        content.fileDropTarget = features
        content.registerForDraggedTypes([.fileURL])
        features.onDragStateChange = { [weak self] in self?.updateVisibility() }
        panel.contentView = content

        features.alphaValue = 0
        features.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(features)
        NSLayoutConstraint.activate([
            features.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            featureTop,
            featureWidth,
            features.heightAnchor.constraint(equalToConstant: IslandFeatureView.preferredHeight),
        ])

        let menu = NSMenu()
        let quit = menu.addItem(withTitle: "Quit jsland", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quit.target = NSApplication.shared
        content.menu = menu
        features.menu = menu

        positionIsland()
        // Sampling also works over the menu bar, without a global input monitor.
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateVisibility() }
        }
        hoverTimer?.tolerance = 0.01
    }

    func applicationWillTerminate(_ notification: Notification) {
        hoverTimer?.invalidate()
        animationTimer?.invalidate()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        positionIsland()
    }

    private func updateVisibility() {
        let shouldShow = content.placement.map {
            features.isDraggingFile || $0.shouldShow(at: NSEvent.mouseLocation, isVisible: wantsIsland)
        } ?? false
        guard shouldShow != wantsIsland else { return }
        wantsIsland = shouldShow
        let target: CGFloat = shouldShow ? 1 : 0
        guard content.expansion != target, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            finishTransition(at: target)
            return
        }

        if shouldShow && !panel.isVisible {
            panel.orderFrontRegardless()
        }
        transition = IslandTransition(from: content.expansion, to: target, startedAt: ProcessInfo.processInfo.systemUptime)
        if animationTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.advanceTransition() }
            }
            // Keep the reveal running while AppKit tracks an incoming file drag.
            RunLoop.main.add(timer, forMode: .common)
            animationTimer = timer
        }
    }

    private func advanceTransition() {
        guard let transition else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if now - transition.startedAt >= transition.duration {
            finishTransition(at: transition.to)
        } else {
            render(expansion: transition.expansion(at: now))
        }
    }

    private func finishTransition(at expansion: CGFloat) {
        animationTimer?.invalidate()
        animationTimer = nil
        transition = nil
        render(expansion: expansion)
        if expansion == 0 {
            panel.orderOut(nil)
        } else if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    private func render(expansion: CGFloat) {
        content.expansion = expansion
        let reveal = min(1, max(0, (expansion - 0.9) * 10))
        if features.alphaValue != reveal { features.alphaValue = reveal }
    }

    private func positionIsland() {
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? screens.first else {
            content.placement = nil
            wantsIsland = false
            finishTransition(at: 0)
            return
        }

        let notchWidth = screen.auxiliaryTopLeftArea.flatMap { left in
            screen.auxiliaryTopRightArea.map { right in right.minX - left.maxX }
        }
        let placement = IslandPlacement(
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            notchHeight: screen.safeAreaInsets.top,
            notchWidth: notchWidth
        )
        content.placement = placement
        featureTop.constant = placement.notchHeight + 12
        featureWidth.constant = placement.frame.width - 44
        panel.setFrame(placement.panelFrame, display: true)
        updateVisibility()
    }
}
