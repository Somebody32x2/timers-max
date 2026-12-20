import Foundation
import SwiftData
import TimerKit

/// A named board (group) of timers.
@Model
final class TimerBoard {
    var id: UUID = UUID()
    var name: String = "Timers"
    var symbol: String = "square.grid.2x2"
    var sortIndex: Int = 0
    @Relationship(deleteRule: .nullify, inverse: \TimerItem.board)
    var items: [TimerItem] = []

    init(id: UUID = UUID(), name: String, symbol: String = "square.grid.2x2", sortIndex: Int = 0) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.sortIndex = sortIndex
    }
}

/// A timer on a board: its definition plus the current run, both stored as
/// TimerKit Codable blobs. All timing is derived from the run's absolute dates.
@Model
final class TimerItem {
    var id: UUID = UUID()
    /// Denormalized from the definition for search, sorting and intents.
    var name: String = ""
    var definitionData: Data = Data()
    var runData: Data?
    var board: TimerBoard?
    var sortIndex: Int = 0
    var isArchived: Bool = false
    var createdAt: Date = Date.now
    /// Number of `run.events` already copied into `LogEntry` rows.
    var persistedEventCount: Int = 0

    init(definition: TimerDefinition, board: TimerBoard?, sortIndex: Int) {
        self.id = definition.id
        self.name = definition.name
        self.definitionData = (try? JSONEncoder().encode(definition)) ?? Data()
        self.board = board
        self.sortIndex = sortIndex
    }

    var definition: TimerDefinition {
        get {
            (try? JSONDecoder().decode(TimerDefinition.self, from: definitionData))
                ?? TimerDefinition(id: id, name: name, kind: .countdown(60))
        }
        set {
            var value = newValue
            value.id = id
            name = value.name
            definitionData = (try? JSONEncoder().encode(value)) ?? definitionData
        }
    }

    var run: TimerRun? {
        get { runData.flatMap { try? JSONDecoder().decode(TimerRun.self, from: $0) } }
        set { runData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    /// Running or paused (not ended).
    var isActive: Bool { run.map { !$0.isEnded } ?? false }
}

/// One persisted log event (mirror of `RunLogEvent`) for history queries.
@Model
final class LogEntry {
    var id: UUID = UUID()
    var runID: UUID = UUID()
    var timerID: UUID = UUID()
    var timerName: String = ""
    var kindRaw: String = RunLogEvent.Kind.start.rawValue
    var date: Date = Date.now
    var elapsed: Double = 0
    var overtime: Double?
    var detail: String?

    init(_ event: RunLogEvent) {
        id = event.id
        runID = event.runID
        timerID = event.timerID
        timerName = event.timerName
        kindRaw = event.kind.rawValue
        date = event.date
        elapsed = event.elapsed
        overtime = event.overtime
        detail = event.detail
    }

    var kind: RunLogEvent.Kind { RunLogEvent.Kind(rawValue: kindRaw) ?? .start }

    var event: RunLogEvent {
        RunLogEvent(id: id, runID: runID, timerID: timerID, timerName: timerName, kind: kind,
                    date: date, elapsed: elapsed, detail: detail, overtime: overtime)
    }
}

/// Summary of an ended run, for history and statistics.
@Model
final class RunRecord {
    var id: UUID = UUID()
    var timerID: UUID = UUID()
    var timerName: String = ""
    var colorHex: String = "#FF8A00"
    var symbol: String = "timer"
    var startedAt: Date = Date.now
    var endedAt: Date = Date.now
    var activeDuration: Double = 0
    var overtime: Double = 0
    var completed: Bool = true

    init(_ summary: RunSummary, colorHex: String, symbol: String) {
        id = summary.id
        timerID = summary.timerID
        timerName = summary.timerName
        startedAt = summary.startedAt
        endedAt = summary.endedAt
        activeDuration = summary.activeDuration
        overtime = summary.overtime
        completed = summary.completed
        self.colorHex = colorHex
        self.symbol = symbol
    }

    var summary: RunSummary {
        RunSummary(id: id, timerID: timerID, timerName: timerName, startedAt: startedAt, endedAt: endedAt,
                   activeDuration: activeDuration, overtime: overtime, completed: completed)
    }
}

enum TimersSchema {
    static let models: [any PersistentModel.Type] = [TimerBoard.self, TimerItem.self, LogEntry.self, RunRecord.self]

    static func makeContainer(inMemory: Bool = AppGroup.isUITesting) -> ModelContainer {
        let schema = Schema(models)
        let config = inMemory
            ? ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            : ModelConfiguration(schema: schema, url: AppGroup.containerURL.appending(path: "Timers.store"))
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            fatalError("Could not open the Timers store: \(error)")
        }
    }
}
