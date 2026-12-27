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
    /// Encoded `StartSchedule`.
    var scheduleData: Data?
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
            (try? decodedDefinition()) ?? TimerDefinition(id: id, name: name, kind: .countdown(60))
        }
        set {
            // Never replace data this build can't read (written by a newer one) with the placeholder.
            guard isReadable else { return }
            var value = newValue
            value.id = id
            name = value.name
            definitionData = (try? JSONEncoder().encode(value)) ?? definitionData
        }
    }

    func decodedDefinition() throws -> TimerDefinition {
        try JSONDecoder().decode(TimerDefinition.self, from: definitionData)
    }

    var isReadable: Bool { (try? decodedDefinition()) != nil }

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
    /// JSON of the run's `[Lap]`; nil for runs without laps or saved before laps were stored.
    var lapsData: Data?

    var laps: [Lap]? {
        get { lapsData.flatMap { try? JSONDecoder().decode([Lap].self, from: $0) } }
        set { lapsData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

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

    static var storeURL: URL { AppGroup.containerURL.appending(path: "Timers.store") }

    /// Only the app writes and migrates the store; the widget extension opens it read-only.
    static func openContainer(inMemory: Bool = AppGroup.isUITesting) throws -> ModelContainer {
        let schema = Schema(models)
        let config = inMemory
            ? ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            : ModelConfiguration(schema: schema, url: storeURL, allowsSave: !AppGroup.isExtension)
        return try ModelContainer(for: schema, configurations: [config])
    }

    /// The store, or an empty stand-in plus the error. The file on disk is left untouched.
    static func openOrStandIn() -> (container: ModelContainer, error: (any Error)?) {
        do {
            return (try openContainer(), nil)
        } catch {
            guard let standIn = try? openContainer(inMemory: true) else {
                fatalError("Could not create an in-memory store: \(error)")
            }
            return (standIn, error)
        }
    }

    /// Moves an unreadable store aside (never deletes it), so the next launch starts empty.
    static func setStoreAside() throws {
        let folder = AppGroup.containerURL.appending(path: "Unreadable-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var moved: [(from: URL, to: URL)] = []
        do {
            for suffix in ["", "-wal", "-shm"] {
                let file = URL(filePath: storeURL.path(percentEncoded: false) + suffix)
                guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { continue }
                let target = folder.appending(path: file.lastPathComponent)
                try FileManager.default.moveItem(at: file, to: target)
                moved.append((file, target))
            }
        } catch {
            // The files only make sense together: put back what was moved.
            for step in moved { try? FileManager.default.moveItem(at: step.to, to: step.from) }
            throw error
        }
    }
}
