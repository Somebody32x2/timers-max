import Foundation
import Testing
@testable import TimerKit

@Suite struct BackupTests {
    private func sample() -> BackupFile {
        let date = Date(timeIntervalSince1970: 1_700_000_000.25)
        let board = BackupFile.Board(id: UUID(), name: "Kitchen", symbol: "fork.knife", sortIndex: 0)
        let timer = BackupFile.Timer(definition: TimerDefinition(name: "Tea", kind: .countdown(180)),
                                     boardID: board.id, sortIndex: 0, isArchived: false, createdAt: date)
        let event = RunLogEvent(runID: UUID(), timerID: timer.definition.id, timerName: "Tea",
                                kind: .start, date: date, elapsed: 0)
        return BackupFile(exportedAt: date, boards: [board], timers: [timer], events: [event])
    }

    @Test func roundTripAndRepeatImport() throws {
        let file = sample()
        let decoded = try BackupCodec.decode(BackupCodec.encode(file))
        #expect(BackupPlan(importing: decoded, into: BackupFile()).newTimers.count == 1)
        #expect(BackupPlan(importing: decoded, into: file).isEmpty)
    }

    @Test func changedTimerIsReplacedNotAdded() {
        let file = sample()
        var existing = file
        existing.timers[0].definition.name = "Coffee"
        let plan = BackupPlan(importing: file, into: existing)
        #expect(plan.changedTimers.count == 1)
        #expect(plan.newTimers.isEmpty)
    }

    @Test func refusesBrokenForeignAndNewerFiles() throws {
        #expect(throws: BackupError.damaged) { try BackupCodec.decode(Data("{\"format\":".utf8)) }
        #expect(throws: BackupError.notABackup) {
            try BackupCodec.decode(Data(#"{"format":"timers.history","version":1}"#.utf8))
        }
        #expect(throws: BackupError.newerVersion(3)) {
            try BackupCodec.decode(Data(#"{"format":"timers.backup","version":3}"#.utf8))
        }
        var duplicated = sample()
        duplicated.timers.append(duplicated.timers[0])
        let data = try BackupCodec.encode(duplicated)
        #expect(throws: BackupError.damaged) { try BackupCodec.decode(data) }
    }

    @Test(arguments: ["=1+1", "+1", "-1", "@SUM(A1)", "\tx", "\r\nx", "＝1"])
    func csvNeutralisesFormulas(name: String) {
        let event = RunLogEvent(runID: UUID(), timerID: UUID(), timerName: name, kind: .start,
                                date: Date(timeIntervalSince1970: 0), elapsed: 0)
        let csv = LogExporter.csv([event])
        #expect(csv.contains(",'" + name) || csv.contains(",\"'" + name))
    }
}
