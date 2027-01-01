import Foundation
import Testing
@testable import TimerKit

@Suite struct TimeAuditTests {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(_ hour: Int, _ minute: Int) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: hour, minute: minute))!
    }

    private func encoded(_ definition: TimerDefinition) throws -> Data {
        try DefinitionCodec.encode([definition])
    }

    @Test func importRejectsValuesThatWouldCrash() throws {
        var rounds = Program(nodes: [])
        rounds.rounds = -1
        var repeats = ProgramBlock(children: [])
        repeats.repeats = -1
        var nested = ProgramBlock(repeats: 1000, children: [])
        nested.children = [.block(ProgramBlock(repeats: 1000, children: []))]
        let kinds: [TimerKind] = [
            .countdown(1e300),
            .program(rounds),
            .program(Program(nodes: [.block(repeats)])),
            .program(Program(nodes: [.block(nested)])),
        ]
        for kind in kinds {
            let data = try encoded(TimerDefinition(name: "Bad", kind: kind))
            #expect(throws: DefinitionCodec.ImportError.invalidTimer("Bad")) { try DefinitionCodec.decode(data) }
            let backup = BackupFile(timers: [BackupFile.Timer(definition: TimerDefinition(name: "Bad", kind: kind),
                                                              boardID: nil, sortIndex: 0, isArchived: false, createdAt: t0)])
            let file = try BackupCodec.encode(backup)
            #expect(throws: BackupError.damaged) { try BackupCodec.decode(file) }
        }
    }

    @Test func importRejectsAbsurdRinging() throws {
        var reminders = RingSettings.recommended
        reminders.reminders.interval = 1e-300
        var endless = RingSettings.recommended
        endless.segmentRing = .seconds(1e300)
        for ring in [reminders, endless] {
            let data = try encoded(TimerDefinition(name: "Bad", kind: .countdown(60), alerts: AlertConfig(ring: ring)))
            #expect(throws: DefinitionCodec.ImportError.invalidTimer("Bad")) { try DefinitionCodec.decode(data) }
        }
    }

    @Test(arguments: [RingSettings.recommended, nil])
    func importAcceptsValidOrAbsentRinging(ring: RingSettings?) throws {
        let definition = TimerDefinition(name: "Tea", kind: .countdown(60), alerts: AlertConfig(ring: ring))
        #expect(try DefinitionCodec.decode(encoded(definition)).map(\.alerts.ring) == [ring])
    }

    @Test func importKeepsChainsBetweenImportedTimers() throws {
        var first = countdown(60)
        let second = countdown(30)
        first.chain = TimerChain(nextID: second.id)
        let imported = try DefinitionCodec.decode(DefinitionCodec.encode([first, second]))
        #expect(imported[0].id != first.id)
        #expect(imported[0].chain?.nextID == imported[1].id)
    }

    @Test func importDropsChainsToTimersNotInTheFile() throws {
        var definition = countdown(60)
        definition.chain = TimerChain(nextID: UUID())
        let imported = try DefinitionCodec.decode(DefinitionCodec.encode([definition]))
        #expect(imported.first?.chain == nil)
    }

    @Test func olderBackupKeepsScheduleAndChain() {
        var current = BackupFile.Timer(definition: countdown(60), boardID: nil, sortIndex: 0,
                                       isArchived: false, createdAt: t0)
        var older = BackupFile(timers: [current])
        older.version = 1
        current.definition.chain = TimerChain(nextID: UUID())
        current.schedule = StartSchedule(hour: 7, minute: 0, handledThrough: t0)
        #expect(BackupPlan(importing: older, into: BackupFile(timers: [current])).isEmpty)
    }

    @Test func backupKeepsEveryOptionalSetting() throws {
        let warmUp = Segment(role: .prepare, duration: 60)
        var program = Program(nodes: [.segment(Segment(duration: 20, roundStep: 5))], rounds: 3, warmUp: warmUp)
        program.coolDown = Segment(role: .coolDown, duration: 30)
        var definition = TimerDefinition(name: "P", kind: .program(program),
                                         alerts: AlertConfig(cues: CueSettings(finalCountdown: true)))
        definition.chain = TimerChain(nextID: UUID(), delay: 5)
        let schedule = StartSchedule(hour: 7, minute: 30, weekdays: [2, 4], handledThrough: t0)
        let timer = BackupFile.Timer(definition: definition, boardID: nil, sortIndex: 0, isArchived: false,
                                     createdAt: t0, schedule: schedule)
        let decoded = try BackupCodec.decode(BackupCodec.encode(BackupFile(timers: [timer])))
        #expect(decoded.timers.first?.definition == definition)
        #expect(decoded.timers.first?.schedule == schedule)

        var without = timer
        without.schedule = nil
        let plan = BackupPlan(importing: decoded, into: BackupFile(timers: [without]))
        #expect(plan.changedTimers.count == 1)
    }

    @Test func retargetDoesNotPullAnExtendedAlarmADayEarlier() {
        let start = date(7, 30)
        let definition = TimerDefinition(name: "Wake", kind: .alarm(ClockTime(hour: 7, minute: 0)), overcount: false)
        var run = TimerRun(definition: definition, defaultCountIn: .off, startedAt: start, calendar: utc)
        run.addTime(3600, at: start.addingTimeInterval(60))
        run.retargetAlarm(now: start.addingTimeInterval(600), calendar: utc)
        // Tomorrow 08:00.
        #expect(run.finishDate == start.addingTimeInterval(24.5 * 3600))
    }

    @Test func intervalAlertsSurviveManySegments() {
        let program = Program(nodes: [
            .segment(Segment(role: .work, duration: 30)),
            .segment(Segment(role: .rest, duration: 15)),
        ], rounds: 40)
        let definition = TimerDefinition(name: "P", kind: .program(program), countIn: .off, overcount: false,
                                         alerts: AlertConfig(every: 300))
        let run = TimerRun(definition: definition, defaultCountIn: .off, startedAt: t0)
        let kinds = AlertScheduler.upcoming(for: run, after: t0).map { $0.alert.kind }
        #expect(kinds.contains(.interval(300)))
    }

    @Test func addingStartTimeNeverShortensALongCountdown() {
        var definition = countdown(120 * 3600)
        definition.adjustStartTime(by: 60)
        guard case .countdown(let duration) = definition.kind else { Issue.record("not a countdown"); return }
        #expect(duration >= 120 * 3600)
    }

    @Test func remindersBeyondOneDayAreScheduled() {
        let definition = countdown(30 * 3600, alerts: AlertConfig(remainingMarks: [900], overtimeRepeat: nil))
        let run = TimerRun(definition: definition, defaultCountIn: .off, startedAt: t0)
        let kinds = AlertScheduler.upcoming(for: run, after: t0).map { $0.alert.kind }
        #expect(kinds.contains(.remaining(900)))
    }

    @Test func pauseAfterZeroDoesNotPauseAnEndedRun() {
        var run = TimerRun(definition: countdown(30, overcount: false), defaultCountIn: .off, startedAt: t0)
        run.pause(at: at(40))
        #expect(run.isEnded)
        #expect(!run.isPaused)
        #expect(run.events.last?.kind == .finish)
    }

    @Test func addTimeAfterAnUnloggedZeroSnoozes() {
        var run = TimerRun(definition: countdown(30, overcount: false), defaultCountIn: .off, startedAt: t0)
        run.addTime(60, at: at(45))
        #expect(!run.isEnded)
        #expect(run.finishDate == at(105))
    }
}
