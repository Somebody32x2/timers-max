import CoreTransferable
import Foundation
import SwiftData
import TimerKit
import UniformTypeIdentifiers

/// Reads and merges backups against the SwiftData store.
enum BackupStore {
    static func snapshot(of context: ModelContext) throws -> BackupFile {
        let boards = try context.fetch(FetchDescriptor<TimerBoard>(sortBy: [SortDescriptor(\.sortIndex)]))
        let items = try context.fetch(FetchDescriptor<TimerItem>(sortBy: [SortDescriptor(\.sortIndex)]))
        let events = try context.fetch(FetchDescriptor<LogEntry>(sortBy: [SortDescriptor(\.date)]))
        let runs = try context.fetch(FetchDescriptor<RunRecord>(sortBy: [SortDescriptor(\.startedAt)]))
        return BackupFile(
            boards: boards.map { BackupFile.Board(id: $0.id, name: $0.name, symbol: $0.symbol, sortIndex: $0.sortIndex) },
            timers: try items.map { item in
                // Never export a placeholder, or "no schedule", for data this build can't read.
                guard let definition = try? item.decodedDefinition(),
                      item.scheduleData == nil || item.schedule != nil
                else { throw BackupError.unreadableTimer(item.name) }
                return BackupFile.Timer(definition: definition, boardID: item.board?.id, sortIndex: item.sortIndex,
                                        isArchived: item.isArchived, createdAt: item.createdAt, schedule: item.schedule)
            },
            events: events.map(\.event),
            runs: runs.map {
                BackupFile.Run(id: $0.id, timerID: $0.timerID, timerName: $0.timerName, colorHex: $0.colorHex,
                               symbol: $0.symbol, startedAt: $0.startedAt, endedAt: $0.endedAt,
                               activeDuration: $0.activeDuration, overtime: $0.overtime, completed: $0.completed,
                               laps: $0.laps)
            }
        )
    }

    /// Merges `file` into the store in one save; rolls back if that fails.
    @MainActor
    static func apply(_ file: BackupFile, service: TimerService) throws {
        service.save()
        let context = service.context
        let plan = BackupPlan(importing: file, into: try snapshot(of: context))
        guard !plan.isEmpty else { return }

        var boards = Dictionary(try context.fetch(FetchDescriptor<TimerBoard>()).map { ($0.id, $0) },
                                uniquingKeysWith: { a, _ in a })
        for board in plan.changedBoards {
            boards[board.id]?.name = board.name
            boards[board.id]?.symbol = board.symbol
            boards[board.id]?.sortIndex = board.sortIndex
        }
        for board in plan.newBoards {
            let model = TimerBoard(id: board.id, name: board.name, symbol: board.symbol, sortIndex: board.sortIndex)
            context.insert(model)
            boards[board.id] = model
        }

        let items = Dictionary(try context.fetch(FetchDescriptor<TimerItem>()).map { ($0.id, $0) },
                               uniquingKeysWith: { a, _ in a })
        for timer in plan.changedTimers {
            guard let item = items[timer.definition.id] else { continue }
            // A running timer keeps running; it is not archived under the user's feet.
            if !item.isActive { item.isArchived = timer.isArchived }
            item.board = timer.boardID.flatMap { boards[$0] }
            item.sortIndex = timer.sortIndex
            item.definition = timer.definition
        }
        var added: [UUID: TimerItem] = [:]
        for timer in plan.newTimers {
            let item = TimerItem(definition: timer.definition, board: timer.boardID.flatMap { boards[$0] },
                                 sortIndex: timer.sortIndex)
            item.isArchived = timer.isArchived
            item.createdAt = timer.createdAt
            context.insert(item)
            added[item.id] = item
        }

        for event in plan.newEvents { context.insert(LogEntry(event)) }
        for run in plan.newRuns {
            let summary = RunSummary(id: run.id, timerID: run.timerID, timerName: run.timerName,
                                     startedAt: run.startedAt, endedAt: run.endedAt,
                                     activeDuration: run.activeDuration, overtime: run.overtime,
                                     completed: run.completed)
            let record = RunRecord(summary, colorHex: run.colorHex, symbol: run.symbol)
            record.laps = run.laps
            context.insert(record)
        }

        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        // Reschedules alerts of replaced timers and refreshes widgets.
        for timer in plan.changedTimers {
            if let item = items[timer.definition.id] {
                service.update(item, definition: timer.definition)
                service.setSchedule(timer.schedule, for: item)
            }
        }
        // Set only now: an imported schedule counts from this moment, so nothing
        // that was due before the import starts.
        for timer in plan.newTimers {
            if let item = added[timer.definition.id] { service.setSchedule(timer.schedule, for: item) }
        }
        service.reloadWidgets()
        service.onTimersListChanged?()
        // `update` and `setSchedule` save through the service, which only records a failure.
        guard service.save() else { throw CocoaError(.fileWriteUnknown) }
    }
}

/// The whole backup as a shareable file, produced when the share sheet asks.
struct BackupExport: Transferable {
    let container: ModelContainer

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { export in
            let data = try BackupCodec.encode(BackupStore.snapshot(of: ModelContext(export.container)))
            let folder = FileManager.default.temporaryDirectory
                .appending(path: "Backup-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: "Timers-backup.json", directoryHint: .notDirectory)
            try data.write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}
