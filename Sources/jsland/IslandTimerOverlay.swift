import AppKit
import UserNotifications

@MainActor
final class IslandTimerIndicatorView: NSView {
    private static let trackWidth: CGFloat = 22
    private static let inset: CGFloat = 2

    var indicator: IslandTimerIndicator? {
        didSet { if indicator != oldValue { needsDisplay = true } }
    }

    static func screenFrame(for screen: NSScreen, notchHeight: CGFloat, notchWidth: CGFloat?) -> CGRect {
        let notched = notchHeight > 0
        let centerSpan = notched ? (notchWidth ?? 180) : 120
        let width = centerSpan + 2 * (trackWidth + inset + 6)
        let y = notched ? screen.frame.maxY - notchHeight + 5 : screen.visibleFrame.maxY - 10
        return CGRect(x: screen.frame.midX - width / 2, y: y - 5, width: width, height: 10)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.clear(dirtyRect)
        guard let indicator else { return }
        let tint: NSColor
        if indicator.completed || indicator.phase == .rest {
            tint = .systemGreen
        } else if indicator.phase == .focus {
            tint = .systemOrange
        } else {
            tint = .systemCyan
        }

        let left = CGRect(x: bounds.minX + Self.inset, y: bounds.midY - 1.5, width: Self.trackWidth, height: 3)
        let right = CGRect(x: bounds.maxX - Self.inset - Self.trackWidth, y: left.minY, width: left.width, height: left.height)
        if indicator.completed {
            drawCheck(at: CGPoint(x: left.maxX - 4, y: left.midY), tint: tint)
            drawCheck(at: CGPoint(x: right.minX + 4, y: right.midY), tint: tint)
        } else if let fraction = indicator.remainingFraction {
            drawTrack(left, fraction: fraction, fromRight: true, tint: tint)
            drawTrack(right, fraction: fraction, fromRight: false, tint: tint)
        } else {
            drawDot(at: CGPoint(x: left.maxX - 3, y: left.midY), tint: tint)
            drawDot(at: CGPoint(x: right.minX + 3, y: right.midY), tint: tint)
        }
    }

    private func drawTrack(_ rect: CGRect, fraction: Double, fromRight: Bool, tint: NSColor) {
        fill(rect.insetBy(dx: -1, dy: -1), with: NSColor.black.withAlphaComponent(0.65))
        fill(rect, with: NSColor.white.withAlphaComponent(0.27))
        let width = rect.width * fraction
        if width > 0 {
            let start = fromRight ? rect.maxX - width : rect.minX
            fill(CGRect(x: start, y: rect.minY, width: width, height: rect.height), with: tint)
        }
    }

    private func drawDot(at point: CGPoint, tint: NSColor) {
        fill(CGRect(x: point.x - 3.5, y: point.y - 3.5, width: 7, height: 7),
             with: NSColor.black.withAlphaComponent(0.65))
        fill(CGRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5), with: tint)
    }

    private func drawCheck(at point: CGPoint, tint: NSColor) {
        fill(CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10),
             with: NSColor.black.withAlphaComponent(0.65))
        let check = NSBezierPath()
        check.move(to: CGPoint(x: point.x - 2.7, y: point.y))
        check.line(to: CGPoint(x: point.x - 0.7, y: point.y - 2))
        check.line(to: CGPoint(x: point.x + 3, y: point.y + 2.3))
        check.lineWidth = 1.5
        check.lineCapStyle = .round
        check.lineJoinStyle = .round
        tint.setStroke()
        check.stroke()
    }

    private func fill(_ rect: CGRect, with color: NSColor) {
        color.setFill()
        let radius = min(rect.width, rect.height) / 2
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }
}

@MainActor
final class IslandTimerNotifications: NSObject, UNUserNotificationCenterDelegate {
    private var requested = false
    private lazy var center: UNUserNotificationCenter? = {
        // UserNotifications requires a registered app identity, unlike `swift run`.
        guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else { return nil }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        return center
    }()

    func requestPermissionIfNeeded() {
        guard !requested else { return }
        requested = true
        center?.requestAuthorization(options: .alert) { _, _ in }
    }

    func deliver(_ event: IslandTimerEvent) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        switch event {
        case .countdownFinished:
            content.title = "Countdown finished"
            content.body = "Your jsland timer is done."
        case .pomodoroPhaseChanged(.focus):
            content.title = "Time to focus"
            content.body = "Your Pomodoro break is over."
        case .pomodoroPhaseChanged(.rest):
            content.title = "Time for a break"
            content.body = "Your Pomodoro focus session is over."
        }
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) { _ in }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
