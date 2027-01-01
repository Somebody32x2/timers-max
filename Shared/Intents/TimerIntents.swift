import AppIntents
import Foundation
import TimerKit

/// The timer a command acts on: the chosen one, else the only one it fits, else the one picked
/// when Siri asks.
@MainActor
private func target(
    for action: TimerCommands.Action,
    _ parameter: IntentParameter<TimerEntity?>,
    in commands: TimerCommands
) async throws -> TimerCommands.Target {
    if let entity = parameter.wrappedValue { return try commands.target(entity.id) }
    if let only = try commands.onlyTarget(for: action) { return only }
    let choice = try await parameter.requestDisambiguation(
        among: commands.targets(for: action).map { TimerEntity(target: $0) },
        dialog: "Which timer?"
    )
    // One may have reached zero while Siri was asking.
    await commands.refresh()
    return try commands.target(choice.id)
}

// MARK: - Timer actions

/// Starts a timer; one that already runs keeps its progress.
struct StartTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Timer"
    static let description: IntentDescription? = IntentDescription("Starts one of your timers.")
    static var parameterSummary: some ParameterSummary { Summary("Start \(\.$timer)") }

    @Parameter(title: "Timer")
    var timer: TimerEntity

    init() {}

    init(timer: TimerEntity) {
        self.timer = timer
    }

    init(timerID: UUID) {
        self.timer = TimerEntity(id: timerID, name: "", symbol: "timer")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let commands = try await TimerCommands()
        let sentence = try await commands.start(commands.target(timer.id))
        return .result(dialog: "\(sentence)")
    }
}

/// Pauses a running timer.
struct PauseTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause Timer"
    static let description: IntentDescription? = IntentDescription("Pauses a running timer.")
    static var parameterSummary: some ParameterSummary {
        When(\.$timer, .hasAnyValue) {
            Summary("Pause \(\.$timer)")
        } otherwise: {
            Summary("Pause the running timer") { \.$timer }
        }
    }

    @Parameter(title: "Timer")
    var timer: TimerEntity?

    init() {}

    init(timer: TimerEntity) {
        self.timer = timer
    }

    init(timerID: UUID) {
        self.timer = TimerEntity(id: timerID, name: "", symbol: "timer")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let commands = try await TimerCommands()
        let sentence = try await commands.pause(target(for: .pause, $timer, in: commands))
        return .result(dialog: "\(sentence)")
    }
}

/// Resumes a paused timer.
struct ResumeTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Resume Timer"
    static let description: IntentDescription? = IntentDescription("Resumes a paused timer.")
    static var parameterSummary: some ParameterSummary {
        When(\.$timer, .hasAnyValue) {
            Summary("Resume \(\.$timer)")
        } otherwise: {
            Summary("Resume the paused timer") { \.$timer }
        }
    }

    @Parameter(title: "Timer")
    var timer: TimerEntity?

    init() {}

    init(timer: TimerEntity) {
        self.timer = timer
    }

    init(timerID: UUID) {
        self.timer = TimerEntity(id: timerID, name: "", symbol: "timer")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let commands = try await TimerCommands()
        let sentence = try await commands.resume(target(for: .resume, $timer, in: commands))
        return .result(dialog: "\(sentence)")
    }
}

/// Stops a running timer.
struct StopTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Timer"
    static let description: IntentDescription? = IntentDescription("Stops a running timer.")
    static var parameterSummary: some ParameterSummary {
        When(\.$timer, .hasAnyValue) {
            Summary("Stop \(\.$timer)")
        } otherwise: {
            Summary("Stop the running timer") { \.$timer }
        }
    }

    @Parameter(title: "Timer")
    var timer: TimerEntity?

    init() {}

    init(timer: TimerEntity) {
        self.timer = timer
    }

    init(timerID: UUID) {
        self.timer = TimerEntity(id: timerID, name: "", symbol: "timer")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let commands = try await TimerCommands()
        let sentence = try await commands.stop(target(for: .stop, $timer, in: commands))
        return .result(dialog: "\(sentence)")
    }
}

/// Records a lap on a running stopwatch.
struct LapTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Lap Stopwatch"
    static let description: IntentDescription? = IntentDescription("Records a lap on a running stopwatch.")
    static var parameterSummary: some ParameterSummary {
        When(\.$timer, .hasAnyValue) {
            Summary("Lap \(\.$timer)")
        } otherwise: {
            Summary("Lap the running stopwatch") { \.$timer }
        }
    }

    @Parameter(title: "Timer")
    var timer: TimerEntity?

    init() {}

    init(timer: TimerEntity) {
        self.timer = timer
    }

    init(timerID: UUID) {
        self.timer = TimerEntity(id: timerID, name: "", symbol: "timer")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let commands = try await TimerCommands()
        let sentence = try await commands.lap(target(for: .lap, $timer, in: commands))
        return .result(dialog: "\(sentence)")
    }
}

/// Adds time to a running countdown (the "+N" quick-add buttons).
struct AddTimeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add Time to Timer"
    static let description: IntentDescription? = IntentDescription("Adds time to a running timer.")
    static var parameterSummary: some ParameterSummary {
        When(\.$timer, .hasAnyValue) {
            Summary("Add \(\.$seconds) seconds to \(\.$timer)")
        } otherwise: {
            Summary("Add \(\.$seconds) seconds to the running timer") { \.$timer }
        }
    }

    @Parameter(title: "Timer")
    var timer: TimerEntity?

    @Parameter(title: "Seconds", default: 60, inclusiveRange: (1, 86_400))
    var seconds: Int

    init() {}

    init(timer: TimerEntity, seconds: Int) {
        self.timer = timer
        self.seconds = seconds
    }

    init(timerID: UUID, seconds: Int) {
        self.timer = TimerEntity(id: timerID, name: "", symbol: "timer")
        self.seconds = seconds
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let commands = try await TimerCommands()
        let sentence = try await commands.addTime(TimeInterval(seconds), to: target(for: .addTime, $timer, in: commands))
        return .result(dialog: "\(sentence)")
    }
}

/// Creates a timer from a built-in preset and starts it.
struct StartPresetIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Preset"
    static let description: IntentDescription? = IntentDescription("Starts a timer from the presets library.")
    static var parameterSummary: some ParameterSummary { Summary("Start \(\.$preset)") }

    @Parameter(title: "Preset")
    var preset: PresetEntity

    init() {}

    init(preset: PresetEntity) {
        self.preset = preset
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let commands = try await TimerCommands()
        guard let definition = preset.definition else { throw TimerCommands.Failure.presetNotFound }
        // "Stopwatch" also means going on with a paused one.
        let sentence = if definition.kind == .stopwatch {
            try await commands.startStopwatch().sentence
        } else {
            await commands.startPreset(definition).sentence
        }
        return .result(dialog: "\(sentence)")
    }
}

/// Starts a stopwatch, or goes on with a paused one.
struct StartStopwatchIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Stopwatch"
    static let description: IntentDescription? = IntentDescription("Starts a stopwatch, or continues a paused one.")

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let commands = try await TimerCommands()
        let sentence = try await commands.startStopwatch().sentence
        return .result(dialog: "\(sentence)")
    }
}

// MARK: - Queries

/// Speaks and returns how much time a timer has left, or every running one.
struct GetRemainingTimeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Get Remaining Time"
    static let description: IntentDescription? = IntentDescription(
        "Tells you how much time a timer has left, or how far it is over."
    )
    static var parameterSummary: some ParameterSummary {
        When(\.$timer, .hasAnyValue) {
            Summary("Get remaining time of \(\.$timer)")
        } otherwise: {
            Summary("Get remaining time of all running timers") { \.$timer }
        }
    }

    @Parameter(title: "Timer")
    var timer: TimerEntity?

    init() {}

    init(timer: TimerEntity) {
        self.timer = timer
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let commands = try await TimerCommands()
        let targets: [TimerCommands.Target]
        if let timer {
            targets = [try commands.target(timer.id)]
        } else {
            targets = commands.targets(for: .timeLeft)
            guard !targets.isEmpty else { throw TimerCommands.Failure.noneRunning }
        }
        let text = commands.timeLeft(targets)
        return .result(value: text, dialog: "\(text)")
    }
}
