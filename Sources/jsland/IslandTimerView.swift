import AppKit

@MainActor
final class IslandTimerView: NSView, NSTextFieldDelegate {
    private struct Presentation: Equatable {
        let mode: IslandTimerMode
        let status: IslandTimerStatus
        let phase: IslandPomodoroPhase?
        let seconds: Int
        let active: IslandTimerMode?
        let countdown: TimeInterval
        let focus: TimeInterval
        let rest: TimeInterval
    }

    private let store: IslandTimerStore
    private var presented: Presentation?
    private var invalidDuration = false
    private var mode: IslandTimerMode = .countdown
    private var editingField: TimerDurationField?
    private var endingEdit = false
    var onEditingChange: ((Bool) -> Void)?
    var isEditingDuration: Bool { editingField != nil }

    private let heading = NSTextField(labelWithString: "Timer")
    private let context = NSTextField(labelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let durationLabel = NSTextField(labelWithString: "")
    private let focusLabel = NSTextField(labelWithString: "Focus")
    private let restLabel = NSTextField(labelWithString: "Break")
    private let countdownField = TimerDurationField()
    private let focusField = TimerDurationField()
    private let restField = TimerDurationField()
    private var modeButtons: [NSButton] = []
    private let startButton = TimerButton(title: "Start", target: nil, action: nil)
    private let resetButton = TimerButton(title: "Reset", target: nil, action: nil)

    override var isFlipped: Bool { true }

    init(store: IslandTimerStore) {
        self.store = store
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        heading.font = .systemFont(ofSize: 17, weight: .semibold)
        context.font = .systemFont(ofSize: 10)
        context.textColor = .secondaryLabelColor
        context.alignment = .right
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 25, weight: .medium)
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        for label in [durationLabel, focusLabel, restLabel] {
            label.font = .systemFont(ofSize: 10)
            label.textColor = .secondaryLabelColor
        }
        for view in [heading, context, timeLabel, statusLabel, durationLabel, focusLabel, restLabel] {
            addSubview(view)
        }
        for (index, title) in ["Countdown", "Stopwatch", "Pomodoro"].enumerated() {
            let button = TimerButton(title: title, target: self, action: #selector(selectMode(_:)))
            button.tag = index
            button.font = .systemFont(ofSize: 11)
            button.setAccessibilityLabel("\(title) mode")
            addSubview(button)
            modeButtons.append(button)
        }
        for (field, label) in [(countdownField, "Countdown duration"), (focusField, "Focus duration"), (restField, "Break duration")] {
            field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            field.alignment = .center
            field.delegate = self
            field.setAccessibilityLabel(label)
            field.toolTip = "Duration in minutes:seconds"
            field.onRequestEditing = { [weak self, weak field] in
                guard let self, let field else { return }
                self.beginEditing(field)
            }
            addSubview(field)
        }
        startButton.target = self
        startButton.action = #selector(toggleRunning)
        resetButton.target = self
        resetButton.action = #selector(reset)
        resetButton.setAccessibilityLabel("Reset timer")
        addSubview(startButton)
        addSubview(resetButton)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(store:)") }

    override func layout() {
        super.layout()
        let width = bounds.width
        heading.frame = NSRect(x: 0, y: 3, width: 120, height: 22)
        context.frame = NSRect(x: width - 132, y: 7, width: 132, height: 16)
        for (index, button) in modeButtons.enumerated() {
            button.frame = NSRect(x: CGFloat(index) * 96, y: 30, width: 93, height: 23)
        }
        timeLabel.frame = NSRect(x: 0, y: 55, width: 145, height: 32)
        statusLabel.frame = NSRect(x: 145, y: 65, width: 90, height: 16)
        startButton.frame = NSRect(x: width - 144, y: 58, width: 70, height: 25)
        resetButton.frame = NSRect(x: width - 72, y: 58, width: 72, height: 25)
        durationLabel.frame = NSRect(x: 0, y: 95, width: 64, height: 16)
        countdownField.frame = NSRect(x: 65, y: 91, width: 75, height: 22)
        focusLabel.frame = NSRect(x: 0, y: 95, width: 35, height: 16)
        focusField.frame = NSRect(x: 37, y: 91, width: 66, height: 22)
        restLabel.frame = NSRect(x: 115, y: 95, width: 38, height: 16)
        restField.frame = NSRect(x: 155, y: 91, width: 66, height: 22)
    }

    func refresh() {
        let snapshot = store.snapshot(for: mode)
        // A running countdown shows 00:00 only once the deadline is reached.
        let seconds = Int(mode == .stopwatch ? snapshot.time.rounded(.down) : snapshot.time.rounded(.up))
        let presentation = Presentation(mode: mode, status: snapshot.status, phase: snapshot.phase, seconds: seconds,
                                        active: store.activeMode, countdown: store.countdownDuration,
                                        focus: store.focusDuration, rest: store.restDuration)
        guard presentation != presented else { return }
        presented = presentation
        timeLabel.stringValue = Self.format(TimeInterval(seconds))
        switch snapshot.status {
        case .ready: statusLabel.stringValue = "Ready"
        case .running:
            switch snapshot.phase {
            case .focus: statusLabel.stringValue = "Focus"
            case .rest: statusLabel.stringValue = "Break"
            case nil: statusLabel.stringValue = "Running"
            }
        case .paused: statusLabel.stringValue = snapshot.phase == .focus ? "Focus · Paused" : snapshot.phase == .rest ? "Break · Paused" : "Paused"
        case .finished: statusLabel.stringValue = "Finished"
        }
        let running = snapshot.status == .running
        startButton.title = running ? "Pause" : snapshot.status == .paused ? "Resume" : "Start"
        startButton.setAccessibilityLabel("\(startButton.title) timer")
        resetButton.isEnabled = snapshot.status != .ready
        for (index, button) in modeButtons.enumerated() {
            button.state = IslandTimerMode.allCases[index] == mode ? .on : .off
            button.bezelStyle = button.state == .on ? .rounded : .texturedRounded
        }
        if let active = store.activeMode, active != mode {
            context.stringValue = "\(Self.name(active)) active"
            startButton.toolTip = "Starting pauses the active \(Self.name(active).lowercased()) session"
        } else {
            context.stringValue = ""
            startButton.toolTip = nil
        }
        if invalidDuration { context.stringValue = "Enter a valid MM:SS" }
        let editable = snapshot.status == .ready || snapshot.status == .finished
        let isCountdown = mode == .countdown
        let isPomodoro = mode == .pomodoro
        durationLabel.stringValue = "Duration"
        durationLabel.isHidden = !isCountdown
        focusLabel.isHidden = !isPomodoro
        restLabel.isHidden = !isPomodoro
        let fields = [
            (countdownField, isCountdown, store.countdownDuration),
            (focusField, isPomodoro, store.focusDuration),
            (restField, isPomodoro, store.restDuration),
        ]
        for (field, visible, duration) in fields where field !== editingField {
            if field.isHidden == visible { field.isHidden = !visible }
            if field.isEnabled != editable { field.isEnabled = editable }
            let display = Self.format(duration)
            if field.stringValue != display { field.stringValue = display }
        }
    }

    func finishEditingDuration() {
        guard let field = editingField, !endingEdit else { return }
        endingEdit = true
        let entered = (field.currentEditor() as? NSTextView)?.string ?? field.stringValue
        if let value = Self.parseDuration(entered) {
            if field === countdownField {
                invalidDuration = !store.configureCountdown(value)
            } else if field === focusField {
                invalidDuration = !store.configurePomodoro(focus: value, rest: store.restDuration)
            } else {
                invalidDuration = !store.configurePomodoro(focus: store.focusDuration, rest: value)
            }
        } else {
            invalidDuration = true
        }
        editingField = nil
        if window?.firstResponder === field.currentEditor() { window?.makeFirstResponder(nil) }
        endingEdit = false
        onEditingChange?(false)
        presented = nil
        refresh()
    }

    private func beginEditing(_ field: TimerDurationField) {
        guard field.isEnabled, editingField !== field else { return }
        if editingField != nil { finishEditingDuration() }
        editingField = field
        invalidDuration = false
        presented = nil
        onEditingChange?(true)
        if let editor = field.currentEditor() {
            editor.selectAll(nil)
        } else {
            field.selectText(nil)
        }
        refresh()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? TimerDurationField, field === editingField else { return }
        finishEditingDuration()
    }

    @objc private func selectMode(_ sender: NSButton) {
        finishEditingDuration()
        mode = IslandTimerMode.allCases[sender.tag]
        invalidDuration = false
        presented = nil
        refresh()
    }

    @objc private func toggleRunning() {
        finishEditingDuration()
        invalidDuration = false
        if store.snapshot(for: mode).status == .running { store.pause(mode) }
        else { store.start(mode) }
        refresh()
    }

    @objc private func reset() {
        finishEditingDuration()
        invalidDuration = false
        store.reset(mode)
        refresh()
    }

    private static func name(_ mode: IslandTimerMode) -> String {
        switch mode {
        case .countdown: return "Countdown"
        case .stopwatch: return "Stopwatch"
        case .pomodoro: return "Pomodoro"
        }
    }

    private static func format(_ time: TimeInterval) -> String {
        let seconds = max(0, Int(time.rounded(.down)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    private static func parseDuration(_ text: String) -> TimeInterval? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let minutes = Int(parts[0]), let seconds = Int(parts[1]),
              minutes >= 0, minutes <= 1439, seconds >= 0, seconds < 60 else { return nil }
        let total = minutes * 60 + seconds
        return (1...86_399).contains(total) ? TimeInterval(total) : nil
    }
}

private final class TimerButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class TimerDurationField: NSTextField {
    var onRequestEditing: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        // Make the nonactivating panel key before installing the shared field editor.
        if isEnabled, window?.isKeyWindow != true || currentEditor() == nil {
            onRequestEditing?()
        } else {
            super.mouseDown(with: event)
        }
    }
}
