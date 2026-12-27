import AppIntents
import Foundation
import TimerKit

/// Errors surfaced to Siri / Shortcuts.
enum TimerIntentError: Error, CustomLocalizedStringResourceConvertible {
    case timerNotFound
    case presetNotFound
    case storeUnavailable

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .timerNotFound: "That timer no longer exists."
        case .presetNotFound: "That preset no longer exists."
        case .storeUnavailable: "Your timers could not be opened. Open the app for details."
        }
    }
}

/// Shared lookup for the timer intents. Always brings runs up to date first so
/// actions apply to the real current state (e.g. a timer that finished while
/// the app was suspended).
@MainActor
enum TimerIntentSupport {
    static func item(for entity: TimerEntity) async throws -> TimerItem {
        let service = TimerService.shared
        guard service.storeError == nil else { throw TimerIntentError.storeUnavailable }
        service.refresh()
        // What the refresh found (a finish) must reach the system even if the intent stops here.
        await service.settle()
        guard let item = service.item(id: entity.id) else { throw TimerIntentError.timerNotFound }
        return item
    }

    /// Spoken status: "Tea: 3 minutes 12 seconds left", "Tea is 2 minutes over", …
    static func statusText(for item: TimerItem, at now: Date = .now) -> String {
        let name = item.name
        guard let run = item.run, !run.isEnded else {
            return String(localized: "\(name) is not running")
        }
        let snap = run.snapshot(at: now)
        if run.isPaused {
            if snap.isOvertime {
                return String(localized: "\(name) is paused, \(TimeFormat.spoken(snap.overtime)) over")
            }
            if let remaining = snap.remaining {
                return String(localized: "\(name) is paused with \(TimeFormat.spoken(remaining)) left")
            }
            return String(localized: "\(name) is paused at \(TimeFormat.spoken(snap.elapsed))")
        }
        switch snap.position {
        case .countIn(let remaining):
            return String(localized: "\(name) starts in \(TimeFormat.spoken(remaining.rounded(.up)))")
        case .overtime(let over):
            return String(localized: "\(name) is \(TimeFormat.spoken(over)) over")
        case .stopwatch(let elapsed):
            return String(localized: "\(name): \(TimeFormat.spoken(elapsed)) elapsed")
        case .finished:
            return String(localized: "\(name) has finished")
        case .running(let segment, _, _):
            if snap.isProgram, let segmentLeft = snap.segmentRemaining {
                let segmentName = segment.segment.name
                if let total = snap.remaining {
                    return String(localized: "\(name): \(segmentName), \(TimeFormat.spoken(segmentLeft)) left, \(TimeFormat.spoken(total)) in total")
                }
                return String(localized: "\(name): \(segmentName), \(TimeFormat.spoken(segmentLeft)) left")
            }
            return String(localized: "\(name): \(TimeFormat.spoken(snap.remaining ?? 0)) left")
        }
    }
}

// MARK: - Timer actions

/// Starts (or restarts) a timer.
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
        let item = try await TimerIntentSupport.item(for: timer)
        TimerService.shared.start(item)
        await TimerService.shared.settle()
        return .result(dialog: "Started \(item.name)")
    }
}

/// Pauses a running timer.
struct PauseTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause Timer"
    static let description: IntentDescription? = IntentDescription("Pauses a running timer.")
    static var parameterSummary: some ParameterSummary { Summary("Pause \(\.$timer)") }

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
        let item = try await TimerIntentSupport.item(for: timer)
        guard let run = item.run, !run.isEnded else {
            return .result(dialog: "\(item.name) is not running")
        }
        guard run.canPause else {
            return .result(dialog: "\(item.name) can't be paused")
        }
        guard !run.isPaused else {
            return .result(dialog: "\(item.name) is already paused")
        }
        TimerService.shared.pause(item)
        await TimerService.shared.settle()
        return .result(dialog: "Paused \(item.name)")
    }
}

/// Resumes a paused timer.
struct ResumeTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Resume Timer"
    static let description: IntentDescription? = IntentDescription("Resumes a paused timer.")
    static var parameterSummary: some ParameterSummary { Summary("Resume \(\.$timer)") }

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
        let item = try await TimerIntentSupport.item(for: timer)
        guard let run = item.run, !run.isEnded else {
            return .result(dialog: "\(item.name) is not running")
        }
        guard run.isPaused else {
            return .result(dialog: "\(item.name) is already running")
        }
        TimerService.shared.resume(item)
        await TimerService.shared.settle()
        return .result(dialog: "Resumed \(item.name)")
    }
}

/// Stops a running timer.
struct StopTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Timer"
    static let description: IntentDescription? = IntentDescription("Stops a running timer.")
    static var parameterSummary: some ParameterSummary { Summary("Stop \(\.$timer)") }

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
        let item = try await TimerIntentSupport.item(for: timer)
        if item.isActive {
            TimerService.shared.stop(item)
        } else if item.run?.endReason == .finished {
            // It reached zero and may still be ringing: clearing the run silences it.
            TimerService.shared.reset(item)
        } else {
            return .result(dialog: "\(item.name) is not running")
        }
        await TimerService.shared.settle()
        return .result(dialog: "Stopped \(item.name)")
    }
}

/// Records a lap on a running stopwatch.
struct LapTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Lap Stopwatch"
    static let description: IntentDescription? = IntentDescription("Records a lap on a running stopwatch.")
    static var parameterSummary: some ParameterSummary { Summary("Lap \(\.$timer)") }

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
        let item = try await TimerIntentSupport.item(for: timer)
        guard let run = item.run, !run.isEnded else {
            return .result(dialog: "\(item.name) is not running")
        }
        guard case .stopwatch = run.definition.kind else {
            return .result(dialog: "\(item.name) is not a stopwatch")
        }
        guard !run.isPaused else {
            return .result(dialog: "\(item.name) is paused")
        }
        TimerService.shared.lap(item)
        await TimerService.shared.settle()
        guard let lap = item.run?.laps.last else { return .result(dialog: "Recorded a lap") }
        return .result(dialog: "Lap \(lap.index): \(TimeFormat.clock(lap.split, fractional: true))")
    }
}

/// Adds time to a running countdown (the "+N" quick-add buttons).
struct AddTimeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add Time to Timer"
    static let description: IntentDescription? = IntentDescription("Adds time to a running timer.")
    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$seconds) seconds to \(\.$timer)") }

    @Parameter(title: "Timer")
    var timer: TimerEntity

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
        let item = try await TimerIntentSupport.item(for: timer)
        guard let run = item.run else {
            return .result(dialog: "\(item.name) is not running")
        }
        if case .stopwatch = run.definition.kind {
            return .result(dialog: "Can't add time to a stopwatch")
        }
        // Also a run that just reached zero: adding time snoozes it.
        guard run.canAddTime else {
            return .result(dialog: "\(item.name) is not running")
        }
        let amount = TimeInterval(min(max(seconds, 1), 86_400))
        TimerService.shared.addTime(item, seconds: amount)
        await TimerService.shared.settle()
        return .result(dialog: "Added \(TimeFormat.spoken(amount)) to \(item.name)")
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
        guard let definition = preset.definition else { throw TimerIntentError.presetNotFound }
        let service = TimerService.shared
        guard service.storeError == nil else { throw TimerIntentError.storeUnavailable }
        service.refresh()
        let item = service.startPreset(definition)
        await service.settle()
        return .result(dialog: "Started \(item.name)")
    }
}

// MARK: - Queries

/// Speaks and returns how much time a timer has left.
struct GetRemainingTimeIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Remaining Time"
    static let description: IntentDescription? = IntentDescription(
        "Tells you how much time a timer has left, or how far it is over."
    )
    static var parameterSummary: some ParameterSummary { Summary("Get remaining time of \(\.$timer)") }

    @Parameter(title: "Timer")
    var timer: TimerEntity

    init() {}

    init(timer: TimerEntity) {
        self.timer = timer
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let item = try await TimerIntentSupport.item(for: timer)
        let text = TimerIntentSupport.statusText(for: item)
        return .result(value: text, dialog: "\(text)")
    }
}
