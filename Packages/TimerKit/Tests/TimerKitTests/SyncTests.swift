import Foundation
import Testing
@testable import TimerKit

private func started(_ definition: TimerDefinition, at date: Date = t0) -> TimerRun {
    TimerRun(definition: definition, defaultCountIn: .off, startedAt: date)
}

private func snapshot(_ runs: [TimerRun] = [], device: SyncDevice = .phone, installID: UUID = UUID(), sequence: Int64 = 1,
                      sentAt: Date = t0, claimed: [SyncClaim] = [], endedByUser: [SyncClaim] = [],
                      library: SyncLibrary? = nil) -> SyncSnapshot {
    SyncSnapshot(device: device, installID: installID, sequence: sequence, sentAt: sentAt, runs: runs,
                 claimed: claimed, endedByUser: endedByUser, library: library)
}

private func library(_ count: Int) -> SyncLibrary {
    SyncLibrary(timers: (0..<count).map { TimerDefinition(name: "Timer \($0)", kind: .countdown(TimeInterval($0 + 1))) },
                defaultCountIn: CountIn(seconds: 3), quickAdd: [10, 60], hapticsEnabled: true,
                ringDefault: .recommended, timerFont: "rounded")
}

/// Two rounds of 10 s work and 5 s rest, run twice, with a 3 s count-in; paused
/// from 8 to 18.25 and extended by 7 s, so zero is at 80.25.
private func pausedExtendedProgram() -> TimerRun {
    let program = Program(nodes: [.segment(Segment(role: .work, duration: 10)), .segment(Segment(role: .rest, duration: 5))], rounds: 2)
    var run = started(TimerDefinition(name: "HIIT", kind: .program(program), countIn: CountIn(seconds: 3), repeatMode: .times(2)))
    run.pause(at: at(8))
    run.resume(at: at(18.25))
    run.addTime(7, at: at(20))
    return run
}

@Suite struct SyncEnvelopeTests {
    private func roundTrip(_ message: SyncMessage) throws -> SyncMessage {
        try SyncEnvelope.decode(SyncEnvelope.encode(message))
    }

    @Test func everyMessageSurvivesWithFractionalDates() throws {
        var run = started(countdown(60), at: at(0.123456))
        run.lap(at: at(7.000321))
        run.pause(at: at(9.5009))
        let runID = run.id
        let command = { (action: SyncCommand.Action) in SyncMessage.command(SyncCommand(action: action, issuedAt: at(1.000001))) }
        let messages: [SyncMessage] = [
            .snapshot(snapshot([run], sequence: 1_798_200_000_000, sentAt: at(10.75),
                               claimed: [SyncClaim(runID: UUID(), date: at(3.000007))],
                               endedByUser: [SyncClaim(runID: UUID(), date: at(4.1))], library: library(2))),
            command(.start(timerID: UUID())),
            command(.pause(runID: runID)),
            command(.resume(runID: runID)),
            command(.addTime(runID: runID, seconds: 60.5)),
            command(.lap(runID: runID)),
            command(.stop(runID: runID)),
            .reply(SyncReply(outcome: .unsupportedVersion, snapshot: snapshot(device: .watch, sentAt: at(0.333)))),
            .ended(SyncEndedRun(run: run, events: run.events)),
        ]
        for message in messages {
            #expect(try roundTrip(message) == message)
        }
        guard case .snapshot(let decoded) = try roundTrip(messages[0]) else {
            Issue.record("not a snapshot")
            return
        }
        #expect(decoded.runs.first?.clock.startedAt == at(0.123456))
        #expect(decoded.runs.first?.laps.first?.date == at(7.000321))
        #expect(decoded.runs.first?.clock.pauses.first?.start == at(9.5009))
    }

    @Test func largeLibraryRoundTripsCompressed() throws {
        let message = SyncMessage.snapshot(snapshot(library: library(200)))
        let data = try SyncEnvelope.encode(message)
        #expect(data.first == 0x01)
        #expect(data.count <= SyncEnvelope.maxPayload)
        #expect(try SyncEnvelope.decode(data) == message)
    }

    @Test func fittingDropsTrailingLibraryTimersOnly() throws {
        let full = library(5_000)
        let run = started(countdown(60))
        let data = try SyncEnvelope.encode(fitting: snapshot([run], library: full))
        #expect(data.count <= SyncEnvelope.maxPayload)
        guard case .snapshot(let decoded) = try SyncEnvelope.decode(data), let kept = decoded.library?.timers else {
            Issue.record("no library")
            return
        }
        #expect(!kept.isEmpty)
        #expect(kept.count < 5_000)
        #expect(kept == Array(full.timers.prefix(kept.count)))
        #expect(decoded.runs.map(\.id) == [run.id])
    }

    @Test func replyCutsTheLibraryLikeASnapshot() throws {
        let sent = snapshot(library: library(5_000))
        let data = try SyncEnvelope.encode(fitting: SyncReply(outcome: .applied, snapshot: sent))
        #expect(data.count < SyncEnvelope.maxPayload + 1_000)
        guard case .reply(let reply) = try SyncEnvelope.decode(data),
              case .snapshot(let alone) = try SyncEnvelope.decode(SyncEnvelope.encode(fitting: sent)) else {
            Issue.record("not a reply and a snapshot")
            return
        }
        #expect(reply.outcome == .applied)
        #expect(reply.snapshot.library?.timers.isEmpty == false)
        #expect(reply.snapshot.library == alone.library)
    }

    @Test func newerVersionIsReportedEvenWithAnUnknownCase() {
        let data = Data(#"{"version":2,"message":{"teleport":{"_0":1}}}"#.utf8)
        #expect(throws: SyncError.unsupportedVersion(2)) { try SyncEnvelope.decode(data) }
    }

    @Test func notesAndLogsAreNotSent() {
        var definition = countdown(60)
        definition.notes = "long text"
        let run = started(definition)
        let sent = snapshot([run], library: SyncLibrary(timers: [definition], defaultCountIn: .off, quickAdd: [], hapticsEnabled: false))
        #expect(sent.library?.timers.first?.notes == "")
        #expect(sent.runs.first?.definition.notes == "")
        #expect(sent.runs.first?.events == [])
    }

    @Test(arguments: [(0, [0]), (1, [1]), (250, [100, 100, 50])])
    func chunksCarryEveryEventOnceInOrder(count: Int, sizes: [Int]) {
        let run = started(countdown(60))
        let events = (0..<count).map {
            RunLogEvent(runID: run.id, timerID: run.definition.id, timerName: "Test", kind: .lap,
                        date: at(TimeInterval($0)), elapsed: TimeInterval($0))
        }
        let chunks = SyncEndedRun.chunks(run: run, events: events)
        #expect(chunks.map(\.events.count) == sizes)
        #expect(chunks.flatMap(\.events) == events)
        #expect(chunks.allSatisfy { $0.run == run.strippingLog() })
    }
}

@Suite struct SyncRunCopyTests {
    @Test func strippedRunKeepsItsTimes() {
        let run = pausedExtendedProgram()
        let copy = run.strippingLog()
        #expect(copy.events.isEmpty)
        #expect(run.finishDate == at(80.25))
        #expect(copy.finishDate == at(80.25))
        for offset: TimeInterval in [1, 10, 19, 30, 80, 90] {
            #expect(copy.snapshot(at: at(offset)) == run.snapshot(at: at(offset)))
        }
    }

    @Test func strippedRunDoesNotLogEarlierSegmentsAgain() {
        let program = Program(nodes: [.segment(Segment(role: .work, duration: 10)), .segment(Segment(role: .rest, duration: 5))], rounds: 2)
        var run = started(TimerDefinition(name: "HIIT", kind: .program(program), countIn: .off))
        run.advance(to: at(12))
        var copy = run.strippingLog()
        copy.advance(to: at(27))
        #expect(copy.events.map(\.kind) == [.segmentChange, .segmentChange])
        #expect(copy.events.map(\.date) == [at(15), at(25)])
    }

    @Test func detachingLeavesTheGroupButKeepsTheStartDelay() {
        var run = started(countdown(60))
        run.finishGroup = UUID()
        run.startDelay = 30
        run.isHeld = true
        let detached = run.detachedFromGroup()
        #expect(detached.finishGroup == nil)
        #expect(detached.isHeld == nil)
        #expect(detached.startDelay == 30)
        #expect(detached.finishDate == at(90))
    }
}

@Suite struct SnoozeDateTests {
    @Test(arguments: [true, false])
    func onlyTimeAddedAtOrPastZeroIsASnooze(overcount: Bool) {
        var run = started(countdown(60, overcount: overcount))
        run.addTime(30, at: at(20))
        #expect(run.snoozedAt == nil)
        run.addTime(300, at: at(100))
        #expect(run.snoozedAt == at(100))
        // Before the new zero again.
        run.addTime(60, at: at(150))
        #expect(run.snoozedAt == at(100))
    }

    @Test func followsTheDeviceClock() {
        var run = started(countdown(60))
        run.addTime(300, at: at(100))
        run.shiftClock(by: 3600, at: at(3720))
        #expect(run.snoozedAt == at(3700))
    }

    @Test func runsSavedWithoutItDecode() throws {
        var run = started(countdown(60))
        run.addTime(300, at: at(100))
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(run))
        var json = try #require(saved as? [String: Any])
        #expect(json.removeValue(forKey: "snoozedAt") != nil)
        let old = try JSONDecoder().decode(TimerRun.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.snoozedAt == nil)
        #expect(old.id == run.id)
        #expect(old.finishDate == run.finishDate)
    }
}

@Suite struct ResumeHeldTests {
    /// The group without its first member, which was paused at 100 and then left.
    private func left(_ durations: [TimeInterval], _ change: (inout [TimerRun]) -> Void = { _ in }) -> [TimerRun] {
        var runs = FinishTogether.start(durations.map { countdown($0) }, defaultCountIn: .off, at: t0)
        runs[0].pause(at: at(100))
        FinishTogether.align(&runs, at: at(100))
        change(&runs)
        return Array(runs.dropFirst())
    }

    @Test func heldMembersGoOnWithTheirPlannedDelay() {
        var runs = left([1800, 300, 600])
        #expect(runs.map(\.isHeld) == [true, true])
        FinishTogether.resumeHeld(&runs, at: at(400))
        #expect(runs.map(\.isPaused) == [false, false])
        #expect(runs.map(\.startDelay) == [1500, 1200])
        #expect(runs.map(\.finishDate) == [at(2100), at(2100)])
    }

    @Test func anotherPausedMemberKeepsHolding() {
        var runs = left([1800, 1800, 300]) { $0[1].pause(at: at(100)) }
        FinishTogether.resumeHeld(&runs, at: at(400))
        #expect(runs[1].isHeld == true)
        #expect(runs[1].isPaused)
    }

    @Test func aMemberExtendedMeanwhileMovesThemLater() {
        var runs = left([1800, 1800, 300]) { $0[1].addTime(600, at: at(200)) }
        FinishTogether.resumeHeld(&runs, at: at(400))
        #expect(runs.map(\.finishDate) == [at(2400), at(2400)])
    }
}

@Suite struct SyncMirrorTests {
    @Test func dropsRepeatedAndLateSnapshots() {
        let install = UUID()
        var mirror = SyncMirror()
        #expect(mirror.accept(snapshot(installID: install, sequence: 5)) == true)
        #expect(mirror.accept(snapshot(installID: install, sequence: 5, sentAt: at(10))) == false)
        #expect(mirror.accept(snapshot(installID: install, sequence: 4, sentAt: at(10))) == false)
        #expect(mirror.snapshot?.sequence == 5)

        // A reinstall restarts the sequence; only a newer one replaces the old install.
        #expect(mirror.accept(snapshot(sequence: 9, sentAt: at(-1))) == false)
        #expect(mirror.accept(snapshot(sequence: 1, sentAt: at(1))) == true)
        #expect(mirror.snapshot?.sequence == 1)
    }

    @Test func nilLibraryKeepsTheOldOne() {
        let install = UUID()
        let old = library(1)
        var mirror = SyncMirror()
        mirror.accept(snapshot(installID: install, sequence: 1, library: old))
        mirror.accept(snapshot(installID: install, sequence: 2))
        #expect(mirror.snapshot?.sequence == 2)
        #expect(mirror.snapshot?.library == old)

        let new = library(2)
        mirror.accept(snapshot(installID: install, sequence: 3, library: new))
        #expect(mirror.snapshot?.library == new)
    }
}

@Suite struct SyncRulesTests {
    private func claim(_ run: TimerRun, _ offset: TimeInterval) -> SyncClaim { SyncClaim(runID: run.id, date: at(offset)) }

    @Test func phoneReleasesClaimedRunsItOwns() {
        let claimed = started(countdown(600)), kept = started(countdown(600)), gone = started(countdown(600))
        let released = SyncRules.phoneReleases(claims: [claim(claimed, 5), claim(gone, 5)], owned: [claimed, kept],
                                               watchRuns: [], ownFollowers: [:])
        #expect(released == [claim(claimed, 5)])
    }

    @Test func aSnoozeOnThePhoneRefusesOnlyEarlierClaims() {
        var run = started(countdown(600))
        run.addTime(300, at: at(660))
        func released(_ offset: TimeInterval) -> Bool {
            // Whatever the watch still has: its version may be ringing.
            !SyncRules.phoneReleases(claims: [claim(run, offset)], owned: [run], watchRuns: [run.id], ownFollowers: [:]).isEmpty
        }
        #expect(!released(120))
        #expect(released(700))
        #expect(SyncRules.phoneRefusals(claims: [claim(run, 120)], owned: [run], watchRuns: [], ownFollowers: [:])
            == [claim(run, 120)])
    }

    @Test func aFollowerSetOffOnThePhoneStaysUnlessTheWatchHasIt() {
        let follower = started(countdown(600), at: at(610))
        func released(claimedAt offset: TimeInterval, watchRuns: Set<UUID> = [], notedAt: TimeInterval? = 610) -> Bool {
            !SyncRules.phoneReleases(claims: [claim(follower, offset)], owned: [follower], watchRuns: watchRuns,
                                     ownFollowers: notedAt.map { [follower.id: at($0)] } ?? [:]).isEmpty
        }
        #expect(!released(claimedAt: 120))
        #expect(released(claimedAt: 120, watchRuns: [follower.id]))
        #expect(released(claimedAt: 700))
        // Started by the chain alone, as on the watch.
        #expect(released(claimedAt: 120, notedAt: nil))
    }

    @Test func watchReleasesOnlyTakenOverRunsStoppedOnThePhone() {
        let takenOver = started(countdown(600)), stillRunning = started(countdown(600)), own = started(countdown(600))
        let phone = snapshot(endedByUser: [claim(takenOver, 60), claim(own, 60)])
        let released = SyncRules.watchReleases(owned: [takenOver, stillRunning, own],
                                               claimed: [claim(takenOver, 5), claim(stillRunning, 5)], phone: phone)
        #expect(released == [takenOver.id])
    }

    @Test func watchKeepsWhatItSnoozedOrStartedAfterThePhonesStop() {
        var snoozed = started(countdown(60))
        snoozed.addTime(300, at: at(70))
        // A follower: the phone's was stopped at 80, this one starts at 200.
        let later = started(countdown(600), at: at(200))
        let phone = snapshot(endedByUser: [claim(snoozed, 80), claim(later, 80)])
        func released(claimedAt offset: TimeInterval) -> Set<UUID> {
            SyncRules.watchReleases(owned: [snoozed, later], claimed: [claim(snoozed, offset), claim(later, offset)], phone: phone)
        }
        #expect(released(claimedAt: 5) == [])
        // Snoozed before the takeover: then the stop came after both.
        #expect(released(claimedAt: 75) == [snoozed.id])
    }

    @Test func visibleHidesClaimedEndedHereAndStoppedRuns() {
        let shown = started(countdown(600))
        let claimed = started(countdown(600))
        let endedHere = started(countdown(600))
        var stopped = started(countdown(600))
        stopped.stop(at: at(5))
        let peer = snapshot([shown, claimed, endedHere, stopped])
        let visible = SyncRules.visible(peer, claimed: [claimed.id], endedHere: [endedHere.id], now: at(10))
        #expect(visible.map(\.id) == [shown.id])
    }

    @Test func finishedCountdownHidesAfterAMinuteButOvertimeStays() {
        let plain = started(countdown(60, overcount: false))
        let overcounting = started(countdown(60))
        let peer = snapshot([plain, overcounting])
        func visible(at offset: TimeInterval) -> [UUID] {
            SyncRules.visible(peer, claimed: [], endedHere: [], now: at(offset)).map(\.id)
        }
        #expect(visible(at: 120) == [plain.id, overcounting.id])
        #expect(visible(at: 121) == [overcounting.id])
        #expect(visible(at: 10_000) == [overcounting.id])
    }

    @Test func actionDateStaysBetweenTheBackdateLimitAndNow() {
        #expect(SyncRules.actionDate(issuedAt: at(105), run: nil, now: at(100)) == at(100))
        #expect(SyncRules.actionDate(issuedAt: at(40), run: nil, now: at(100)) == at(90))
        #expect(SyncRules.actionDate(issuedAt: at(95.5), run: started(countdown(600)), now: at(100)) == at(95.5))
    }

    @Test func actionDateNeverPredatesStartPauseResumeOrLap() {
        let now = at(100)
        #expect(SyncRules.actionDate(issuedAt: at(95), run: started(countdown(600), at: at(98)), now: now) == at(98))

        var run = started(countdown(600))
        run.pause(at: at(95))
        #expect(SyncRules.actionDate(issuedAt: at(92), run: run, now: now) == at(95))
        run.resume(at: at(97))
        #expect(SyncRules.actionDate(issuedAt: at(96), run: run, now: now) == at(97))
        run.lap(at: at(99))
        #expect(SyncRules.actionDate(issuedAt: at(98), run: run.strippingLog(), now: now) == at(99))
    }

    @Test(arguments: [true, false])
    func actionDateNeverPredatesALoggedFinish(overcount: Bool) {
        var run = started(countdown(60, overcount: overcount))
        run.advance(to: at(60))
        let date = SyncRules.actionDate(issuedAt: at(55), run: run.strippingLog(), now: at(65))
        #expect(date == at(60))
    }
}
