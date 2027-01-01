import AppIntents
import Foundation
import TimerKit

// Stopwatch runs as Apple's Clock stopwatches. Apple's Stop can be started again, so it pauses;
// Reset is what ends the run.

@available(iOS 27.0, *)
@AppEnum(schema: .clock.stopwatchState)
enum ClockStopwatchState: String {
    case paused
    case running

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .paused: "Paused",
        .running: "Running"
    ]
}

@available(iOS 27.0, *)
@AppEntity(schema: .clock.stopwatch)
struct ClockStopwatchEntity {
    static let defaultQuery = ClockStopwatchQuery()

    let id: UUID

    var laps: [Duration]
    var startTime: Date
    var pauseTime: Date?
    var state: ClockStopwatchState
    /// The schema has no name. An added property has to be optional.
    var name: String?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name ?? "")")
    }

    /// Nil unless the target is a running or paused stopwatch.
    @MainActor
    init?(_ target: TimerCommands.Target, now: Date = .now) {
        guard let run = target.run, !run.isEnded, run.timeline.isStopwatch else { return nil }
        let paused = run.isPaused ? run.clock.pauses.last?.start : nil
        id = target.id
        name = target.name
        laps = run.laps.map { .seconds($0.split) }
        // Pauses and the count-in are folded into the start, so the time since it is the time shown.
        startTime = (paused ?? now).addingTimeInterval(-run.snapshot(at: now).elapsed)
        pauseTime = paused
        state = run.isPaused ? .paused : .running
    }

    @MainActor
    static func find(_ id: UUID, _ commands: TimerCommands) throws -> ClockStopwatchEntity {
        guard let entity = ClockStopwatchEntity(try commands.current(id)) else {
            throw TimerCommands.Failure.noStopwatch
        }
        return entity
    }

    // The build refuses two queries of one name, nested or not.
    struct ClockStopwatchQuery: EntityStringQuery {
        @MainActor
        func entities(for identifiers: [UUID]) async throws -> [ClockStopwatchEntity] {
            let commands = try await TimerCommands()
            return identifiers.compactMap { try? ClockStopwatchEntity.find($0, commands) }
        }

        @MainActor
        func entities(matching string: String) async throws -> [ClockStopwatchEntity] {
            try await suggestedEntities().filter { $0.name?.localizedStandardContains(string) == true }
        }

        /// Running ones first.
        @MainActor
        func suggestedEntities() async throws -> [ClockStopwatchEntity] {
            let all = try await TimerCommands().targets(for: .stop).compactMap { ClockStopwatchEntity($0) }
            return all.filter { $0.state == .running } + all.filter { $0.state == .paused }
        }
    }
}

@available(iOS 27.0, *)
@AppIntent(schema: .clock.startStopwatch)
struct ClockStartStopwatchIntent: LiveActivityIntent {
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<ClockStopwatchEntity> & ProvidesDialog {
        let commands = try await TimerCommands()
        let (item, sentence) = try await commands.startStopwatch()
        return .result(value: try ClockStopwatchEntity.find(item.id, commands), dialog: "\(sentence)")
    }
}

@available(iOS 27.0, *)
@AppIntent(schema: .clock.lapStopwatch)
struct ClockLapStopwatchIntent: LiveActivityIntent {
    var stopwatch: ClockStopwatchEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let commands = try await TimerCommands()
        let sentence = try await commands.lap(commands.current(stopwatch.id))
        return .result(dialog: "\(sentence)")
    }
}

@available(iOS 27.0, *)
@AppIntent(schema: .clock.stopStopwatch)
struct ClockStopStopwatchIntent: LiveActivityIntent {
    var stopwatch: ClockStopwatchEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let commands = try await TimerCommands()
        let sentence = try await commands.pause(commands.current(stopwatch.id))
        return .result(dialog: "\(sentence)")
    }
}

@available(iOS 27.0, *)
@AppIntent(schema: .clock.resetStopwatch)
struct ClockResetStopwatchIntent: LiveActivityIntent {
    var stopwatch: ClockStopwatchEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let commands = try await TimerCommands()
        let sentence = try await commands.resetStopwatch(commands.current(stopwatch.id))
        return .result(dialog: "\(sentence)")
    }
}
