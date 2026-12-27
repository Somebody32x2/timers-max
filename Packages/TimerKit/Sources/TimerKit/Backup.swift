import Foundation

/// A complete backup of the user's data: one versioned JSON file.
/// Presets are built into the app, so there are none to store.
public struct BackupFile: Codable, Equatable, Sendable {
    public static let format = "timers.backup"
    /// 2 added schedules, chains and cues. An older file doesn't erase them.
    public static let version = 2

    public struct Board: Codable, Hashable, Sendable {
        public var id: UUID
        public var name: String
        public var symbol: String
        public var sortIndex: Int

        public init(id: UUID, name: String, symbol: String, sortIndex: Int) {
            self.id = id
            self.name = name
            self.symbol = symbol
            self.sortIndex = sortIndex
        }
    }

    public struct Timer: Codable, Hashable, Sendable {
        public var definition: TimerDefinition
        public var boardID: UUID?
        public var sortIndex: Int
        public var isArchived: Bool
        public var createdAt: Date
        /// Scheduled start; chains, cues and program settings are part of `definition`.
        public var schedule: StartSchedule?

        public init(definition: TimerDefinition, boardID: UUID?, sortIndex: Int, isArchived: Bool, createdAt: Date,
                    schedule: StartSchedule? = nil) {
            self.definition = definition
            self.boardID = boardID
            self.sortIndex = sortIndex
            self.isArchived = isArchived
            self.createdAt = createdAt
            self.schedule = schedule
        }

        /// Same content; the creation date is never overwritten by an import.
        func matches(_ other: Timer) -> Bool {
            definition == other.definition && boardID == other.boardID
                && sortIndex == other.sortIndex && isArchived == other.isArchived
                && Self.sameSchedule(schedule, other.schedule)
        }

        /// `handledThrough` moves with every occurrence and is not a setting. Dates lose
        /// a fraction of a millisecond in the file.
        private static func sameSchedule(_ a: StartSchedule?, _ b: StartSchedule?) -> Bool {
            func same(_ x: Date?, _ y: Date?) -> Bool {
                guard let x, let y else { return x == y }
                return abs(x.timeIntervalSince(y)) < 0.001
            }
            guard let a, let b else { return a == b }
            return a.hour == b.hour && a.minute == b.minute && a.weekdays == b.weekdays
                && same(a.pausedUntil, b.pausedUntil) && same(a.skipped, b.skipped)
        }
    }

    public struct Run: Codable, Hashable, Sendable {
        public var id: UUID
        public var timerID: UUID
        public var timerName: String
        public var colorHex: String
        public var symbol: String
        public var startedAt: Date
        public var endedAt: Date
        public var activeDuration: Double
        public var overtime: Double
        public var completed: Bool
        /// Optional, so files written before laps were backed up still decode.
        public var laps: [Lap]?

        public init(id: UUID, timerID: UUID, timerName: String, colorHex: String, symbol: String,
                    startedAt: Date, endedAt: Date, activeDuration: Double, overtime: Double, completed: Bool,
                    laps: [Lap]? = nil) {
            self.id = id
            self.timerID = timerID
            self.timerName = timerName
            self.colorHex = colorHex
            self.symbol = symbol
            self.startedAt = startedAt
            self.endedAt = endedAt
            self.activeDuration = activeDuration
            self.overtime = overtime
            self.completed = completed
            self.laps = laps
        }
    }

    public var format: String
    public var version: Int
    public var exportedAt: Date
    public var boards: [Board]
    public var timers: [Timer]
    public var events: [RunLogEvent]
    public var runs: [Run]

    public init(exportedAt: Date = .now, boards: [Board] = [], timers: [Timer] = [],
                events: [RunLogEvent] = [], runs: [Run] = []) {
        self.format = Self.format
        self.version = Self.version
        self.exportedAt = exportedAt
        self.boards = boards
        self.timers = timers
        self.events = events
        self.runs = runs
    }
}

public enum BackupError: Error, Equatable, LocalizedError {
    case damaged
    case notABackup
    case newerVersion(Int)
    /// A stored timer was written by a newer version of the app.
    case unreadableTimer(String)

    public var errorDescription: String? {
        switch self {
        case .damaged: String(localized: "This file is damaged or incomplete. Nothing was imported.")
        case .notABackup: String(localized: "This file is not a Timers backup. Nothing was imported.")
        case .unreadableTimer(let name):
            String(localized: "“\(name)” was saved by a newer version of the app. Update the app first. Nothing was changed.")
        case .newerVersion(let v):
            String(localized: "This backup uses format version \(v), made by a newer version of the app. Update the app, then import it. Nothing was imported.")
        }
    }
}

public enum BackupCodec {
    private struct Header: Decodable {
        var format: String
        var version: Int
    }

    public static func encode(_ file: BackupFile) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(file)
    }

    /// Checks the format and version before reading the body, so a newer file is
    /// reported as newer rather than damaged.
    public static func decode(_ data: Data) throws -> BackupFile {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard (try? JSONSerialization.jsonObject(with: data)) != nil else { throw BackupError.damaged }
        guard let header = try? decoder.decode(Header.self, from: data),
              header.format == BackupFile.format else { throw BackupError.notABackup }
        guard header.version <= BackupFile.version else { throw BackupError.newerVersion(header.version) }
        guard header.version >= 1,
              let file = try? decoder.decode(BackupFile.self, from: data),
              unique(file.boards.map(\.id)), unique(file.timers.map(\.definition.id)),
              unique(file.events.map(\.id)), unique(file.runs.map(\.id)),
              file.timers.allSatisfy(importable), file.events.allSatisfy(importable), file.runs.allSatisfy(importable)
        else { throw BackupError.damaged }
        return file
    }

    private static func unique(_ ids: [UUID]) -> Bool { Set(ids).count == ids.count }

    private static func importable(_ timer: BackupFile.Timer) -> Bool {
        guard timer.definition.hasImportableValues, ImportLimits.isDate(timer.createdAt) else { return false }
        guard let schedule = timer.schedule else { return true }
        return (0...23).contains(schedule.hour) && (0...59).contains(schedule.minute)
            && schedule.weekdays.allSatisfy({ (1...7).contains($0) })
            && [schedule.pausedUntil, schedule.skipped, schedule.handledThrough].allSatisfy { $0.map(ImportLimits.isDate) ?? true }
    }

    private static func importable(_ event: RunLogEvent) -> Bool {
        ImportLimits.isDate(event.date) && ImportLimits.isHistoryValue(event.elapsed)
            && ImportLimits.isHistoryValue(event.overtime ?? 0)
    }

    private static func importable(_ run: BackupFile.Run) -> Bool {
        ImportLimits.isDate(run.startedAt) && ImportLimits.isDate(run.endedAt)
            && ImportLimits.isHistoryValue(run.activeDuration) && ImportLimits.isHistoryValue(run.overtime)
            && (run.laps ?? []).allSatisfy {
                ImportLimits.isDate($0.date) && ImportLimits.isHistoryValue($0.elapsed)
                    && ImportLimits.isHistoryValue($0.split)
            }
    }
}

/// What importing a backup would change. Boards and timers are merged by id
/// (the file wins); history entries are immutable, so known ids are skipped.
/// Nothing is ever deleted.
public struct BackupPlan: Equatable, Sendable {
    public var newBoards: [BackupFile.Board] = []
    public var changedBoards: [BackupFile.Board] = []
    public var newTimers: [BackupFile.Timer] = []
    public var changedTimers: [BackupFile.Timer] = []
    public var newEvents: [RunLogEvent] = []
    public var newRuns: [BackupFile.Run] = []

    public var isEmpty: Bool {
        newBoards.isEmpty && changedBoards.isEmpty && newTimers.isEmpty && changedTimers.isEmpty
            && newEvents.isEmpty && newRuns.isEmpty
    }

    /// `existing` is a backup of what is in the store now.
    public init(importing file: BackupFile, into existing: BackupFile) {
        let boards = Dictionary(existing.boards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for board in file.boards {
            if let old = boards[board.id] {
                if old != board { changedBoards.append(board) }
            } else {
                newBoards.append(board)
            }
        }
        let timers = Dictionary(existing.timers.map { ($0.definition.id, $0) }, uniquingKeysWith: { a, _ in a })
        for var timer in file.timers {
            if let old = timers[timer.definition.id] {
                if file.version < 2 {
                    timer.schedule = old.schedule
                    timer.definition.chain = old.definition.chain
                    timer.definition.alerts.cues = old.definition.alerts.cues
                }
                if !old.matches(timer) { changedTimers.append(timer) }
            } else {
                newTimers.append(timer)
            }
        }
        let eventIDs = Set(existing.events.map(\.id))
        newEvents = file.events.filter { !eventIDs.contains($0.id) }
        let runIDs = Set(existing.runs.map(\.id))
        newRuns = file.runs.filter { !runIDs.contains($0.id) }
    }
}
