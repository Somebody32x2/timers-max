import Foundation
import TimerKit

/// The other device of the iPhone and watch pair, as far as commands need it.
@MainActor
protocol TimerPeer: AnyObject {
    /// Returns once the link to the other device is up or known to be missing, and its newest
    /// state was asked for: after about 4 s at most, and at once when there is no paired device.
    func ready() async
    /// The other device's runs, as shown here.
    func peerRuns(now: Date) -> [TimerRun]
    /// False if the other device could not be reached or refused.
    func perform(_ action: SyncCommand.Action) async -> Bool
}

/// Everything Siri, Shortcuts, widgets and controls can do with timers. Each intent calls one of
/// these, so an action exists once and always answers with the same sentence.
@MainActor
struct TimerCommands {
    enum Action: Sendable { case pause, resume, stop, addTime, lap, timeLeft }

    enum Failure: Error, Equatable, CustomLocalizedStringResourceConvertible {
        case storeUnavailable, timerNotFound, presetNotFound, durationOutOfRange
        case noneRunning, nonePaused, noStopwatch
        case notRunning(String), cannotPause(String), notStopwatch(String), stopwatchHasNoEnd(String)
        case alreadyLonger(String), onlyCountdowns(String)
        case peerUnreachable(String)

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .storeUnavailable: "Your timers could not be opened. Open the app for details."
            case .timerNotFound: "That timer no longer exists."
            case .presetNotFound: "That preset no longer exists."
            case .durationOutOfRange: "A timer can run from 1 second to 24 hours."
            case .noneRunning: "No timer is running."
            case .nonePaused: "No timer is paused."
            case .noStopwatch: "No stopwatch is running."
            case .notRunning(let name): "\(name) is not running"
            case .cannotPause(let name): "\(name) can't be paused"
            case .notStopwatch(let name): "\(name) is not a stopwatch"
            case .stopwatchHasNoEnd(let name): "\(name) is a stopwatch, so it has no end to move."
            case .alreadyLonger(let name): "\(name) has already run longer than that."
            case .onlyCountdowns(let name): "\(name) can only be made longer. Add time to it instead."
            case .peerUnreachable(let name): "\(name) runs on your other device, which can't be reached right now."
            }
        }
    }

    /// A timer a command can act on: one of this device, or one running on the other.
    struct Target: Identifiable {
        let id: UUID
        let name: String
        let run: TimerRun?
        /// Nil for a run of the other device.
        let item: TimerItem?
        var isRemote: Bool { item == nil }
    }

    /// The lengths a spoken timer may have.
    static let durations: ClosedRange<TimeInterval> = 1...86_400
    /// How long a timer that ended at zero still counts as "the timer" (it may be ringing).
    private static let ringing: TimeInterval = 300

    let service: TimerService

    /// Brings every run up to date first, so a command acts on the real state (a timer may have
    /// finished while the app was suspended).
    init(service: TimerService = .shared) async throws {
        guard service.storeError == nil else { throw Failure.storeUnavailable }
        self.service = service
        // After a cold launch the other device's runs are unknown and it can't be told anything yet.
        await service.peer?.ready()
        await refresh()
    }

    /// What it finds (a finish) must reach the system even if the command stops here.
    func refresh() async {
        service.refresh()
        await service.settle()
    }

    // MARK: Finding

    /// The timers `action` applies to, soonest zero first, stopwatches last, both devices.
    func targets(for action: Action, now: Date = .now) -> [Target] {
        let own = ((try? service.startedItems()) ?? [])
            .filter { !$0.isArchived }
            .map { Target(id: $0.id, name: $0.name, run: $0.run, item: $0) }
        let ownIDs = Set(own.compactMap(\.run?.id))
        let remote = (service.peer?.peerRuns(now: now) ?? [])
            .filter { !ownIDs.contains($0.id) }
            .map { Target(id: $0.definition.id, name: $0.definition.name, run: $0, item: nil) }
        return (own + remote)
            .filter { $0.run.map { applies(action, to: $0, now: now) } ?? false }
            .map { (target: $0, zero: zero(of: $0.run, now: now)) }
            .sorted { $0.zero < $1.zero }
            .map(\.target)
    }

    /// The one timer meant when none was named; nil when there are several to choose from.
    func onlyTarget(for action: Action) throws -> Target? {
        let targets = targets(for: action)
        guard let first = targets.first else {
            throw switch action {
            case .resume: Failure.nonePaused
            case .lap: Failure.noStopwatch
            case .pause, .stop, .addTime, .timeLeft: Failure.noneRunning
            }
        }
        return targets.count == 1 ? first : nil
    }

    /// The timer with this id: its run on this device, else on the other, else idle.
    func target(_ id: UUID) throws -> Target {
        let item = service.item(id: id).flatMap { $0.isArchived ? nil : $0 }
        if let item, item.isActive { return Target(id: id, name: item.name, run: item.run, item: item) }
        if let run = service.peer?.peerRuns(now: .now).first(where: { $0.definition.id == id && !$0.isEnded }) {
            return Target(id: id, name: run.definition.name, run: run, item: nil)
        }
        guard let item else { throw Failure.timerNotFound }
        return Target(id: id, name: item.name, run: item.run, item: item)
    }

    private func applies(_ action: Action, to run: TimerRun, now: Date) -> Bool {
        let endedJustNow = run.endReason == .finished && run.endedAt.map { now.timeIntervalSince($0) < Self.ringing } == true
        return switch action {
        case .pause: run.canPause && !run.isPaused
        case .resume: !run.isEnded && run.isPaused
        case .stop: !run.isEnded || endedJustNow
        case .addTime: run.canAddTime && (!run.isEnded || endedJustNow)
        case .lap: !run.isEnded && !run.isPaused && run.timeline.isStopwatch
        case .timeLeft: !run.isEnded
        }
    }

    private func zero(of run: TimerRun?, now: Date) -> Date {
        guard let run else { return .distantFuture }
        return run.endedAt ?? run.finishDate
            ?? run.snapshot(at: now).remaining.map { now.addingTimeInterval($0) } ?? .distantFuture
    }

    // MARK: Starting

    /// Starts an idle timer. One that already runs keeps its progress: a paused one goes on.
    func start(_ target: Target) async throws -> String {
        if let run = target.run, !run.isEnded {
            if run.isPaused { return try await resume(target) }
            let status = Self.status(name: target.name, run: run)
            return String(localized: "Already running. \(status)")
        }
        guard let item = target.item else { throw Failure.timerNotFound }
        service.start(item)
        return await started(item)
    }

    func startPreset(_ preset: TimerDefinition) async -> (item: TimerItem, sentence: String) {
        let item = service.startPreset(preset)
        return (item, await started(item))
    }

    /// A countdown by length. Reuses an idle timer of that name and length, so they don't pile up.
    func startCountdown(_ seconds: TimeInterval, label: String?) async throws -> (item: TimerItem, sentence: String) {
        guard Self.durations.contains(seconds) else { throw Failure.durationOutOfRange }
        let label = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = label.isEmpty ? String(localized: "\(TimeFormat.short(seconds)) timer") : label
        let kind = TimerKind.countdown(seconds)
        let elsewhere = service.peerRunningIDs()
        let item = service.allItems().first {
            !$0.isActive && $0.name == name && $0.definition.kind == kind && !elsewhere.contains($0.id)
        } ?? service.create(TimerDefinition(name: name, kind: kind))
        service.start(item)
        return (item, await started(item))
    }

    /// Goes on with a paused stopwatch, else starts one. A running one is left alone.
    func startStopwatch() async throws -> (item: TimerItem, sentence: String) {
        let own = service.activeItems().filter { $0.run?.timeline.isStopwatch == true }
        // Of several paused ones, the one paused last.
        let pausedLast = own.max { ($0.run?.clock.pauses.last?.start ?? .distantPast) < ($1.run?.clock.pauses.last?.start ?? .distantPast) }
        if let running = own.first(where: { $0.run?.isPaused == false }) ?? pausedLast {
            return (running, try await start(target(running.id)))
        }
        guard let preset = Presets.all.first(where: { $0.kind == .stopwatch }) else { throw Failure.presetNotFound }
        return await startPreset(PresetText.localized(preset))
    }

    /// "Started Tea" or "Alarm is set for 7:00", and what to do when this device may not alert at all.
    private func started(_ item: TimerItem) async -> String {
        await service.settle()
        let sentence = if case .alarm = item.definition.kind, let rings = item.run?.finishDate {
            String(localized: "\(item.name) is set for \(rings.formatted(date: .omitted, time: .shortened))")
        } else {
            String(localized: "Started \(item.name)")
        }
        guard item.run?.timeline.isStopwatch != true else { return sentence }
        return Self.warned(sentence, await service.missingAlerts?())
    }

    /// `sentence`, followed by why the timer will stay silent.
    static func warned(_ sentence: String, _ missing: MissingAlerts?) -> String {
        switch missing {
        case nil: sentence
        case .notAsked?: String(localized: "\(sentence). Open Timers Max once to allow alerts, or it will stay silent.")
        case .denied?: String(localized: "\(sentence). Alerts are off for Timers Max, so it will stay silent. Turn them on in Settings.")
        }
    }

    // MARK: Changing

    func pause(_ target: Target) async throws -> String {
        let run = try active(target)
        guard run.canPause else { throw Failure.cannotPause(target.name) }
        guard !run.isPaused else { return String(localized: "\(target.name) is already paused") }
        try await change(target, remote: .pause(runID: run.id)) { service.pause($0) }
        return String(localized: "Paused \(target.name)")
    }

    func resume(_ target: Target) async throws -> String {
        let run = try active(target)
        guard run.isPaused else { return String(localized: "\(target.name) is already running") }
        try await change(target, remote: .resume(runID: run.id)) { service.resume($0) }
        return String(localized: "Resumed \(target.name)")
    }

    func stop(_ target: Target) async throws -> String {
        guard let run = target.run, !run.isEnded || run.endReason == .finished else { throw Failure.notRunning(target.name) }
        try await change(target, remote: .stop(runID: run.id)) { item in
            // One that reached zero may still be ringing: clearing the run silences it.
            if item.isActive { service.stop(item) } else { service.reset(item) }
        }
        return String(localized: "Stopped \(target.name)")
    }

    func stopAll(_ ids: [UUID]) async throws -> String {
        try await each(ids) { try await stop(current($0)) }
    }

    /// Does `action` for every id, then throws the first failure: one that can't be reached must
    /// not leave the others ringing.
    func each(_ ids: [UUID], _ action: @MainActor (UUID) async throws -> String) async throws -> String {
        var sentences: [String] = []
        var failure: (any Error)?
        for id in ids {
            do {
                sentences.append(try await action(id))
            } catch {
                failure = failure ?? error
            }
        }
        if let failure { throw failure }
        return sentences.joined(separator: ". ")
    }

    /// Pauses the stopwatches of this device, which are all its control shows and starts.
    func pauseStopwatches() async throws {
        // What can take a lap is exactly the running stopwatches.
        for target in targets(for: .lap) where !target.isRemote {
            _ = try await pause(target)
        }
    }

    func addTime(_ seconds: TimeInterval, to target: Target) async throws -> String {
        guard Self.durations.contains(seconds) else { throw Failure.durationOutOfRange }
        guard let run = target.run else { throw Failure.notRunning(target.name) }
        guard !run.timeline.isStopwatch else { throw Failure.stopwatchHasNoEnd(target.name) }
        // Also a run that just reached zero: adding time snoozes it.
        guard run.canAddTime else { throw Failure.notRunning(target.name) }
        try await change(target, remote: .addTime(runID: run.id, seconds: seconds)) { service.addTime($0, seconds: seconds) }
        return String(localized: "Added \(TimeFormat.spoken(seconds)) to \(target.name)")
    }

    /// Makes the whole countdown last `seconds`, the time already gone included.
    func setDuration(_ seconds: TimeInterval, of target: Target) async throws -> String {
        guard Self.durations.contains(seconds) else { throw Failure.durationOutOfRange }
        guard let run = target.run else { throw Failure.notRunning(target.name) }
        guard !run.timeline.isStopwatch else { throw Failure.stopwatchHasNoEnd(target.name) }
        // Also one that just reached zero: more time snoozes it.
        guard !run.isEnded || applies(.addTime, to: run, now: .now) else { throw Failure.notRunning(target.name) }
        // An endless repeat has no total: one round stands for it.
        let current = run.timeline.duration ?? run.timeline.cycleDuration
        if seconds > current {
            _ = try await addTime(seconds - current, to: target)
        } else if seconds < current {
            guard !run.isEnded else { throw Failure.notRunning(target.name) }
            guard case .countdown = run.definition.kind, run.timeline.duration != nil, let item = target.item else {
                throw Failure.onlyCountdowns(target.name)
            }
            guard service.shorten(item, to: seconds) else { throw Failure.alreadyLonger(target.name) }
            await service.settle()
        }
        return Self.status(name: target.name, run: try self.target(target.id).run)
    }

    func lap(_ target: Target) async throws -> String {
        let run = try active(target)
        guard run.timeline.isStopwatch else { throw Failure.notStopwatch(target.name) }
        guard !run.isPaused else { return String(localized: "\(target.name) is paused") }
        try await change(target, remote: .lap(runID: run.id)) { service.lap($0) }
        guard let lap = target.item?.run?.laps.last else { return String(localized: "Recorded a lap") }
        return String(localized: "Lap \(lap.index): \(TimeFormat.spoken(lap.split))")
    }

    private func active(_ target: Target) throws -> TimerRun {
        guard let run = target.run, !run.isEnded else { throw Failure.notRunning(target.name) }
        return run
    }

    private func change(_ target: Target, remote: SyncCommand.Action, here: (TimerItem) -> Void) async throws {
        if let item = target.item {
            here(item)
            await service.settle()
        } else {
            guard await service.peer?.perform(remote) == true else { throw Failure.peerUnreachable(target.name) }
        }
    }

    // MARK: Asking

    /// "Tea: 3 minutes left", for every running timer when several run.
    func timeLeft(_ targets: [Target], now: Date = .now) -> String {
        targets.map { Self.status(name: $0.name, run: $0.run, at: now) }.joined(separator: ". ")
    }

    /// Spoken status: "Tea: 3 minutes 12 seconds left", "Tea is 2 minutes over", …
    static func status(name: String, run: TimerRun?, at now: Date = .now) -> String {
        guard let run, !run.isEnded else { return String(localized: "\(name) is not running") }
        let snap = run.snapshot(at: now)
        if run.isPaused {
            if snap.isOvertime { return String(localized: "\(name) is paused, \(TimeFormat.spoken(snap.overtime)) over") }
            if let remaining = snap.remaining {
                return String(localized: "\(name) is paused with \(TimeFormat.spoken(remaining)) left")
            }
            return String(localized: "\(name) is paused at \(TimeFormat.spoken(snap.elapsed))")
        }
        switch snap.position {
        case .countIn(let remaining):
            return String(localized: "\(name) starts in \(TimeFormat.spoken(remaining.rounded(.up)))")
        case .overtime(let over):
            return String(localized: "\(name) is \(TimeFormat.spoken(over)) over")
        case .stopwatch(let elapsed):
            return String(localized: "\(name): \(TimeFormat.spoken(elapsed)) elapsed")
        case .finished:
            return String(localized: "\(name) has finished")
        case .running(let segment, _, _):
            if snap.isProgram, let segmentLeft = snap.segmentRemaining {
                let segmentName = segment.segment.name
                if let total = snap.remaining {
                    return String(localized: "\(name): \(segmentName), \(TimeFormat.spoken(segmentLeft)) left, \(TimeFormat.spoken(total)) in total")
                }
                return String(localized: "\(name): \(segmentName), \(TimeFormat.spoken(segmentLeft)) left")
            }
            return String(localized: "\(name): \(TimeFormat.spoken(snap.remaining ?? 0)) left")
        }
    }
}
