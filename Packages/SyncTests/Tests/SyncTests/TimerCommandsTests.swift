import Foundation
import Testing
import TimerKit
@testable import SyncCore

/// Serialized: `AppGroup.defaults`, which the service writes, is process-wide.
@MainActor
@Suite(.serialized)
struct TimerCommandsTests {
    private func commands(_ device: Device) async throws -> TimerCommands {
        try await TimerCommands(service: device.service)
    }

    private func started(_ device: Device, _ item: TimerItem, ago: TimeInterval) {
        device.service.start(item, at: .now.addingTimeInterval(-ago))
    }

    private func finishDate(_ device: Device, _ item: TimerItem) throws -> Date {
        try #require(device.run(item.id)?.finishDate)
    }

    // MARK: Starting

    @Test func startStartsAnIdleTimerAndKeepsARunningOne() async throws {
        let phone = try Device(.phone)
        let item = phone.timer()
        let commands = try await commands(phone)

        _ = try await commands.start(commands.target(item.id))
        let first = try #require(phone.run(item.id))
        _ = try await commands.start(commands.target(item.id))

        #expect(phone.run(item.id)?.id == first.id)
        #expect(phone.run(item.id)?.clock.startedAt == first.clock.startedAt)
    }

    @Test func startResumesAPausedTimer() async throws {
        let phone = try Device(.phone)
        let item = phone.timer()
        started(phone, item, ago: 100)
        phone.service.pause(item)
        let run = try #require(phone.run(item.id))
        let commands = try await commands(phone)

        _ = try await commands.start(commands.target(item.id))

        #expect(phone.run(item.id)?.id == run.id)
        #expect(phone.run(item.id)?.isPaused == false)
    }

    @Test func startingTellsTheStartingDeviceOnce() async throws {
        let pair = try await Pair()
        let item = pair.phone.timer()
        pair.phone.service.peer = pair.phone.link
        await pair.syncToWatch()
        pair.phone.effect.clear()
        pair.watch.effect.clear()
        let commands = try await commands(pair.phone)

        _ = try await commands.start(commands.target(item.id))
        await pair.syncToWatch()

        #expect(pair.phone.effect.changes(of: item.id).filter { $0 == .started }.count == 1)
        #expect(!pair.watch.effect.changes(of: item.id).contains(.started))
    }

    @Test(arguments: [MissingAlerts.notAsked, .denied, nil])
    func theAnswerSaysWhyATimerWouldStaySilent(missing: MissingAlerts?) async throws {
        let phone = try Device(.phone)
        phone.service.missingAlerts = { missing }
        let item = phone.timer()
        let commands = try await commands(phone)

        let sentence = try await commands.start(commands.target(item.id))
        let stopwatch = try await commands.startStopwatch().sentence

        #expect(sentence.contains("allow alerts") == (missing == .notAsked))
        #expect(sentence.contains("in Settings") == (missing == .denied))
        #expect(!stopwatch.contains("silent"))
    }

    @Test func aQuickCountdownReusesAnIdleOne() async throws {
        let phone = try Device(.phone)
        let commands = try await commands(phone)
        let first = try await commands.startCountdown(90, label: "Egg").item
        _ = try await commands.stop(commands.target(first.id))
        let count = phone.service.allItems().count

        let second = try await commands.startCountdown(90, label: "Egg").item

        #expect(second.id == first.id)
        #expect(second.isActive)
        #expect(phone.service.allItems().count == count)
    }

    @Test func aTimerRunningOnTheWatchIsNotStartedASecondTime() async throws {
        let pair = try await Pair()
        pair.phone.service.peer = pair.phone.link
        let commands = try await commands(pair.phone)
        let quick = try await commands.startCountdown(90, label: "Egg").item
        let preset = TimerDefinition(name: "Tea", kind: .countdown(180), countIn: CountIn(seconds: 0))
        let tea = pair.phone.service.startPreset(preset)
        for item in [quick, tea] {
            let run = try await pair.mirroredRun(of: item)
            #expect(await pair.watch.link.takeOver(run))
        }
        await pair.settle()
        await pair.syncToPhone()

        let secondQuick = try await commands.startCountdown(90, label: "Egg").item
        let secondTea = pair.phone.service.startPreset(preset)

        #expect(secondQuick.id != quick.id)
        #expect(secondTea.id != tea.id)
    }

    // MARK: Finding

    @Test func severalRunningTimersAreOfferedSoonestFirst() async throws {
        let phone = try Device(.phone)
        let watchful = phone.service.create(TimerDefinition(name: "Run", kind: .stopwatch, countIn: CountIn(seconds: 0)))
        let long = phone.timer("Long", seconds: 600)
        let short = phone.timer("Short", seconds: 60)
        for item in [watchful, long, short] { started(phone, item, ago: 1) }
        let commands = try await commands(phone)

        #expect(try commands.onlyTarget(for: .stop) == nil)
        #expect(commands.targets(for: .stop).map(\.id) == [short.id, long.id, watchful.id])
    }

    @Test func nothingRunningSaysWhatIsMissing() async throws {
        let phone = try Device(.phone)
        _ = phone.timer()
        let commands = try await commands(phone)

        #expect(throws: TimerCommands.Failure.noneRunning) { try commands.onlyTarget(for: .pause) }
        #expect(throws: TimerCommands.Failure.nonePaused) { try commands.onlyTarget(for: .resume) }
        #expect(throws: TimerCommands.Failure.noStopwatch) { try commands.onlyTarget(for: .lap) }
    }

    @Test func aDeletedTimerIsReportedAsGone() async throws {
        let phone = try Device(.phone)
        let item = phone.timer()
        let id = item.id
        phone.service.delete(item)
        let commands = try await commands(phone)

        #expect(throws: TimerCommands.Failure.timerNotFound) { try commands.target(id) }
    }

    @Test func anArchivedTimerCannotBeStarted() async throws {
        let phone = try Device(.phone)
        let item = phone.timer()
        phone.service.setArchived(item, true)
        let commands = try await commands(phone)

        #expect(throws: TimerCommands.Failure.timerNotFound) { try commands.target(item.id) }
    }

    // MARK: Changing

    @Test func stopClearsATimerThatJustFinished() async throws {
        let phone = try Device(.phone)
        let item = phone.timer(seconds: 60, overcount: false)
        started(phone, item, ago: 120)
        let commands = try await commands(phone)
        let target = try #require(try commands.onlyTarget(for: .stop))

        _ = try await commands.stop(target)

        #expect(phone.run(item.id) == nil)
    }

    @Test func addingTimeSnoozesAFinishedTimer() async throws {
        let phone = try Device(.phone)
        let item = phone.timer(seconds: 60, overcount: false)
        started(phone, item, ago: 120)
        let commands = try await commands(phone)
        let target = try #require(try commands.onlyTarget(for: .addTime))

        _ = try await commands.addTime(60, to: target)

        #expect(phone.run(item.id)?.isEnded == false)
        #expect(abs(try finishDate(phone, item).timeIntervalSinceNow - 60) < 5)
    }

    @Test func theDurationCanBeMadeLongerAndShorter() async throws {
        let phone = try Device(.phone)
        let item = phone.timer(seconds: 600)
        started(phone, item, ago: 100)
        let commands = try await commands(phone)

        _ = try await commands.setDuration(900, of: commands.target(item.id))
        #expect(phone.run(item.id)?.timeline.duration == 900)

        _ = try await commands.setDuration(300, of: commands.target(item.id))
        #expect(phone.run(item.id)?.timeline.duration == 300)
        #expect(abs(try finishDate(phone, item).timeIntervalSinceNow - 200) < 5)

        await #expect(throws: TimerCommands.Failure.alreadyLonger("Tea")) {
            try await commands.setDuration(50, of: commands.target(item.id))
        }
        #expect(phone.run(item.id)?.timeline.duration == 300)
    }

    @Test func moreTimeSnoozesARingingTimer() async throws {
        let phone = try Device(.phone)
        let item = phone.timer(seconds: 600, overcount: false)
        started(phone, item, ago: 620)
        let commands = try await commands(phone)

        _ = try await commands.setDuration(900, of: commands.current(item.id))

        #expect(phone.run(item.id)?.isEnded == false)
        #expect(abs(try finishDate(phone, item).timeIntervalSinceNow - 300) < 5)
    }

    @Test func anEndlessTimerCanBeMadeLongerThanARound() async throws {
        let phone = try Device(.phone)
        var definition = TimerDefinition(name: "Round", kind: .countdown(60), countIn: CountIn(seconds: 0))
        definition.repeatMode = .forever
        let item = phone.service.create(definition)
        started(phone, item, ago: 10)
        let commands = try await commands(phone)

        _ = try await commands.setDuration(360, of: commands.target(item.id))

        let remaining = try #require(phone.run(item.id)?.snapshot(at: .now).segmentRemaining)
        #expect(abs(remaining - 350) < 5)
        await #expect(throws: TimerCommands.Failure.onlyCountdowns("Round")) {
            try await commands.setDuration(30, of: commands.target(item.id))
        }
    }

    @Test func pausingStopwatchesLeavesTheWatchsRunning() async throws {
        let pair = try await Pair()
        pair.phone.service.peer = pair.phone.link
        let theirs = pair.watch.service.create(TimerDefinition(name: "Swim", kind: .stopwatch, countIn: CountIn(seconds: 0)))
        pair.watch.service.start(theirs)
        let mine = pair.phone.service.create(TimerDefinition(name: "Run", kind: .stopwatch, countIn: CountIn(seconds: 0)))
        pair.phone.service.start(mine)
        await pair.syncToPhone()
        let commands = try await commands(pair.phone)

        try await commands.pauseStopwatches()

        #expect(pair.phone.run(mine.id)?.isPaused == true)
        #expect(pair.watch.run(theirs.id)?.isPaused == false)
    }

    // MARK: The other device

    @Test func aTimerOnTheWatchIsFoundAndPausedThere() async throws {
        let pair = try await Pair()
        pair.phone.service.peer = pair.phone.link
        let item = pair.watch.timer("Watch tea")
        pair.watch.service.start(item)
        await pair.syncToPhone()
        let commands = try await commands(pair.phone)

        let target = try #require(try commands.onlyTarget(for: .pause))
        #expect(target.isRemote)
        #expect(target.name == "Watch tea")
        _ = try await commands.pause(target)

        #expect(pair.watch.run(item.id)?.isPaused == true)
    }

    @Test func anUnreachableWatchIsReported() async throws {
        let pair = try await Pair()
        pair.phone.service.peer = pair.phone.link
        let item = pair.watch.timer("Watch tea")
        pair.watch.service.start(item)
        await pair.syncToPhone()
        await pair.setReachable(false)
        let commands = try await commands(pair.phone)
        let target = try #require(try commands.onlyTarget(for: .pause))

        await #expect(throws: TimerCommands.Failure.peerUnreachable("Watch tea")) {
            try await commands.pause(target)
        }
        #expect(pair.watch.run(item.id)?.isPaused == false)
    }

    @Test func stoppingAllGoesOnPastOneThatCannotBeReached() async throws {
        let pair = try await Pair()
        pair.phone.service.peer = pair.phone.link
        let theirs = pair.watch.timer("Watch tea")
        pair.watch.service.start(theirs)
        await pair.syncToPhone()
        await pair.setReachable(false)
        let mine = pair.phone.timer("Eggs")
        pair.phone.service.start(mine)
        let commands = try await commands(pair.phone)

        await #expect(throws: TimerCommands.Failure.peerUnreachable("Watch tea")) {
            try await commands.stopAll([theirs.id, mine.id])
        }
        #expect(pair.phone.run(mine.id)?.isEnded != false)
    }
}
