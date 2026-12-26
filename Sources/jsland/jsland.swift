import AppKit
import Darwin
import Dispatch

@main
struct JSLand {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = IslandController()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.applicationIconImage = applicationIcon()
        installMainMenu(app)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    @MainActor
    private static func applicationIcon() -> NSImage? {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        if let url = Bundle.module.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return nil
    }

    @MainActor
    private static func installMainMenu(_ app: NSApplication) {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About jsland", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide jsland", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit jsland", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        app.mainMenu = mainMenu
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
private final class IslandPanel: NSPanel {
    var isEditingText = false
    var onCancelTextEditing: (() -> Void)?

    override var canBecomeKey: Bool { isEditingText }

    override func sendEvent(_ event: NSEvent) {
        if isEditingText, event.type == .keyDown, event.keyCode == 53,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            onCancelTextEditing?()
            return
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isEditingText, let editor = firstResponder as? NSTextView,
              event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command else {
            return super.performKeyEquivalent(with: event)
        }

        switch event.charactersIgnoringModifiers {
        case "c": editor.copy(nil)
        case "x": editor.cut(nil)
        case "v": editor.paste(nil)
        case "a": editor.selectAll(nil)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

@MainActor
private final class IslandController: NSObject, NSApplicationDelegate {
    private let panel = IslandPanel(
        contentRect: .zero,
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    private let timerPanel = NSPanel(
        contentRect: .zero,
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    private let timerIndicator = IslandTimerIndicatorView()
    private let timerNotifications = IslandTimerNotifications()
    private let content = IslandView()
    private let features: IslandFeatureView
    private lazy var featureTop = features.topAnchor.constraint(equalTo: content.topAnchor)
    private lazy var featureWidth = features.widthAnchor.constraint(equalToConstant: IslandPlacement.minimumWidth - 44)
    private var hoverTimer: Timer?
    private var animationTimer: Timer?
    private var timerTick: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var transition: IslandTransition?
    private var wantsIsland = false
    private var quitSignals: [DispatchSourceSignal] = []

    init(features: IslandFeatureView = IslandFeatureView()) {
        self.features = features
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureOverlay(panel, title: "jsland", level: .statusBar)
        configureOverlay(timerPanel, title: "jsland Timer Indicator",
                         level: NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1))
        timerPanel.ignoresMouseEvents = true
        timerIndicator.wantsLayer = true
        timerPanel.contentView = timerIndicator

        content.wantsLayer = true
        content.fileDropTarget = features
        content.registerForDraggedTypes([.fileURL])
        features.onDragStateChange = { [weak self] in self?.updateVisibility() }
        features.onTextEditingChange = { [weak self] editing in self?.updateTextEditing(editing) }
        panel.onCancelTextEditing = { [weak self] in self?.features.finishTextEditing() }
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

        observeQuitSignal(SIGINT)
        observeQuitSignal(SIGTERM)
        observeTimers()
        positionIsland()
        // Sampling also works over the menu bar, without a global input monitor.
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateVisibility() }
        }
        hoverTimer?.tolerance = 0.01
    }

    private func configureOverlay(_ window: NSPanel, title: String, level: NSWindow.Level) {
        window.title = title
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.isMovable = false
        window.animationBehavior = .none
        window.level = level
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        if #available(macOS 13.0, *) {
            window.collectionBehavior.insert(.canJoinAllApplications)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if features.saveNotesForTermination() { return .terminateNow }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Quick Notes couldn’t be saved"
        alert.informativeText = "Check access to Documents/jsland and try again. Quitting now will discard unsaved changes."
        alert.addButton(withTitle: "Keep jsland Open")
        let discard = alert.addButton(withTitle: "Quit Without Saving")
        discard.hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        hoverTimer?.invalidate()
        animationTimer?.invalidate()
        timerTick?.invalidate()
        features.setPanelVisible(false)
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        for source in quitSignals { source.cancel() }
    }

    private func observeQuitSignal(_ number: Int32) {
        // Route terminal exits through the same save path as Quit jsland.
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated { NSApplication.shared.terminate(nil) }
        }
        source.resume()
        quitSignals.append(source)
    }

    private func observeTimers() {
        features.timerStore.onChange = { [weak self] in self?.updateTimerPresentation() }
        features.timerStore.onEvent = { [weak self] event in self?.timerNotifications.deliver(event) }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.features.timerStore.refresh() }
        }
    }

    private func updateTimerPresentation() {
        let timers = features.timerStore
        if timers.activeMode != nil { timerNotifications.requestPermissionIfNeeded() }
        if timers.needsTicks {
            if timerTick == nil {
                let tick = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.features.timerStore.refresh() }
                }
                tick.tolerance = 0.01
                RunLoop.main.add(tick, forMode: .common)
                timerTick = tick
            }
        } else {
            timerTick?.invalidate()
            timerTick = nil
        }

        if panel.isVisible { features.refreshTimer() }
        timerIndicator.indicator = content.placement == nil ? nil : timers.indicator
        if timerIndicator.indicator != nil {
            if !timerPanel.isVisible { timerPanel.orderFrontRegardless() }
        } else if timerPanel.isVisible {
            timerPanel.orderOut(nil)
        }
    }

    private func updateTextEditing(_ editing: Bool) {
        panel.isEditingText = editing
        if editing {
            updateVisibility()
            panel.makeKey()
        } else {
            if panel.isKeyWindow {
                // Ordering out releases nonactivating key focus back to the previous app.
                panel.orderOut(nil)
                panel.orderFrontRegardless()
            }
            updateVisibility()
        }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        positionIsland()
    }

    private func updateVisibility() {
        let shouldShow = content.placement.map {
            features.isEditingText || features.isDraggingFile
                || $0.shouldShow(at: NSEvent.mouseLocation, isVisible: wantsIsland)
        } ?? false
        guard shouldShow != wantsIsland else { return }
        wantsIsland = shouldShow
        features.setPanelVisible(shouldShow)
        let target: CGFloat = shouldShow ? 1 : 0
        if shouldShow { features.refreshTimer() }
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
            features.setPanelVisible(false)
            finishTransition(at: 0)
            updateTimerPresentation()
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
        timerPanel.setFrame(IslandTimerIndicatorView.screenFrame(for: screen, notchHeight: placement.notchHeight,
                                                               notchWidth: notchWidth), display: true)
        updateTimerPresentation()
        updateVisibility()
    }
}
