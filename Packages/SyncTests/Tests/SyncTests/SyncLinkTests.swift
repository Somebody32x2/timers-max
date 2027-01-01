import Foundation
import Testing
import TimerKit
@testable import SyncCore

private func command(_ data: Data) throws -> SyncCommand? {
    guard case .command(let command) = try SyncEnvelope.decode(data) else { return nil }
    return command
}

private func endedRuns(_ messages: [Data]) throws -> [SyncEndedRun] {
    try messages.compactMap {
        guard case .ended(let ended) = try SyncEnvelope.decode($0) else { return nil }
        return ended
    }
}

/// Serialized: `AppGroup.defaults`, which the service writes, is process-wide.
@MainActor
@Suite(.serialized)
struct SyncLinkTests {
    // MARK: Ready for an intent

    @Test("ready waits for a late activation, then asks the other device")
    func readyBeforeActivation() async throws {
        let phone = try Device(.phone)
        let watch = try Device(.watch)
        phone.transport.peer = watch.transport
        watch.link.activate()
        let item = watch.timer()
        watch.service.start(item)

        let waiting = Task { await phone.link.ready() }
        try await Task.sleep(for: .milliseconds(100))
        #expect(phone.transport.sent.isEmpty)
        phone.transport.isReachable = true
        phone.link.activate()
        await waiting.value

        #expect(phone.link.peerRuns().map(\.definition.id) == [item.id])
    }

    @Test("ready returns at once after a failed activation")
    func readyAfterFailedActivation() async throws {
        let phone = try Device(.phone)
        let clock = ContinuousClock()
        let start = clock.now

        let waiting = Task { await phone.link.ready() }
        try await Task.sleep(for: .milliseconds(100))
        phone.link.transportStateChanged()
        await waiting.value
        await phone.link.ready()

        #expect(clock.now - start < .seconds(1))
        #expect(phone.transport.sent.isEmpty)
    }

    @Test("ready on an activated link asks once for callers at the same time")
    func readyWhenActivated() async throws {
        let pair = try await Pair()
        let item = pair.watch.timer()
        pair.watch.service.start(item)
        let sent = pair.phone.transport.sent.count

        let first = Task { await pair.phone.link.ready() }
        let second = Task { await pair.phone.link.ready() }
        await first.value
        await second.value

        #expect(pair.phone.transport.sent.count == sent + 1)
        #expect(pair.phone.link.peerRuns().map(\.definition.id) == [item.id])
    }

    @Test("an activation that never reports holds up only the first caller")
    func readyWithoutActivationResult() async throws {
        let phone = try Device(.phone)
        await phone.link.ready()
        let clock = ContinuousClock()
        let start = clock.now

        await phone.link.ready()

        #expect(clock.now - start < .seconds(1))
    }

    // MARK: Conflict rules (spec section 5)

    @Test("1: a repeated or late snapshot changes nothing")
    func lateSnapshots() async throws {
        let pair = try await Pair()
        let (item, _) = try await pair.phoneRun()
        let old = try #require(pair.phone.transport.contexts.last)
        pair.phone.service.pause(item)
        await pair.syncToWatch()
        let accepted = pair.watch.store.mirror
        var changes = 0
        pair.watch.link.onPeerChange = { changes += 1 }

        await pair.phone.transport.deliver(old)
        await pair.phone.transport.deliverContext()

        #expect(pair.watch.store.mirror == accepted)
        #expect(pair.watch.link.peerRuns().map(\.isPaused) == [true])
        #expect(changes == 0)
    }

    @Test("2: the owner applies commands in arrival order, and pausing a paused run does nothing")
    func bothActOnOneRun() async throws {
        let pair = try await Pair()
        let (item, run) = try await pair.phoneRun()
        pair.phone.service.pause(item)

        let paused = await pair.watch.link.perform(.pause(runID: run.id))

        #expect(paused)
        #expect(pair.phone.run(item.id)?.clock.pauses.count == 1)
        #expect(pair.phone.effect.changes(of: item.id).filter { $0 == .paused }.count == 1)
        #expect(pair.watch.link.peerRuns().map(\.isPaused) == [true])
        #expect(pair.watch.run(item.id) == nil)
    }

    @Test("3: a command retried after a lost reply adds time once")
    func retriedCommand() async throws {
        let pair = try await Pair()
        let (item, run) = try await pair.phoneRun()
        let finish = try #require(pair.phone.run(item.id)?.finishDate)
        let earlier = pair.watch.transport.sent.count
        pair.watch.transport.repliesToDrop = 1

        let done = await pair.watch.link.perform(.addTime(runID: run.id, seconds: 60))

        #expect(done)
        #expect(pair.watch.link.failure == nil)
        #expect(pair.watch.link.pending.isEmpty)
        let sent = try pair.watch.transport.sent.dropFirst(earlier).compactMap(command)
        #expect(sent.count == 2)
        #expect(sent.first == sent.last)
        // A third delivery, long after.
        let again = try #require(pair.watch.transport.sent.last)
        await pair.watch.transport.deliver(again)
        let moved = try #require(pair.phone.run(item.id)?.finishDate)
        #expect(abs(moved.timeIntervalSince(finish) - 60) < 0.001)
    }

    @Test("4: stop from an old screen leaves the restarted run alone")
    func stopAfterRestart() async throws {
        let pair = try await Pair()
        let (item, run) = try await pair.phoneRun()
        pair.phone.service.start(item)
        let restarted = try #require(pair.phone.run(item.id))

        let done = await pair.watch.link.perform(.stop(runID: run.id))

        #expect(!done)
        #expect(pair.watch.link.failure == .refused)
        #expect(pair.phone.run(item.id)?.id == restarted.id)
        #expect(pair.phone.run(item.id)?.isEnded == false)
        #expect(pair.watch.link.peerRuns().map(\.id) == [restarted.id])
    }

    @Test("5: the same timer started on both devices while apart gives two runs")
    func startedOnBoth() async throws {
        let pair = try await Pair(reachable: false)
        let item = pair.phone.timer()
        await pair.syncToWatch()
        let watchItem = try #require(pair.watch.service.item(id: item.id))
        pair.phone.service.start(item)
        pair.watch.service.start(watchItem)
        let phoneRun = try #require(pair.phone.run(item.id))
        let watchRun = try #require(pair.watch.run(item.id))

        await pair.setReachable(true)
        await pair.syncToPhone()
        await pair.syncToWatch()

        #expect(phoneRun.id != watchRun.id)
        #expect(pair.phone.run(item.id)?.id == phoneRun.id)
        #expect(pair.watch.run(item.id)?.id == watchRun.id)
        #expect(pair.phone.link.peerRuns().map(\.id) == [watchRun.id])
        #expect(pair.watch.link.peerRuns().map(\.id) == [phoneRun.id])
    }

    @Test("6: starting a timer that runs on the phone keeps that run")
    func startOfARunningTimer() async throws {
        let pair = try await Pair()
        let (item, run) = try await pair.phoneRun()

        let done = await pair.watch.link.perform(.start(timerID: item.id))

        #expect(done)
        #expect(pair.phone.run(item.id)?.id == run.id)
        #expect(pair.watch.link.peerRuns().map(\.id) == [run.id])
        #expect(pair.watch.run(item.id) == nil)
    }

    @Test("7: a takeover in range moves the run without logging a stop")
    func takeOverInRange() async throws {
        let pair = try await Pair()
        let (item, run) = try await pair.phoneRun()
        let finish = try #require(pair.phone.run(item.id)?.finishDate)
        let logs = try pair.phone.logEntries().count
        pair.phone.effect.clear()
        pair.watch.effect.clear()
        var phoneHadRunThen: Bool?
        pair.watch.effect.onChange = { _ in phoneHadRunThen = pair.phone.run(item.id) != nil }

        let taken = await pair.watch.link.takeOver(run)
        await pair.settle()
        pair.watch.effect.onChange = nil

        #expect(taken)
        // The watch schedules its alert before the phone can cancel its own.
        #expect(phoneHadRunThen == true)
        #expect(pair.phone.run(item.id) == nil)
        #expect(pair.phone.effect.events == [.init(change: .reset, timerID: item.id, runID: nil)])
        #expect(pair.watch.effect.events == [.init(change: .edited, timerID: item.id, runID: run.id)])
        let mine = try #require(pair.watch.run(item.id))
        #expect(mine.id == run.id)
        let mineFinish = try #require(mine.finishDate)
        #expect(abs(mineFinish.timeIntervalSince(finish)) < 0.001)
        #expect(try pair.phone.logEntries().count == logs)
        #expect(try pair.phone.records().isEmpty)
        #expect(pair.phone.store.endedByUser.isEmpty)
        #expect(pair.phone.link.peerRuns().map(\.id) == [run.id])
        #expect(pair.watch.link.peerRuns().isEmpty)
    }

    @Test("8: a phone that paused before hearing of the takeover gives way",
          arguments: [true, false])
    func watchVersionWins(pauses: Bool) async throws {
        let pair = try await Pair(reachable: false)
        let (item, run) = try await pair.phoneRun()
        let finish = try #require(run.finishDate)

        let taken = await pair.watch.link.takeOver(run)
        await pair.settle()
        #expect(taken)
        // Out of range both still hold it, so both alert.
        #expect(pair.phone.run(item.id) != nil)
        #expect(pair.watch.link.peerRuns().isEmpty)

        if pauses {
            pair.phone.service.pause(item)
        } else {
            pair.phone.service.addTime(item, seconds: 300)
        }
        await pair.setReachable(true)

        #expect(pair.phone.run(item.id) == nil)
        let mine = try #require(pair.watch.run(item.id))
        #expect(!mine.isPaused)
        let mineFinish = try #require(mine.finishDate)
        #expect(abs(mineFinish.timeIntervalSince(finish)) < 0.001)
        // Nor does its history keep what the watch's version never saw.
        #expect(try pair.phone.logEntries().map(\.kind) == [.start])
    }

    @Test("8: a snooze on the phone survives a claim it hears of later, but not a takeover made after it")
    func phoneSnoozeSurvivesALateClaim() async throws {
        let pair = try await Pair(reachable: false)
        let item = pair.phone.timer()
        let run = try await pair.mirrored(item, startedAgo: 601)
        await pair.watch.link.takeOver(run)
        pair.phone.service.addTime(item, seconds: 300)
        pair.watch.service.stop(try pair.watchItem(item))

        await pair.setReachable(true)
        await pair.watch.transport.deliverQueued()

        let snoozed = try #require(pair.phone.run(item.id)?.finishDate)
        #expect(pair.phone.run(item.id)?.id == run.id)
        #expect(snoozed.timeIntervalSinceNow > 290)
        #expect(try pair.phone.records().isEmpty)
        // The watch shows it again, and can take it over again.
        #expect(pair.watch.store.claimed.isEmpty)
        let again = try #require(pair.watch.link.peerRuns().first)
        #expect(again.id == run.id)
        await pair.watch.link.takeOver(again)
        await pair.settle()

        #expect(pair.phone.run(item.id) == nil)
        let mine = try #require(pair.watch.run(item.id)?.finishDate)
        #expect(abs(mine.timeIntervalSince(snoozed)) < 0.001)
    }

    @Test("a takeover from a copy older than the phone's snooze leaves the snoozed run there")
    func staleCopyOfASnoozedRun() async throws {
        let pair = try await Pair(reachable: false)
        let item = pair.phone.timer()
        let run = try await pair.mirrored(item, startedAgo: 601)
        pair.phone.service.addTime(item, seconds: 300)
        await pair.watch.link.takeOver(run)

        await pair.setReachable(true)

        let finish = try #require(pair.phone.run(item.id)?.finishDate)
        #expect(finish.timeIntervalSinceNow > 290)
    }

    @Test("a queued claim releases the phone's run without reachability")
    func queuedClaim() async throws {
        let pair = try await Pair(reachable: false)
        let (item, run) = try await pair.phoneRun()
        await pair.watch.link.takeOver(run)

        await pair.watch.transport.deliverQueued()

        #expect(pair.phone.run(item.id) == nil)
        #expect(pair.watch.run(item.id)?.id == run.id)
    }

    @Test("9: a stop on the phone before it heard of the takeover wins")
    func phoneStopWins() async throws {
        let pair = try await Pair(reachable: false)
        let (item, run) = try await pair.phoneRun()
        await pair.watch.link.takeOver(run)
        pair.phone.service.stop(item)

        await pair.setReachable(true)

        #expect(pair.phone.store.endedByUser == [run.id])
        #expect(pair.phone.run(item.id) == nil)
        #expect(pair.watch.run(item.id) == nil)
        #expect(pair.watch.effect.changes(of: item.id).last == .reset)
        #expect(pair.watch.link.peerRuns().isEmpty)
        #expect(pair.watch.store.pendingEnded.isEmpty)
        #expect(try endedRuns(pair.watch.transport.queued).isEmpty)
        #expect(try pair.phone.records().map(\.completed) == [false])
    }

    @Test("9: stopping the ring on the phone leaves the watch's snooze alone")
    func stopAfterZeroOnThePhone() async throws {
        let pair = try await Pair(reachable: false)
        let item = pair.phone.timer()
        let run = try await pair.mirrored(item, startedAgo: 601)
        await pair.watch.link.takeOver(run)
        pair.watch.service.addTime(try pair.watchItem(item), seconds: 300)
        pair.phone.service.stop(item)

        await pair.setReachable(true)

        #expect(pair.phone.store.endedByUser.isEmpty)
        #expect(pair.phone.run(item.id) == nil)
        let finish = try #require(pair.watch.run(item.id)?.finishDate)
        #expect(finish.timeIntervalSinceNow > 290)
        // The history waits for the watch's version.
        #expect(try pair.phone.records().isEmpty)
        #expect(try !pair.phone.logEntries().contains { $0.kind == .stop })
        pair.watch.service.stop(try pair.watchItem(item))
        await pair.watch.transport.deliverQueued()
        #expect(try pair.phone.records().map(\.id) == [run.id])
    }

    @Test("9: a stop before the phone's zero does not end what the watch snoozed after its own")
    func stopOfAPausedRunAfterASnooze() async throws {
        let pair = try await Pair(reachable: false)
        let item = pair.phone.timer()
        let run = try await pair.mirrored(item, startedAgo: 601)
        await pair.watch.link.takeOver(run)
        pair.phone.service.pause(item, at: .now.addingTimeInterval(-301))
        pair.watch.service.addTime(try pair.watchItem(item), seconds: 300)
        pair.phone.service.stop(item)
        #expect(pair.phone.store.endedByUser == [run.id])

        await pair.setReachable(true)
        await pair.syncToPhone()

        #expect(pair.watch.run(item.id)?.isEnded == false)
        // Told so, the phone shows the run and will take its history.
        #expect(pair.phone.store.endedByUser.isEmpty)
        #expect(pair.phone.link.peerRuns().map(\.id) == [run.id])
    }

    // MARK: Chains

    @Test("a chained timer started on both devices stays on the watch only")
    func chainFiredOnBoth() async throws {
        let pair = try await Pair(reachable: false)
        let (first, next) = pair.phone.chain(trigger: .atZero)
        let run = try await pair.mirrored(first, startedAgo: 601)
        await pair.watch.link.takeOver(run)
        pair.phone.service.refresh()
        pair.watch.service.refresh()
        let follower = try #require(pair.phone.run(next.id))
        #expect(pair.watch.run(next.id)?.id == follower.id)

        await pair.setReachable(true)

        #expect(pair.phone.run(first.id) == nil)
        #expect(pair.phone.run(next.id) == nil)
        #expect(pair.watch.run(next.id)?.isEnded == false)
        #expect(Set(pair.phone.link.peerRuns().map(\.id)) == [run.id, follower.id])
    }

    @Test("a chain the phone set off by itself ends when the watch's version is not there yet")
    func chainFiredWhileTheWatchPaused() async throws {
        let pair = try await Pair(reachable: false)
        let (first, next) = pair.phone.chain(trigger: .atZero)
        let run = try await pair.mirrored(first, startedAgo: 601)
        await pair.watch.link.takeOver(run)
        pair.watch.service.pause(try pair.watchItem(first), at: .now.addingTimeInterval(-301))
        pair.phone.service.refresh()
        #expect(pair.phone.run(next.id) != nil)

        await pair.setReachable(true)

        #expect(pair.phone.run(next.id) == nil)
        #expect(pair.watch.run(first.id)?.isPaused == true)
    }

    @Test("a timer the phone's user set off by dismissing stays there until the watch starts its own")
    func chainFiredByDismissing() async throws {
        let pair = try await Pair(reachable: false)
        let (first, next) = pair.phone.chain()
        let run = try await pair.mirrored(first, startedAgo: 601)
        await pair.watch.link.takeOver(run)
        pair.phone.service.stop(first)
        let follower = try #require(pair.phone.run(next.id))

        await pair.setReachable(true)

        #expect(pair.phone.run(first.id) == nil)
        #expect(pair.phone.run(next.id)?.id == follower.id)
        #expect(pair.watch.run(first.id)?.isEnded == false)
        #expect(pair.watch.link.peerRuns().map(\.id) == [follower.id])

        pair.watch.service.stop(try pair.watchItem(first))
        await pair.syncToPhone()

        #expect(pair.watch.run(next.id)?.id == follower.id)
        #expect(pair.phone.run(next.id) == nil)
    }

    @Test("a chain set off by cancelling on the phone goes on there, also if the watch took over an old copy later",
          arguments: [true, false])
    func chainFiredByCancelling(takenOverFirst: Bool) async throws {
        let pair = try await Pair(reachable: false)
        let (first, next) = pair.phone.chain(condition: .always)
        let run = try await pair.mirrored(first, startedAgo: 10)
        if takenOverFirst { await pair.watch.link.takeOver(run) }
        pair.phone.service.stop(first)
        if !takenOverFirst { await pair.watch.link.takeOver(run) }

        await pair.setReachable(true)

        #expect(pair.watch.run(first.id) == nil)
        #expect(pair.watch.run(next.id) == nil)
        #expect(pair.phone.run(next.id)?.isEnded == false)
        #expect(pair.watch.link.peerRuns().map(\.definition.id) == [next.id])
    }

    @Test("a delayed next timer set off on both devices and cancelled on the watch stays on the phone")
    func delayedFollowerCancelledOnTheWatch() async throws {
        let pair = try await Pair(reachable: false)
        let (first, next) = pair.phone.chain(delay: 600)
        let run = try await pair.mirrored(first, startedAgo: 601)
        await pair.watch.link.takeOver(run)
        // The watch's waits for its start when the phone's is set off.
        pair.watch.service.stop(try pair.watchItem(first))
        pair.phone.service.stop(first)
        let follower = try #require(pair.phone.run(next.id))
        #expect(pair.watch.run(next.id)?.id == follower.id)
        pair.watch.service.stop(try pair.watchItem(next))

        await pair.setReachable(true)
        await pair.watch.transport.deliverQueued()

        #expect(pair.phone.run(next.id)?.id == follower.id)
        #expect(pair.phone.run(next.id)?.isEnded == false)
        #expect(pair.watch.link.peerRuns().map(\.id) == [follower.id])
    }

    @Test("cancelling a next timer on the phone while it waits for its start cancels the watch's")
    func delayedFollowerCancelledOnThePhone() async throws {
        let pair = try await Pair(reachable: false)
        let (first, next) = pair.phone.chain(delay: 600, trigger: .atZero)
        let run = try await pair.mirrored(first, startedAgo: 601)
        await pair.watch.link.takeOver(run)
        pair.phone.service.refresh()
        pair.watch.service.refresh()
        let follower = try #require(pair.phone.run(next.id))
        #expect(pair.watch.run(next.id)?.id == follower.id)
        pair.phone.service.stop(next)

        await pair.setReachable(true)
        await pair.syncToPhone()

        #expect(pair.watch.run(next.id) == nil)
        #expect(pair.phone.run(next.id) == nil)
        #expect(pair.phone.store.endedByUser == [follower.id])
        #expect(pair.watch.run(first.id)?.isEnded == false)
    }

    @Test("cancelling a next timer on the phone also counts for a watch that has yet to notice its zero")
    func followerCancelledWhileTheWatchSlept() async throws {
        let pair = try await Pair(reachable: false)
        let (first, next) = pair.phone.chain(trigger: .atZero)
        let run = try await pair.mirrored(first, startedAgo: 601)
        await pair.watch.link.takeOver(run)
        pair.phone.service.refresh()
        let follower = try #require(pair.phone.run(next.id))
        pair.phone.service.stop(next)
        #expect(pair.watch.run(next.id) == nil)

        await pair.syncToWatch()
        pair.watch.service.refresh()
        await pair.syncToPhone()

        #expect(pair.watch.run(next.id) == nil)
        #expect(pair.phone.store.endedByUser == [follower.id])
        #expect(pair.watch.run(first.id)?.isEnded == false)
    }

    @Test("a run cancelled on the phone sets off no chain on a watch that slept past its zero")
    func sourceCancelledWhileTheWatchSlept() async throws {
        let pair = try await Pair(reachable: false)
        let (first, next) = pair.phone.chain(trigger: .atZero)
        let run = try await pair.mirrored(first, startedAgo: 601)
        await pair.watch.link.takeOver(run)
        pair.phone.service.stop(first, at: .now.addingTimeInterval(-10))

        await pair.syncToWatch()
        pair.watch.service.refresh()

        #expect(pair.watch.run(first.id) == nil)
        #expect(pair.watch.run(next.id) == nil)
        #expect(pair.phone.run(next.id) == nil)
    }

    @Test("taking over a run whose chain has fired leaves the next timer on the phone")
    func takeOverAfterTheChainFired() async throws {
        let pair = try await Pair()
        let (first, next) = pair.phone.chain(trigger: .atZero)
        pair.phone.service.start(first, at: .now.addingTimeInterval(-601))
        pair.phone.service.refresh()
        let run = try await pair.mirroredRun(of: first)

        await pair.watch.link.takeOver(run)
        await pair.settle()
        pair.watch.service.refresh()

        #expect(pair.phone.run(first.id) == nil)
        #expect(pair.phone.run(next.id)?.isEnded == false)
        #expect(pair.watch.run(next.id) == nil)
    }

    // MARK: Conflict rules, continued

    @Test("10: a taken-over run stopped on the watch still cancels the phone's alarm")
    func watchStopBeforePhoneHears() async throws {
        let pair = try await Pair(reachable: false)
        let (item, run) = try await pair.phoneRun()
        await pair.watch.link.takeOver(run)
        let watchItem = try #require(pair.watch.service.item(id: item.id))
        pair.watch.service.stop(watchItem)
        pair.phone.effect.clear()

        await pair.watch.transport.deliverQueued()

        #expect(pair.phone.run(item.id) == nil)
        #expect(pair.phone.effect.events == [.init(change: .reset, timerID: item.id, runID: nil)])
        #expect(try pair.phone.records().map(\.id) == [run.id])
        await pair.syncToPhone()
        #expect(pair.phone.link.peerRuns().isEmpty)
    }

    @Test("10: the end of a taken-over run releases the phone's even if it arrives before the claim")
    func endedBeforeTheClaim() async throws {
        let pair = try await Pair(reachable: false)
        let (item, run) = try await pair.phoneRun()
        await pair.watch.link.takeOver(run)
        pair.phone.service.addTime(item, seconds: 60)
        pair.watch.service.stop(try pair.watchItem(item))
        let ended = try #require(pair.watch.transport.queued.last)

        await pair.watch.transport.deliver(ended)
        #expect(pair.phone.run(item.id) == nil)
        await pair.watch.transport.deliverQueued()

        #expect(try pair.phone.records().map(\.id) == [run.id])
        #expect(Set(try pair.phone.logEntries().map(\.kind)) == [.start, .cancel])
    }

    @Test("11: a timer edited or deleted on the phone keeps its watch run until it ends")
    func editedAndDeletedDuringAWatchRun() async throws {
        let pair = try await Pair()
        let item = pair.phone.timer("Eggs")
        let timerID = item.id
        await pair.syncToWatch()
        let watchItem = try #require(pair.watch.service.item(id: timerID))
        pair.watch.service.start(watchItem)

        var definition = item.definition
        definition.name = "Soft eggs"
        pair.phone.service.update(item, definition: definition)
        await pair.syncToWatch()
        #expect(pair.watch.run(timerID)?.definition.name == "Eggs")
        #expect(pair.watch.service.item(id: timerID)?.definition.name == "Soft eggs")

        pair.phone.service.delete(item)
        await pair.syncToWatch()
        // Built after the deletion was complete.
        let data = try #require(pair.phone.transport.contexts.last)
        guard case .snapshot(let snapshot) = try SyncEnvelope.decode(data) else {
            Issue.record("Not a snapshot")
            return
        }
        #expect(snapshot.library?.timers.isEmpty == true)
        #expect(pair.watch.run(timerID)?.isEnded == false)

        pair.watch.service.stop(watchItem)
        pair.phone.link.publish()
        await pair.syncToWatch()
        #expect(pair.watch.service.item(id: timerID) == nil)
    }

    @Test("13: an ended watch run arrives once, with its laps, after two deliveries in reverse order")
    func endedRunWithLaps() async throws {
        let pair = try await Pair()
        let item = pair.phone.timer()
        await pair.syncToWatch()
        let watchItem = try #require(pair.watch.service.item(id: item.id))
        pair.watch.service.start(watchItem)
        for _ in 1...3 { pair.watch.service.lap(watchItem) }
        pair.watch.service.stop(watchItem)
        let run = try #require(pair.watch.run(item.id))
        #expect(try endedRuns(pair.watch.transport.queued).map(\.run.id) == [run.id])

        let events = pair.watch.service.endedChunks(of: run).flatMap(\.events)
        let chunks = SyncEndedRun.chunks(run: run, events: events, size: 2)
        #expect(chunks.count == 3)
        let messages = try chunks.reversed().map { try SyncEnvelope.encode(.ended($0)) }
        for data in messages + messages { await pair.watch.transport.deliver(data) }

        let records = try pair.phone.records()
        #expect(records.map(\.id) == [run.id])
        #expect(records.first?.laps?.map(\.index) == [1, 2, 3])
        let imported = try pair.phone.logEntries().map(\.id)
        #expect(imported.count == 5)
        #expect(Set(imported) == Set(try pair.watch.logEntries().map(\.id)))
        #expect(pair.phone.service.activeItems().isEmpty)
    }

    @Test("13: a snoozed run that ends again replaces its record")
    func snoozedRunEndsAgain() async throws {
        let pair = try await Pair()
        let item = pair.phone.timer(seconds: 60, overcount: false)
        await pair.syncToWatch()
        let watchItem = try #require(pair.watch.service.item(id: item.id))
        pair.watch.service.start(watchItem, at: .now.addingTimeInterval(-90))
        pair.watch.service.refresh()
        let first = try #require(pair.watch.run(item.id)?.endedAt)
        pair.watch.service.addTime(watchItem, seconds: 60)
        pair.watch.service.stop(watchItem)
        let last = try #require(pair.watch.run(item.id)?.endedAt)

        await pair.watch.transport.deliverQueued()

        let records = try pair.phone.records()
        #expect(records.count == 1)
        let endedAt = try #require(records.first?.endedAt)
        #expect(last > first)
        #expect(abs(endedAt.timeIntervalSince(last)) < 0.001)
    }

    @Test("13: laps taken back or deleted on the watch leave the phone's history too")
    func lapsUndoneOnTheWatch() async throws {
        let pair = try await Pair()
        let item = pair.phone.service.create(TimerDefinition(name: "Track", kind: .stopwatch, countIn: CountIn(seconds: 0)))
        let start = Date.now.addingTimeInterval(-60)
        pair.phone.service.start(item, at: start)
        for seconds: TimeInterval in [10, 20, 30] { pair.phone.service.lap(item, at: start.addingTimeInterval(seconds)) }
        let run = try await pair.mirroredRun(of: item)
        await pair.watch.link.takeOver(run)
        await pair.settle()
        let watchItem = try pair.watchItem(item)

        // The second lap becomes number 1.
        pair.watch.service.deleteLap(watchItem, index: 1)
        pair.watch.service.undoLastLap(watchItem)
        pair.watch.service.stop(watchItem)
        await pair.watch.transport.deliverQueued()

        let entries = try pair.phone.logEntries().filter { $0.kind == .lap }
        #expect(entries.count == 1)
        #expect(entries.allSatisfy { abs($0.elapsed - 20) < 0.001 })
        #expect(try pair.phone.records().first?.laps?.map(\.index) == [1])
    }

    @Test("13: an ended run the phone user stopped is ignored")
    func endedRunStoppedOnThePhone() async throws {
        let pair = try await Pair()
        let item = pair.watch.timer()
        pair.watch.service.start(item)
        let run = try #require(pair.watch.run(item.id))
        pair.watch.service.stop(item)
        pair.phone.store.noteEndedByUser(run.id)

        await pair.watch.transport.deliverQueued()

        #expect(try pair.phone.records().isEmpty)
        #expect(try pair.phone.logEntries().isEmpty)
    }

    // MARK: Ownership

    @Test("a takeover of a finished run releases it on the phone")
    func takeOverOfAFinishedRun() async throws {
        let pair = try await Pair()
        let item = pair.phone.timer(seconds: 60, overcount: false)
        // Ten seconds past zero, but the phone has not noticed yet.
        pair.phone.service.start(item, at: .now.addingTimeInterval(-70))
        await pair.syncToWatch()
        let run = try #require(pair.watch.link.peerRuns().first)
        pair.phone.service.refresh()
        #expect(pair.phone.run(item.id)?.isEnded == true)

        let taken = await pair.watch.link.takeOver(run)
        await pair.settle()

        #expect(taken)
        #expect(pair.phone.run(item.id) == nil)
        #expect(pair.phone.effect.changes(of: item.id).last == .reset)
        #expect(try pair.phone.records().map(\.id) == [run.id])
    }

    @Test("taking over a member of a finish-together group starts no waiting member early", arguments: [false, true])
    func takeOverFromAGroup(paused: Bool) async throws {
        let pair = try await Pair()
        let potatoes = pair.phone.timer("Potatoes", seconds: 1800)
        let peas = pair.phone.timer("Peas", seconds: 300)
        pair.phone.service.perform(.finishTogether, on: [potatoes, peas])
        let planned = try #require(pair.phone.run(peas.id))
        if paused {
            pair.phone.service.pause(potatoes)
            #expect(pair.phone.run(peas.id)?.isHeld == true)
        }
        let run = try await pair.mirroredRun(of: potatoes)

        await pair.watch.link.takeOver(run)
        await pair.settle()

        #expect(pair.phone.run(potatoes.id) == nil)
        let left = try #require(pair.phone.run(peas.id))
        #expect(!left.isPaused)
        #expect(left.startDelay == planned.startDelay)
        let before = try #require(planned.finishDate), after = try #require(left.finishDate)
        #expect(after >= before.addingTimeInterval(-0.001))
        #expect(after.timeIntervalSince(before) < 30)
    }

    @Test("a waiting group member changed after the takeover of another keeps its planned start")
    func changeAfterTakeOverFromAGroup() async throws {
        let pair = try await Pair()
        let potatoes = pair.phone.timer("Potatoes", seconds: 1800)
        let peas = pair.phone.timer("Peas", seconds: 300)
        pair.phone.service.perform(.finishTogether, on: [potatoes, peas])
        let planned = try #require(pair.phone.run(peas.id)?.finishDate)
        let run = try await pair.mirroredRun(of: potatoes)
        await pair.watch.link.takeOver(run)
        await pair.settle()

        pair.phone.service.addTime(peas, seconds: 60)
        let extended = try #require(pair.phone.run(peas.id)?.finishDate)
        #expect(abs(extended.timeIntervalSince(planned) - 60) < 0.001)

        pair.phone.service.pause(peas)
        pair.phone.service.resume(peas)
        let resumed = try #require(pair.phone.run(peas.id)?.finishDate)
        #expect(resumed >= extended.addingTimeInterval(-0.001))
    }

    @Test("members held by another paused member stay with it after a takeover")
    func takeOverWhileAnotherMemberHolds() async throws {
        let pair = try await Pair()
        let potatoes = pair.phone.timer("Potatoes", seconds: 1800)
        let roast = pair.phone.timer("Roast", seconds: 1800)
        let peas = pair.phone.timer("Peas", seconds: 300)
        pair.phone.service.perform(.finishTogether, on: [potatoes, roast, peas])
        pair.phone.service.pause(roast)
        let run = try await pair.mirroredRun(of: potatoes)
        await pair.watch.link.takeOver(run)
        await pair.settle()
        #expect(pair.phone.run(peas.id)?.isHeld == true)

        pair.phone.service.resume(roast)

        let left = try #require(pair.phone.run(peas.id)?.finishDate)
        let end = try #require(pair.phone.run(roast.id)?.finishDate)
        #expect(abs(left.timeIntervalSince(end)) < 0.001)
    }

    @Test("a mirrored phone run never reaches the watch's side effects")
    func mirroredPhoneRun() async throws {
        let pair = try await Pair()
        let (item, run) = try await pair.phoneRun()
        pair.phone.service.pause(item)
        pair.phone.service.resume(item)
        await pair.syncToWatch()
        pair.watch.service.refresh()

        #expect(pair.watch.link.peerRuns().map(\.id) == [run.id])
        #expect(pair.watch.effect.events.isEmpty)
        #expect(pair.watch.effect.ticked.isEmpty)
        #expect(try pair.watch.service.startedItems().isEmpty)
    }

    @Test("a mirrored watch run is never among the phone's active items")
    func mirroredWatchRun() async throws {
        let pair = try await Pair()
        let item = pair.watch.timer()
        pair.watch.service.start(item)
        let run = try #require(pair.watch.run(item.id))
        await pair.syncToPhone()
        pair.phone.service.refresh()

        #expect(pair.phone.link.peerRuns().map(\.id) == [run.id])
        #expect(pair.phone.service.activeItems().isEmpty)
        #expect(pair.phone.effect.events.isEmpty)
        #expect(pair.phone.effect.ticked.isEmpty)
    }

    @Test("a stop asked for by the phone still reaches its history")
    func remoteStop() async throws {
        let pair = try await Pair()
        let item = pair.watch.timer()
        pair.watch.service.start(item)
        let run = try #require(pair.watch.run(item.id))
        await pair.syncToPhone()

        let done = await pair.phone.link.perform(.stop(runID: run.id))
        await pair.watch.transport.deliverQueued()

        #expect(done)
        #expect(pair.phone.store.endedByUser.isEmpty)
        #expect(try pair.phone.records().map(\.id) == [run.id])
        #expect(pair.phone.link.peerRuns().isEmpty)
    }

    @Test("a run that ended at zero can still be dismissed and snoozed from the other device", arguments: [SyncDevice.phone, .watch])
    func commandsOnAFinishedRun(ownedBy device: SyncDevice) async throws {
        let pair = try await Pair()
        let owner = device == .phone ? pair.phone : pair.watch
        let other = device == .phone ? pair.watch : pair.phone
        func finished(_ name: String) async throws -> (timerID: UUID, runID: UUID) {
            let item = owner.timer(name, seconds: 60, overcount: false)
            owner.service.start(item, at: .now.addingTimeInterval(-70))
            await owner.link.settle()
            await owner.transport.deliverContext()
            owner.service.refresh()
            let run = try #require(owner.run(item.id))
            #expect(run.endReason == .finished)
            #expect(other.link.peerRuns().contains { $0.id == run.id })
            return (item.id, run.id)
        }

        let dismissed = try await finished("Tea")
        #expect(await other.link.perform(.stop(runID: dismissed.runID)))
        #expect(owner.run(dismissed.timerID) == nil)
        #expect(owner.effect.changes(of: dismissed.timerID).last == .reset)

        let snoozed = try await finished("Eggs")
        #expect(await other.link.perform(.addTime(runID: snoozed.runID, seconds: 300)))
        let finish = try #require(owner.run(snoozed.timerID)?.finishDate)
        #expect(finish.timeIntervalSinceNow > 290)
        #expect(other.link.failure == nil)
    }

    @Test("a late resume or +N never puts the new zero in the past")
    func lateCommandsStillAlert() throws {
        let phone = try Device(.phone)
        let now = Date.now
        let paused = phone.timer("Paused", seconds: 60)
        phone.service.start(paused, at: now.addingTimeInterval(-100))
        phone.service.pause(paused, at: now.addingTimeInterval(-44))
        let over = phone.timer("Over", seconds: 60)
        phone.service.start(over, at: now.addingTimeInterval(-70))
        let pausedID = try #require(phone.run(paused.id)?.id), overID = try #require(phone.run(over.id)?.id)

        // Four seconds were left, and the tap took five to arrive.
        let resumed = phone.service.apply(
            SyncCommand(action: .resume(runID: pausedID), issuedAt: now.addingTimeInterval(-5)), store: phone.store, now: now)
        let extended = phone.service.apply(
            SyncCommand(action: .addTime(runID: overID, seconds: 5), issuedAt: now.addingTimeInterval(-8)), store: phone.store, now: now)

        #expect(resumed == .applied)
        #expect(extended == .applied)
        let first = try #require(phone.run(paused.id)?.finishDate), second = try #require(phone.run(over.id)?.finishDate)
        #expect(abs(first.timeIntervalSince(now) - 4) < 0.001)
        #expect(abs(second.timeIntervalSince(now) - 5) < 0.001)
    }

    @Test("a resume in time still counts from the tap")
    func resumeCountsFromTheTap() throws {
        let phone = try Device(.phone)
        let now = Date.now
        let item = phone.timer(seconds: 60)
        phone.service.start(item, at: now.addingTimeInterval(-50))
        phone.service.pause(item, at: now.addingTimeInterval(-40))
        let runID = try #require(phone.run(item.id)?.id)

        _ = phone.service.apply(
            SyncCommand(action: .resume(runID: runID), issuedAt: now.addingTimeInterval(-3)), store: phone.store, now: now)

        let finish = try #require(phone.run(item.id)?.finishDate)
        #expect(abs(finish.timeIntervalSince(now) - 47) < 0.001)
    }

    @Test("a pause tapped just before zero does not undo a zero that has rung meanwhile")
    func latePauseAfterZero() throws {
        let phone = try Device(.phone)
        let now = Date.now
        let item = phone.timer(seconds: 60)
        // The app was suspended: nothing has logged the zero.
        phone.service.start(item, at: now.addingTimeInterval(-61))
        let runID = try #require(phone.run(item.id)?.id)

        let outcome = phone.service.apply(
            SyncCommand(action: .pause(runID: runID), issuedAt: now.addingTimeInterval(-3)), store: phone.store, now: now)

        #expect(outcome == .applied)
        let run = try #require(phone.run(item.id))
        #expect(run.isPaused)
        #expect(run.snapshot(at: now).isOvertime)
    }

    @Test("releasing sends .reset without a run and writes no history")
    func release() async throws {
        let phone = try Device(.phone)
        let item = phone.timer()
        phone.service.start(item)
        let run = try #require(phone.run(item.id))
        let logs = try phone.logEntries().count
        phone.effect.clear()

        phone.service.releaseRuns([run.id])

        #expect(phone.effect.events == [.init(change: .reset, timerID: item.id, runID: nil)])
        #expect(phone.run(item.id) == nil)
        #expect(try phone.logEntries().count == logs)
        #expect(try phone.records().isEmpty)
        #expect(phone.store.endedByUser.isEmpty)
    }

    @Test("taking over sends .edited, keeps the run id and refuses a running timer")
    func takeOver() throws {
        let watch = try Device(.watch)
        let definition = TimerDefinition(name: "Tea", kind: .countdown(600))
        let run = TimerRun(definition: definition, defaultCountIn: CountIn(seconds: 0), startedAt: .now)

        #expect(watch.service.takeOver(run))
        #expect(watch.effect.events == [.init(change: .edited, timerID: definition.id, runID: run.id)])

        let other = TimerRun(definition: definition, defaultCountIn: CountIn(seconds: 0), startedAt: .now)
        #expect(!watch.service.takeOver(other))
        #expect(watch.run(definition.id)?.id == run.id)
        #expect(watch.effect.events.count == 1)
    }

    @Test("a library update keeps active timers and the watch's own")
    func applyingALibrary() throws {
        let watch = try Device(.watch)
        func library(_ timers: [TimerDefinition]) -> SyncLibrary {
            SyncLibrary(timers: timers, defaultCountIn: CountIn(seconds: 0), quickAdd: [60], hapticsEnabled: true)
        }
        let idle = TimerDefinition(name: "Tea", kind: .countdown(600))
        let running = TimerDefinition(name: "Eggs", kind: .countdown(400))
        watch.service.applyLibrary(library([idle, running]), store: watch.store)
        let quick = watch.timer("Quick")
        let item = try #require(watch.service.item(id: running.id))
        watch.service.start(item)

        watch.service.applyLibrary(library([]), store: watch.store)

        #expect(watch.service.item(id: idle.id) == nil)
        #expect(watch.run(running.id)?.isEnded == false)
        #expect(watch.service.item(id: quick.id) != nil)
    }

    // MARK: Link

    @Test("an unreachable command fails and changes nothing")
    func unreachableCommand() async throws {
        let pair = try await Pair(reachable: false)
        let (item, run) = try await pair.phoneRun()
        let before = pair.phone.run(item.id)

        let done = await pair.watch.link.perform(.pause(runID: run.id))

        #expect(!done)
        #expect(pair.watch.link.failure == .notReachable)
        #expect(pair.watch.link.pending.isEmpty)
        #expect(pair.phone.run(item.id) == before)
        #expect(pair.watch.link.peerRuns().map(\.isPaused) == [false])
        #expect(pair.watch.transport.queued.isEmpty)

        await pair.setReachable(true)
        let retried = await pair.watch.link.perform(.pause(runID: run.id))
        #expect(retried)
        #expect(pair.watch.link.failure == nil)
    }

    @Test("a send that never answers times out")
    func timeout() async throws {
        let pair = try await Pair()
        let (_, run) = try await pair.phoneRun()
        pair.watch.transport.hangs = true

        let done = await pair.watch.link.perform(.pause(runID: run.id), timeout: .milliseconds(50))

        #expect(!done)
        #expect(pair.watch.link.failure == .notReachable)
        #expect(pair.watch.link.pending.isEmpty)
    }

    @Test("an unknown message version flags the peer until a readable message arrives")
    func unsupportedVersion() async throws {
        let pair = try await Pair()
        let mirror = pair.watch.store.mirror
        let future = Data(#"{"version":2,"message":{"hologram":{}}}"#.utf8)

        let answer = await pair.phone.transport.deliver(future)

        #expect(pair.watch.link.isPeerOutdated)
        #expect(pair.watch.store.mirror == mirror)
        guard case .reply(let reply) = try SyncEnvelope.decode(try #require(answer)) else {
            Issue.record("Not a reply")
            return
        }
        #expect(reply.outcome == .unsupportedVersion)

        // Noise is ignored and says nothing about the peer.
        let noise = await pair.phone.transport.deliver(Data("noise".utf8))
        #expect(noise == nil)
        #expect(pair.watch.link.isPeerOutdated)

        pair.phone.link.publish()
        await pair.syncToWatch()
        #expect(!pair.watch.link.isPeerOutdated)
    }

    @Test("an ended run waits for activation, then is queued once")
    func endedRunBeforeActivation() throws {
        let watch = try Device(.watch)
        let item = watch.timer()
        watch.service.start(item)
        let run = try #require(watch.run(item.id))
        watch.service.stop(item)
        #expect(watch.transport.queued.isEmpty)
        #expect(watch.store.pendingEnded.map(\.run.id) == [run.id])

        watch.link.activate()
        watch.link.transportStateChanged()

        #expect(try endedRuns(watch.transport.queued).map(\.run.id) == [run.id])
        #expect(watch.store.pendingEnded.isEmpty)
    }

    @Test("a phone restored from a backup is still listened to")
    func restoredPhone() async throws {
        let pair = try await Pair()
        let (item, _) = try await pair.phoneRun()
        // The backup is from when the phone had sent little; the watch has seen more.
        pair.phone.defaults.set(3, forKey: "sync.sequence")
        try await Task.sleep(for: .milliseconds(5))

        pair.phone.service.pause(item)
        await pair.syncToWatch()

        #expect(pair.watch.link.peerRuns().map(\.isPaused) == [true])
    }

    @Test("the watch's own commands wake no complication")
    func commandsWakeNoComplication() async throws {
        let pair = try await Pair()
        let (item, run) = try await pair.phoneRun()
        pair.phone.transport.canWakeComplication = true

        #expect(await pair.watch.link.perform(.pause(runID: run.id)))
        await pair.settle()
        #expect(pair.phone.transport.complications.isEmpty)

        pair.phone.service.resume(item)
        await pair.settle()
        #expect(pair.phone.transport.complications.count == 1)
    }

    @Test("a watch snapshot updates the phone's board but not its widgets")
    func watchSnapshotOnThePhone() async throws {
        let pair = try await Pair()
        let item = pair.watch.timer()
        pair.watch.service.start(item)
        await pair.settle()
        var changes = 0
        pair.phone.link.onPeerChange = { changes += 1 }
        pair.phone.service.reloadWidgets()
        let written = WidgetSnapshot.read().updatedAt

        await pair.watch.transport.deliverContext()

        #expect(changes == 1)
        #expect(pair.phone.link.peerRuns().map(\.definition.id) == [item.id])
        #expect(WidgetSnapshot.read().updatedAt == written)
    }

    @Test("a burst of phone changes wakes the complication once")
    func complication() async throws {
        let pair = try await Pair()
        pair.phone.transport.canWakeComplication = true
        let item = pair.phone.timer()
        await pair.settle()
        // Editing the library is not worth a wake-up.
        #expect(pair.phone.transport.complications.isEmpty)
        let contexts = pair.phone.transport.contexts.count

        pair.phone.service.start(item)
        pair.phone.service.pause(item)
        await pair.settle()

        #expect(pair.phone.transport.complications.count == 1)
        #expect(pair.phone.transport.contexts.count == contexts + 1)
    }
}
