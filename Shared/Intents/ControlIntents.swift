import AppIntents
import Foundation
import TimerKit

/// The switch of the timer control: on starts or resumes the timer, off stops it.
struct SetTimerRunningIntent: SetValueIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Start or Stop Timer"
    static let isDiscoverable = false

    @Parameter(title: "Timer")
    var timer: TimerEntity?

    @Parameter(title: "Running")
    var value: Bool

    init() {}

    init(timer: TimerEntity?) {
        self.timer = timer
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let timer else { throw TimerCommands.Failure.timerNotFound }
        let commands = try await TimerCommands()
        let target = try commands.target(timer.id)
        if value {
            _ = try await commands.start(target)
        } else if let run = target.run, !run.isEnded || run.endReason == .finished {
            _ = try await commands.stop(target)
        }
        return .result()
    }
}

/// The switch of the stopwatch control: on starts or resumes a stopwatch, off pauses it.
struct SetStopwatchRunningIntent: SetValueIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Start or Pause Stopwatch"
    static let isDiscoverable = false

    @Parameter(title: "Running")
    var value: Bool

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        let commands = try await TimerCommands()
        if value {
            _ = try await commands.startStopwatch()
        } else {
            try await commands.pauseStopwatches()
        }
        return .result()
    }
}
