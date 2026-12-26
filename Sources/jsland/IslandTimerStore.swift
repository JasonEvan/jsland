import Foundation
import Darwin

enum IslandTimerMode: String, CaseIterable {
    case countdown, stopwatch, pomodoro
}

enum IslandPomodoroPhase: Equatable {
    case focus, rest
}

enum IslandTimerStatus: Equatable {
    case ready, running, paused, finished
}

struct IslandTimerSnapshot: Equatable {
    let status: IslandTimerStatus
    let time: TimeInterval
    let remainingFraction: Double?
    let phase: IslandPomodoroPhase?
}

struct IslandTimerIndicator: Equatable {
    let mode: IslandTimerMode
    let remainingFraction: Double?
    let phase: IslandPomodoroPhase?
    let completed: Bool
}

enum IslandTimerEvent: Equatable {
    case countdownFinished
    case pomodoroPhaseChanged(IslandPomodoroPhase)
}

@MainActor
final class IslandTimerStore {
    private struct State {
        var status: IslandTimerStatus = .ready
        // Remaining time, or elapsed time for the stopwatch, at the anchor.
        var time: TimeInterval
        var anchor: TimeInterval = 0
        var phase: IslandPomodoroPhase = .focus
    }

    private static let continuousTimeScale: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom) / 1_000_000_000
    }()

    private let now: () -> TimeInterval
    private var states: [IslandTimerMode: State] = [
        .countdown: State(time: 300),
        .stopwatch: State(time: 0),
        .pomodoro: State(time: 1_500),
    ]
    private var sampledTime: TimeInterval
    private var completionUntil: TimeInterval?
    private(set) var activeMode: IslandTimerMode?
    private(set) var countdownDuration: TimeInterval = 300
    private(set) var focusDuration: TimeInterval = 1_500
    private(set) var restDuration: TimeInterval = 300
    var onChange: (() -> Void)?
    var onEvent: ((IslandTimerEvent) -> Void)?

    init(now: (() -> TimeInterval)? = nil) {
        let clock = now ?? { Double(mach_continuous_time()) * Self.continuousTimeScale }
        self.now = clock
        sampledTime = clock()
    }

    var needsTicks: Bool { activeMode != nil || completionUntil != nil }

    var indicator: IslandTimerIndicator? {
        if let mode = activeMode {
            let current = snapshot(for: mode)
            return IslandTimerIndicator(mode: mode, remainingFraction: current.remainingFraction,
                                        phase: current.phase, completed: false)
        }
        if completionUntil != nil {
            return IslandTimerIndicator(mode: .countdown, remainingFraction: 0, phase: nil, completed: true)
        }
        return nil
    }

    func snapshot(for mode: IslandTimerMode) -> IslandTimerSnapshot {
        let state = states[mode]!
        let elapsed = state.status == .running ? max(0, sampledTime - state.anchor) : 0
        let time = mode == .stopwatch ? state.time + elapsed : max(0, state.time - elapsed)
        let duration = mode == .countdown ? countdownDuration : (state.phase == .focus ? focusDuration : restDuration)
        return IslandTimerSnapshot(status: state.status, time: time,
                                   remainingFraction: mode == .stopwatch ? nil : min(1, max(0, time / duration)),
                                   phase: mode == .pomodoro ? state.phase : nil)
    }

    func start(_ mode: IslandTimerMode) {
        mutate { time in
            guard self.activeMode != mode else { return false }
            if let old = self.activeMode { self.pauseRunning(old, at: time) }
            var state = self.states[mode]!
            if state.status == .finished {
                state.time = mode == .countdown ? self.countdownDuration : 0
                state.status = .ready
            }
            state.anchor = time
            state.status = .running
            self.states[mode] = state
            self.activeMode = mode
            self.completionUntil = nil
            return true
        }
    }

    func pause(_ mode: IslandTimerMode) {
        mutate { time in
            guard self.activeMode == mode else { return false }
            self.pauseRunning(mode, at: time)
            return true
        }
    }

    func reset(_ mode: IslandTimerMode) {
        mutate { _ in
            if self.activeMode == mode { self.activeMode = nil }
            switch mode {
            case .countdown:
                self.states[mode] = State(time: self.countdownDuration)
                self.completionUntil = nil
            case .stopwatch:
                self.states[mode] = State(time: 0)
            case .pomodoro:
                self.states[mode] = State(time: self.focusDuration)
            }
            return true
        }
    }

    func refresh() {
        mutate { _ in false }
    }

    @discardableResult
    func configureCountdown(_ seconds: TimeInterval) -> Bool {
        var accepted = false
        mutate { _ in
            guard Self.validDuration(seconds), self.canConfigure(.countdown) else { return false }
            accepted = true
            self.countdownDuration = seconds
            self.states[.countdown] = State(time: seconds)
            self.completionUntil = nil
            return true
        }
        return accepted
    }

    @discardableResult
    func configurePomodoro(focus: TimeInterval, rest: TimeInterval) -> Bool {
        var accepted = false
        mutate { _ in
            guard Self.validDuration(focus), Self.validDuration(rest), self.canConfigure(.pomodoro) else { return false }
            accepted = true
            self.focusDuration = focus
            self.restDuration = rest
            self.states[.pomodoro] = State(time: focus)
            return true
        }
        return accepted
    }

    private static func validDuration(_ value: TimeInterval) -> Bool {
        value.isFinite && value >= 1 && value <= 86_399 && value.rounded(.towardZero) == value
    }

    private func canConfigure(_ mode: IslandTimerMode) -> Bool {
        let status = states[mode]!.status
        return status == .ready || status == .finished
    }

    private func pauseRunning(_ mode: IslandTimerMode, at time: TimeInterval) {
        var state = states[mode]!
        let elapsed = max(0, time - state.anchor)
        state.time = mode == .stopwatch ? state.time + elapsed : max(0, state.time - elapsed)
        state.status = .paused
        states[mode] = state
        activeMode = nil
    }

    // Synchronize once before every operation; callbacks see the completed mutation.
    private func mutate(_ operation: (TimeInterval) -> Bool) {
        let time = now()
        let (updated, event) = synchronize(at: time)
        let changed = operation(time)
        if updated || changed { onChange?() }
        if let event { onEvent?(event) }
    }

    private func synchronize(at time: TimeInterval) -> (Bool, IslandTimerEvent?) {
        sampledTime = time
        var changed = false
        var event: IslandTimerEvent?
        if let until = completionUntil, time >= until {
            completionUntil = nil
            changed = true
        }
        if let mode = activeMode {
            changed = true // Running displays advance on each tick.
            var state = states[mode]!
            let deadline = state.anchor + state.time
            if mode == .countdown && time >= deadline {
                state.status = .finished
                state.time = 0
                states[mode] = state
                activeMode = nil
                completionUntil = time + 4
                event = .countdownFinished
            } else if mode == .pomodoro && time >= deadline {
                // Advance from the exact boundary, skipping whole cycles in constant time.
                let next: IslandPomodoroPhase = state.phase == .focus ? .rest : .focus
                let nextDuration = next == .focus ? focusDuration : restDuration
                let cycle = focusDuration + restDuration
                let overshoot = (time - deadline).truncatingRemainder(dividingBy: cycle)
                if overshoot < nextDuration {
                    state.phase = next
                    state.time = nextDuration - overshoot
                } else {
                    state.phase = next == .focus ? .rest : .focus
                    state.time = cycle - overshoot
                }
                state.anchor = time
                states[mode] = state
                event = .pomodoroPhaseChanged(state.phase)
            }
        }
        return (changed, event)
    }
}
