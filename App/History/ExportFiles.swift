import CoreTransferable
import Foundation
import SwiftData
import TimerKit
import UniformTypeIdentifiers

/// A shareable export file (history CSV/JSON, timer definitions JSON).
///
/// The content is produced lazily when the share sheet asks for it: the export
/// closure opens its own `ModelContext` on the (Sendable) container, so building
/// a `ShareLink` costs nothing per render and always exports the current data.
struct ExportFile: Transferable {
    enum Content: Sendable, Equatable {
        case historyCSV
        case historyJSON
        case definitions
    }

    let content: Content
    let container: ModelContainer

    static func historyCSV(_ container: ModelContainer) -> ExportFile { ExportFile(content: .historyCSV, container: container) }
    static func historyJSON(_ container: ModelContainer) -> ExportFile { ExportFile(content: .historyJSON, container: container) }
    static func definitions(_ container: ModelContainer) -> ExportFile { ExportFile(content: .definitions, container: container) }

    var filename: String {
        switch content {
        case .historyCSV: "Timers-history.csv"
        case .historyJSON: "Timers-history.json"
        case .definitions: "Timers-definitions.json"
        }
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { try $0.temporaryFile() }
            .exportingCondition { $0.content == .historyCSV }
        FileRepresentation(exportedContentType: .json) { try $0.temporaryFile() }
            .exportingCondition { $0.content != .historyCSV }
    }

    /// The file's bytes, read from a fresh context on the calling thread.
    func data() throws -> Data {
        let context = ModelContext(container)
        switch content {
        case .historyCSV:
            return Data(LogExporter.csv(try Self.events(in: context)).utf8)
        case .historyJSON:
            return try LogExporter.json(try Self.events(in: context))
        case .definitions:
            // Definitions carry no archived flag, so importing would bring archived timers back.
            let descriptor = FetchDescriptor<TimerItem>(
                predicate: #Predicate { !$0.isArchived },
                sortBy: [SortDescriptor(\.sortIndex), SortDescriptor(\.createdAt)]
            )
            return try DefinitionCodec.encode(try context.fetch(descriptor).map { try $0.decodedDefinition() })
        }
    }

    private static func events(in context: ModelContext) throws -> [RunLogEvent] {
        try context.fetch(FetchDescriptor<LogEntry>(sortBy: [SortDescriptor(\.date)])).map(\.event)
    }

    /// Writes the file into a fresh temporary folder so the shared name is exactly `filename`.
    private func temporaryFile() throws -> SentTransferredFile {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "Export-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: filename, directoryHint: .notDirectory)
        try data().write(to: url, options: .atomic)
        return SentTransferredFile(url)
    }
}
