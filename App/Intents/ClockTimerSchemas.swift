import AppIntents
import Foundation
import TimerKit

// Countdowns and interval programs as Apple's Clock timers. The intents that change something are
// `LiveActivityIntent`s so iOS runs them in the app's process.

@available(iOS 27.0, *)
@AppEnum(schema: .clock.timerState)
enum ClockTimerState: String {
    case firing
    case paused
    case running
    case undefined

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .firing: "Firing",
        .paused: "Paused",
        .running: "Running",
        .undefined: "Undefined"
    ]
}

@available(iOS 27.0, *)
@AppEntity(schema: .clock.timer)
struct ClockTimerEntity {
    static let defaultQuery = ClockTimerQuery()

    let id: UUID

    var duration: Duration
    var durationRemaining: Duration
    var state: ClockTimerState
    var label: String?
    var isSleepTimer: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(label ?? "")", subtitle: "\(TimeFormat.short(duration / .seconds(1)))")
    }

    /// Nil for stopwatches and alarms.
    @MainActor
    init?(_ target: TimerCommands.Target, _ commands: TimerCommands, now: Date = .now) {
        var run = target.run
        // A run that ended some time ago leaves an idle timer.
        if let ended = run, ended.isEnded, !commands.targets(for: .stop, now: now).contains(where: { $0.run?.id == ended.id }) {
            run = nil
        }
        guard let definition = run?.definition ?? target.item?.definition ?? target.run?.definition else { return nil }
        switch definition.kind {
        case .countdown, .program: break
        case .stopwatch, .alarm: return nil
        }
        let timeline = run?.timeline ?? Timeline.make(for: definition, defaultCountIn: CountIn(seconds: 0))
        let snapshot = run?.snapshot(at: now)
        // An endless repeat has no total: one round stands for it.
        let total = timeline.duration ?? timeline.cycleDuration
        let phase: ClockTimerState = if let run, let snapshot {
            if run.isEnded { .firing } else if run.isPaused { .paused } else if snapshot.isOvertime { .firing } else { .running }
        } else {
            .undefined
        }
        id = target.id
        duration = .seconds(total)
        durationRemaining = .seconds(snapshot.map { $0.remaining ?? $0.segmentRemaining ?? 0 } ?? total)
        state = phase
        label = target.name
        isSleepTimer = false
    }

    @MainActor
    static func find(_ id: UUID, _ commands: TimerCommands) throws -> ClockTimerEntity {
        guard let entity = ClockTimerEntity(try commands.current(id), commands) else {
            throw TimerCommands.Failure.timerNotFound
        }
        return entity
    }

    struct ClockTimerQuery: EntityStringQuery {
        @MainActor
        func entities(for identifiers: [UUID]) async throws -> [ClockTimerEntity] {
            let commands = try await TimerCommands()
            return identifiers.compactMap { try? ClockTimerEntity.find($0, commands) }
        }

        @MainActor
        func entities(matching string: String) async throws -> [ClockTimerEntity] {
            try await suggestedEntities().filter { $0.label?.localizedStandardContains(string) == true }
        }

        /// Running ones first, then those that just finished.
        @MainActor
        func suggestedEntities() async throws -> [ClockTimerEntity] {
            let commands = try await TimerCommands()
            let listed = commands.targets(for: .stop)
            return (listed.filter { $0.run?.isEnded == false } + listed.filter { $0.run?.isEnded == true })
                .compactMap { ClockTimerEntity($0, commands) }
        }
    }
}

@available(iOS 27.0, *)
@AppIntent(schema: .clock.createTimer)
struct ClockCreateTimerIntent: LiveActivityIntent {
    var duration: Duration
    var label: String?
    @Parameter(default: false)
    var isSleepTimer: Bool

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<ClockTimerEntity> & ProvidesDialog {
        guard !isSleepTimer else { throw TimerCommands.ClockFailure.sleepTimer }
        let commands = try await TimerCommands()
        let (item, sentence) = try await commands.startCountdown(duration / .seconds(1), label: label)
        return .result(value: try ClockTimerEntity.find(item.id, commands), dialog: "\(sentence)")
    }
}

@available(iOS 27.0, *)
@AppIntent(schema: .clock.updateTimer)
struct ClockUpdateTimerIntent: LiveActivityIntent {
    var timer: ClockTimerEntity
    var duration: Duration?
    var label: String?
    var isSleepTimer: Bool?

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<ClockTimerEntity> & ProvidesDialog {
        guard isSleepTimer != true else { throw TimerCommands.ClockFailure.sleepTimer }
        let commands = try await TimerCommands()
        var sentences: [String] = []
        // The name first: a timer of the other device is refused before anything changed.
        if let label, let renamed = try await commands.rename(commands.current(timer.id), to: label) {
            sentences.append(renamed)
        }
        if let duration {
            sentences.append(try await commands.setDuration(duration / .seconds(1), of: commands.current(timer.id)))
        }
        if sentences.isEmpty {
            let target = try commands.current(timer.id)
            sentences.append(TimerCommands.status(name: target.name, run: target.run))
        }
        let sentence = sentences.joined(separator: ". ")
        return .result(value: try ClockTimerEntity.find(timer.id, commands), dialog: "\(sentence)")
    }
}

@available(iOS 27.0, *)
@AppIntent(schema: .clock.pauseTimer)
struct ClockPauseTimerIntent: LiveActivityIntent {
    var timer: ClockTimerEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let commands = try await TimerCommands()
        let sentence = try await commands.pause(commands.current(timer.id))
        return .result(dialog: "\(sentence)")
    }
}

@available(iOS 27.0, *)
@AppIntent(schema: .clock.resumeTimer)
struct ClockResumeTimerIntent: LiveActivityIntent {
    var timer: ClockTimerEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let commands = try await TimerCommands()
        let sentence = try await commands.resume(commands.current(timer.id))
        return .result(dialog: "\(sentence)")
    }
}

@available(iOS 27.0, *)
@AppIntent(schema: .clock.cancelTimer)
struct ClockCancelTimerIntent: LiveActivityIntent {
    var entities: [ClockTimerEntity]

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let commands = try await TimerCommands()
        let sentence = try await commands.stopAll(entities.map(\.id))
        return .result(dialog: "\(sentence)")
    }
}
