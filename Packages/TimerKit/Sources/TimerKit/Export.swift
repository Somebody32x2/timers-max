import Foundation

/// History export (CSV and JSON). The formats are stable and documented in README.
public enum LogExporter {
    public static let csvHeader = "date,timer,event,elapsed_seconds,overtime_seconds,detail,run_id,timer_id"

    /// RFC 4180 CSV, ISO 8601 UTC dates, events sorted by date.
    public static func csv(_ events: [RunLogEvent]) -> String {
        let iso = ISO8601DateFormatter()
        var lines = [csvHeader]
        for e in events.sorted(by: { $0.date < $1.date }) {
            lines.append([
                iso.string(from: e.date),
                escape(neutralize(e.timerName)),
                e.kind.rawValue,
                format(e.elapsed),
                e.overtime.map(format) ?? "",
                escape(neutralize(e.detail ?? "")),
                e.runID.uuidString,
                e.timerID.uuidString,
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    public struct JSONFile: Codable, Sendable {
        public var format: String
        public var version: Int
        public var exportedAt: Date
        public var events: [RunLogEvent]
    }

    public static func json(_ events: [RunLogEvent], exportedAt: Date = .now) throws -> Data {
        let file = JSONFile(format: "timers.history", version: 1, exportedAt: exportedAt,
                            events: events.sorted { $0.date < $1.date })
        return try encoder.encode(file)
    }

    public static func decodeJSON(_ data: Data) throws -> JSONFile {
        try decoder.decode(JSONFile.self, from: data)
    }

    public static let lapsCSVHeader = "Lap,Name,Split,Total,Difference to best,Note"

    /// Laps with a summary block after a blank line; times in seconds.
    public static func lapsCSV(_ stats: LapStats, timerName: String) -> String {
        var lines = [lapsCSVHeader]
        for lap in lapRows(stats) {
            lines.append([
                lap.isUnfinished ? "\(lap.lap) (unfinished)" : String(lap.lap),
                escape(neutralize(lap.name ?? "")),
                formatLap(lap.split),
                formatLap(lap.total),
                lap.differenceToBest.map(formatLap) ?? "",
                escape(neutralize(lap.note ?? "")),
            ].joined(separator: ","))
        }
        lines += [
            "",
            "Timer,\(escape(neutralize(timerName)))",
            "Count,\(stats.count)",
            "Best,\(stats.best.map { formatLap($0.split) } ?? "")",
            "Slowest,\(stats.slowest.map { formatLap($0.split) } ?? "")",
            "Mean,\(stats.mean.map(formatLap) ?? "")",
            "Median,\(stats.median.map(formatLap) ?? "")",
            "Std dev,\(stats.standardDeviation.map(formatLap) ?? "")",
            "Consistency,\(stats.consistency.map(formatLap) ?? "")",
        ]
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    public struct LapsFile: Codable, Sendable {
        public struct Row: Codable, Sendable {
            public var lap: Int
            public var name: String?
            public var split: TimeInterval
            public var total: TimeInterval
            /// Nil for an unfinished lap that is left out of the statistics.
            public var differenceToBest: TimeInterval?
            public var note: String?
            public var isUnfinished: Bool
        }

        public struct Summary: Codable, Sendable {
            public var count: Int
            public var best: TimeInterval?
            public var slowest: TimeInterval?
            public var mean: TimeInterval?
            public var median: TimeInterval?
            public var standardDeviation: TimeInterval?
            public var consistency: Double?
        }

        public var format: String
        public var version: Int
        public var timer: String
        public var laps: [Row]
        public var summary: Summary
    }

    public static func lapsJSON(_ stats: LapStats, timerName: String) throws -> Data {
        let summary = LapsFile.Summary(
            count: stats.count, best: stats.best?.split, slowest: stats.slowest?.split, mean: stats.mean,
            median: stats.median, standardDeviation: stats.standardDeviation, consistency: stats.consistency
        )
        return try encoder.encode(LapsFile(format: "timers.laps", version: 1, timer: timerName,
                                           laps: lapRows(stats), summary: summary))
    }

    private static func lapRows(_ stats: LapStats) -> [LapsFile.Row] {
        let countsUnfinished = stats.counted.last?.isUnfinished == true
        return stats.entries.map { entry in
            LapsFile.Row(
                lap: entry.index, name: entry.name, split: entry.split, total: entry.elapsed,
                differenceToBest: entry.isUnfinished && !countsUnfinished ? nil : stats.difference(of: entry.index, to: .best),
                note: entry.note, isUnfinished: entry.isUnfinished
            )
        }
    }

    /// Hundredths: laps are compared more finely than history events.
    private static func formatLap(_ value: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// Spreadsheets run a cell that starts with one of these as a formula; a
    /// leading apostrophe makes it plain text.
    static func neutralize(_ field: String) -> String {
        guard let first = field.unicodeScalars.first, "=+-@\t\r\n＝＋－＠".unicodeScalars.contains(first) else { return field }
        return "'" + field
    }

    static func escape(_ field: String) -> String {
        guard field.unicodeScalars.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func format(_ seconds: TimeInterval) -> String {
        String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), seconds)
    }
}

/// Import/export of timer and program definitions.
public enum DefinitionCodec {
    public static let format = "timers.definitions"
    public static let version = 1

    public struct File: Codable, Sendable {
        public var format: String
        public var version: Int
        public var timers: [TimerDefinition]
    }

    public enum ImportError: Error, Equatable {
        case wrongFormat(String)
        case unsupportedVersion(Int)
        /// A timer holds a number the app can't run with.
        case invalidTimer(String)
    }

    public static func encode(_ timers: [TimerDefinition]) throws -> Data {
        try LogExporter.encoder.encode(File(format: format, version: version, timers: timers))
    }

    /// Decodes a definitions file. Imported timers get fresh ids so they never
    /// collide with existing ones; chains between them follow the new ids, and links to
    /// timers that are not in the file are dropped.
    public static func decode(_ data: Data, freshIDs: Bool = true) throws -> [TimerDefinition] {
        let file = try LogExporter.decoder.decode(File.self, from: data)
        guard file.format == format else { throw ImportError.wrongFormat(file.format) }
        guard file.version <= version else { throw ImportError.unsupportedVersion(file.version) }
        if let bad = file.timers.first(where: { !$0.hasImportableValues }) { throw ImportError.invalidTimer(bad.name) }
        guard freshIDs else { return file.timers }
        var renamed: [UUID: UUID] = [:]
        var timers = file.timers.map { timer in
            var copy = timer
            copy.id = UUID()
            if renamed[timer.id] == nil { renamed[timer.id] = copy.id }
            return copy
        }
        for index in timers.indices {
            guard let next = timers[index].chain?.nextID else { continue }
            if let new = renamed[next] { timers[index].chain?.nextID = new } else { timers[index].chain = nil }
        }
        return timers
    }
}
