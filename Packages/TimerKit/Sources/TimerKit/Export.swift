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
                escape(e.timerName),
                e.kind.rawValue,
                format(e.elapsed),
                e.overtime.map(format) ?? "",
                escape(e.detail ?? ""),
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

    static func escape(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return field }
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
    }

    public static func encode(_ timers: [TimerDefinition]) throws -> Data {
        try LogExporter.encoder.encode(File(format: format, version: version, timers: timers))
    }

    /// Decodes a definitions file. Imported timers get fresh ids so they never
    /// collide with existing ones.
    public static func decode(_ data: Data, freshIDs: Bool = true) throws -> [TimerDefinition] {
        let file = try LogExporter.decoder.decode(File.self, from: data)
        guard file.format == format else { throw ImportError.wrongFormat(file.format) }
        guard file.version <= version else { throw ImportError.unsupportedVersion(file.version) }
        return freshIDs ? file.timers.map { var t = $0; t.id = UUID(); return t } : file.timers
    }
}
