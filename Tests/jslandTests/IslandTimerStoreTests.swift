import Foundation
import Testing
@testable import jsland

@MainActor
@Test func countdownFinishesOnceAndExpiresIndicator() {
    var time: TimeInterval = 100
    let store = IslandTimerStore(now: { time })
    var events: [IslandTimerEvent] = []
    store.onEvent = { events.append($0) }
    #expect(store.configureCountdown(10))
    store.start(.countdown)
    time = 109.5
    store.refresh()
    #expect(store.snapshot(for: .countdown).time == 0.5)
    time = 110
    store.refresh()
    #expect(store.snapshot(for: .countdown).status == .finished)
    #expect(store.indicator?.completed == true)
    #expect(store.needsTicks)
    store.refresh()
    #expect(events == [.countdownFinished])
    time = 114
    store.refresh()
    #expect(store.indicator == nil)
    #expect(!store.needsTicks)
    store.start(.countdown)
    #expect(store.snapshot(for: .countdown).time == 10)
    #expect(store.snapshot(for: .countdown).status == .running)

    time = 1_000
    store.refresh()
    #expect(store.indicator?.completed == true)
    #expect(events == [.countdownFinished, .countdownFinished])
    time = 1_004
    store.refresh()
    #expect(store.indicator == nil)
}

@MainActor
@Test func stopwatchPauseResumeAndModeExclusivity() {
    var time: TimeInterval = 0
    let store = IslandTimerStore(now: { time })
    store.start(.stopwatch)
    time = 3
    store.start(.countdown)
    #expect(store.snapshot(for: .stopwatch).status == .paused)
    #expect(store.snapshot(for: .stopwatch).time == 3)
    #expect(store.activeMode == .countdown)
    time = 5
    store.start(.stopwatch)
    #expect(store.snapshot(for: .countdown).time == 298)
    #expect(store.indicator?.remainingFraction == nil)
    time = 9
    store.pause(.stopwatch)
    #expect(store.snapshot(for: .stopwatch).time == 7)
    #expect(store.indicator == nil)
    time = 50
    store.start(.stopwatch)
    time = 51
    store.refresh()
    #expect(store.snapshot(for: .stopwatch).time == 8)
}

@MainActor
@Test func pomodoroBoundariesAndLongWakeCatchUp() {
    var time: TimeInterval = 0
    let store = IslandTimerStore(now: { time })
    var events: [IslandTimerEvent] = []
    store.onEvent = { events.append($0) }
    #expect(store.configurePomodoro(focus: 10, rest: 3))
    store.start(.pomodoro)
    time = 10
    store.refresh()
    #expect(store.snapshot(for: .pomodoro).phase == .rest)
    #expect(store.snapshot(for: .pomodoro).time == 3)
    time = 13
    store.refresh()
    #expect(store.snapshot(for: .pomodoro).phase == .focus)
    #expect(store.snapshot(for: .pomodoro).time == 10)
    time = 13 + 13 * 1_000_000 + 11
    store.refresh()
    #expect(store.snapshot(for: .pomodoro).phase == .rest)
    #expect(store.snapshot(for: .pomodoro).time == 2)
    #expect(events == [.pomodoroPhaseChanged(.rest), .pomodoroPhaseChanged(.focus), .pomodoroPhaseChanged(.rest)])
    time += 2
    store.refresh()
    #expect(store.snapshot(for: .pomodoro).phase == .focus)
    #expect(store.snapshot(for: .pomodoro).time == 10)
}

@MainActor
@Test func timerDurationValidationAndReset() {
    var time: TimeInterval = 0
    let store = IslandTimerStore(now: { time })
    for invalid in [0.0, -1, 0.5, 86_400, Double.infinity, Double.nan] {
        #expect(!store.configureCountdown(invalid))
        #expect(!store.configurePomodoro(focus: 10, rest: invalid))
    }
    #expect(store.countdownDuration == 300)
    #expect(store.focusDuration == 1_500)
    #expect(store.configureCountdown(86_399))
    #expect(store.configurePomodoro(focus: 1, rest: 2))
    store.start(.pomodoro)
    #expect(!store.configurePomodoro(focus: 3, rest: 4))
    time = 1
    store.refresh()
    store.pause(.pomodoro)
    #expect(!store.configurePomodoro(focus: 3, rest: 4))
    store.reset(.pomodoro)
    #expect(store.snapshot(for: .pomodoro).phase == .focus)
    #expect(store.snapshot(for: .pomodoro).time == 1)
    #expect(store.snapshot(for: .pomodoro).status == .ready)
    #expect(store.configurePomodoro(focus: 3, rest: 4))
    store.start(.countdown)
    store.reset(.countdown)
    #expect(store.snapshot(for: .countdown).time == 86_399)
    #expect(!store.needsTicks)
}
