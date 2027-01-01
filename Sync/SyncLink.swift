import Foundation
import Observation
import os
import TimerKit

/// One device's end of the link between iPhone and watch. A run is owned by one device: only
/// that one changes it and alerts for it. The other shows the copy in the store's mirror, which
/// never reaches `TimerItem.run` except through `takeOver`, and asks for changes with commands.
///
/// Whoever creates the link also adds it to the service's side effects.
@MainActor
@Observable
final class SyncLink: TimerSideEffects, SyncTransportDelegate, TimerPeer {
    enum Failure: Sendable { case notReachable, refused }

    private struct SendTimedOut: Error {}

    /// Changes after which the phone's complication should catch up at once; the system
    /// allows only a limited number of such wake-ups a day.
    private static let complicationChanges: Set<TimerChange> = [.started, .paused, .resumed, .stopped, .finished, .timeAdded]
    private static let log = Logger(subsystem: "Timers", category: "sync")

    let store: SyncStore
    private(set) var isReachable: Bool
    /// The transport is activated, so the other device has the app.
    private(set) var isAvailable: Bool
    /// The other device sends messages this build can't read, or can't read ours.
    private(set) var isPeerOutdated = false
    /// Run ids (timer ids for `.start`) with a command under way.
    private(set) var pending: Set<UUID> = []
    /// Why the last command did not go through; nil after the next success or `clearFailure()`.
    private(set) var failure: Failure?
    /// Called after the other device's state, or the link's, changed.
    @ObservationIgnored var onPeerChange: (() -> Void)?

    private let device: SyncDevice
    private let service: TimerService
    private let channel: any SyncTransport
    /// Commands under way per `pending` id: a second tap may overlap the first.
    @ObservationIgnored private var commandCounts: [UUID: Int] = [:]
    @ObservationIgnored private var publishTask: Task<Void, Never>?
    @ObservationIgnored private var exchangeTask: Task<Void, Never>?
    @ObservationIgnored private var wakeComplication = false
    /// The transport reported since launch, whether or not it then is activated.
    @ObservationIgnored private var hasActivationResult = false
    /// Set once for the app's life: where no report ever comes, only the first intents wait.
    @ObservationIgnored private var activationDeadline: ContinuousClock.Instant?
    /// The `ready()` under way, shared by everyone who asks meanwhile.
    @ObservationIgnored private var readyTask: Task<Void, Never>?

    init(device: SyncDevice, service: TimerService, transport: any SyncTransport, store: SyncStore) {
        self.device = device
        self.service = service
        channel = transport
        self.store = store
        isReachable = channel.isReachable
        isAvailable = channel.isActivated
        channel.delegate = self
    }

    func activate() { channel.activate() }

    func clearFailure() { failure = nil }

    /// The other device's runs to show.
    func peerRuns(now: Date = .now) -> [TimerRun] {
        guard let peer = store.mirror.snapshot else { return [] }
        return SyncRules.visible(peer, claimed: device == .watch ? store.claimed : [],
                                 endedHere: device == .phone ? store.endedByUser : [], now: now)
    }

    func perform(_ action: SyncCommand.Action) async -> Bool { await perform(action, timeout: .seconds(8)) }

    // MARK: Changes on this device

    func timerDidChange(_ item: TimerItem, change: TimerChange, service: TimerService) {
        if let run = item.run {
            switch device {
            case .phone:
                // Never on `.reset`, which is also how a run given to the watch leaves. Nor after
                // zero: that only ends the ringing here, and the watch may have snoozed its own.
                // Dated by the run: one stopped while it waited for its start ends at that start.
                if change == .stopped, run.endReason == .cancelled || run.timeline.isStopwatch {
                    store.noteEndedByUser(run.id, at: run.endedAt ?? .now)
                }
                // Before the chain fires, which happens after this call.
                if change == .stopped, run.endReason != .finished {
                    store.noteOwnFollowers(service.chainedRunIDs(of: run), at: .now)
                } else if change == .timeAdded, let snoozedAt = run.snoozedAt {
                    store.noteOwnFollowers(service.chainedRunIDs(of: run), at: snoozedAt)
                }
            case .watch:
                // Started by a chain, perhaps on both devices. The app may have slept since, and a
                // snooze on the phone in between must stay later than this; nor may a start still
                // to come (a chain's delay) outdate what the user does on the phone until then.
                if change == .started, run.chainDepth != nil {
                    store.claim([run.id], at: min(run.clock.startedAt, .now))
                }
                // `.paused` and the like too: the action that found the run past its end records it.
                if run.isEnded, [.stopped, .finished, .paused, .resumed, .lapped].contains(change) {
                    let claimedAt = store.claims.first { $0.runID == run.id }?.date
                    store.addPendingEnded(service.endedChunks(of: run).map {
                        var chunk = $0
                        chunk.claimedAt = claimedAt
                        return chunk
                    })
                    flushEnded()
                }
            }
        }
        if device == .phone, Self.complicationChanges.contains(change) { wakeComplication = true }
        publish()
    }

    func settingsDidChange(service: TimerService) { publish() }

    func settle() async {
        // The exchange first: what it releases is published too.
        await exchangeTask?.value
        while let publishTask { await publishTask.value }
    }

    /// Sends this device's state once the current main-actor work is done, however many changes
    /// it makes: a timer being deleted is then really gone. Activation publishes on its own.
    func publish() {
        guard publishTask == nil else { return }
        publishTask = Task { [weak self] in self?.publishNow() }
    }

    private func publishNow() {
        publishTask = nil
        guard channel.isActivated else { return }
        do {
            let data = try SyncEnvelope.encode(fitting: snapshot())
            if wakeComplication {
                wakeComplication = false
                if channel.canWakeComplication { channel.sendComplication(data) }
            }
            try channel.updateContext(data)
        } catch {
            Self.log.error("Publishing failed: \(error)")
        }
    }

    private func snapshot() -> SyncSnapshot {
        service.syncSnapshot(device: device, store: store)
    }

    /// Ended runs stay in the store until the system takes them over, which then delivers them
    /// even if the app exits.
    private func flushEnded() {
        guard channel.isActivated, !store.pendingEnded.isEmpty else { return }
        do {
            for data in try store.pendingEnded.map({ try SyncEnvelope.encode(.ended($0)) }) { channel.queue(data) }
            store.removePendingEnded()
        } catch {
            Self.log.error("Ended runs not encodable: \(error)")
        }
    }

    // MARK: Transport

    func transportStateChanged() {
        hasActivationResult = true
        let wasReachable = isReachable, wasAvailable = isAvailable
        isReachable = channel.isReachable
        isAvailable = channel.isActivated
        if isAvailable {
            flushEnded()
            if !wasAvailable { publish() }
        }
        // Also confirms a takeover the phone has not heard of.
        if device == .watch, isReachable, !wasReachable {
            exchangeTask = Task { await exchange() }
        }
        onPeerChange?()
    }

    func transport(received data: Data) async -> Data? {
        let outcome: SyncReply.Outcome
        do {
            let message = try SyncEnvelope.decode(data)
            isPeerOutdated = false
            switch message {
            case .snapshot(let snapshot):
                receive(snapshot)
                outcome = .received
            case .command(let command):
                // The reply shows the change to the watch, which is awake: no wake-up is spent on it.
                let wakes = wakeComplication
                outcome = service.apply(command, store: store)
                wakeComplication = wakes
            case .ended(let ended):
                if device == .phone { receive(ended) }
                await service.settle()
                return nil
            case .reply:
                // Only meaningful as the answer to `send`.
                return nil
            }
        } catch SyncError.unsupportedVersion {
            isPeerOutdated = true
            outcome = .unsupportedVersion
        } catch {
            Self.log.error("Unreadable message: \(error)")
            return nil
        }
        // The system may suspend the app once it has replied: finish alarms and publishing first.
        await service.settle()
        return reply(outcome)
    }

    private func reply(_ outcome: SyncReply.Outcome) -> Data? {
        do {
            return try SyncEnvelope.encode(fitting: SyncReply(outcome: outcome, snapshot: snapshot()))
        } catch {
            Self.log.error("Reply not encodable: \(error)")
            return nil
        }
    }

    /// The other device's state, however it arrived.
    private func receive(_ snapshot: SyncSnapshot) {
        let accepted = store.accept(snapshot)
        switch device {
        case .phone:
            if accepted { store.forgetStops(snapshot.refused) }
            // Also for a repeat: a claim holds however late it is heard again.
            giveUp(snapshot.claimed)
        case .watch:
            guard accepted else { return }
            // First: a stop on the phone means nothing here once the versions are separate.
            store.forgetClaims(snapshot.refused)
            // Before the refresh, so that a stopped run sets off no chain; and after it, as a chain
            // due since the app slept only now starts a run that may have been stopped too.
            releaseStopped(by: snapshot)
            service.refresh()
            releaseStopped(by: snapshot)
            // The phone hides these runs until it hears that its stop does not hold for them.
            let stopped = Set(snapshot.endedByUser.map(\.runID))
            if ownedRuns().contains(where: { stopped.contains($0.id) }) { publish() }
            if let library = snapshot.library { service.applyLibrary(library, store: store) }
            // Complications show the phone's runs too; no iPhone widget shows the watch's.
            service.reloadWidgets()
        }
        if accepted { onPeerChange?() }
    }

    /// Watch: drops the runs the user stopped on the phone.
    private func releaseStopped(by phone: SyncSnapshot) {
        service.releaseRuns(SyncRules.watchReleases(owned: ownedRuns(), claimed: store.claims, phone: phone))
    }

    /// Phone: a run that ended on the watch, for the history.
    private func receive(_ ended: SyncEndedRun) {
        let run = ended.run
        if let stop = store.stops.first(where: { $0.runID == run.id }),
           !SyncRules.stopHolds(stop, for: run, claimedAt: ended.claimedAt) {
            store.forgetStops([stop])
        }
        // First, as it drops what this phone logged since the claim.
        if let claimedAt = ended.claimedAt { giveUp([SyncClaim(runID: run.id, date: claimedAt)]) }
        // Where the phone's own version counts, the history follows that one.
        guard !store.endedByUser.contains(run.id), !ownedRuns().contains(where: { $0.id == run.id }) else { return }
        service.importEnded(ended)
    }

    /// Phone: drops its versions of the runs the watch claimed. What it logged for them since the
    /// claim goes too, as the watch's version is the true one, unless it was stopped here.
    private func giveUp(_ claims: [SyncClaim]) {
        guard !claims.isEmpty else { return }
        let released = SyncRules.phoneReleases(
            claims: claims, owned: ownedRuns(), watchRuns: Set(store.mirror.snapshot?.runs.map(\.id) ?? []),
            ownFollowers: store.ownFollowers)
        let stopped = store.endedByUser
        service.releaseRuns(
            Set(released.map(\.runID)),
            forgettingAfter: Dictionary(released.lazy.filter { !stopped.contains($0.runID) }.map { ($0.runID, $0.date) },
                                        uniquingKeysWith: max))
    }

    /// Ended ones included, as they may still be ringing.
    private func ownedRuns() -> [TimerRun] {
        ((try? service.startedItems()) ?? []).compactMap(\.run)
    }

    // MARK: Requests

    /// Sends this device's state and takes the other's from the reply; nothing when unreachable.
    func exchange() async {
        await exchangeSnapshots()
    }

    /// For an intent, which may just have started the app: returns once the link is up or known
    /// to be missing, and the other device was asked for its newest state; after 4 s at most.
    func ready() async {
        let task = readyTask ?? Task {
            await awaitActivation()
            await exchangeSnapshots(timeout: .seconds(2))
            readyTask = nil
        }
        readyTask = task
        await task.value
    }

    private func awaitActivation() async {
        let deadline = activationDeadline ?? ContinuousClock.now + .seconds(2)
        activationDeadline = deadline
        while !hasActivationResult, !channel.isActivated, ContinuousClock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
    }

    /// True if the other device answered.
    @discardableResult
    private func exchangeSnapshots(timeout: Duration = .seconds(8)) async -> Bool {
        guard channel.isReachable else { return false }
        do {
            let answer = try await send(SyncEnvelope.encode(fitting: snapshot()), timeout: timeout)
            guard let reply = read(answer) else { return false }
            receive(reply.snapshot)
            return reply.outcome != .unsupportedVersion
        } catch {
            Self.log.info("Exchange failed: \(error)")
            return false
        }
    }

    /// Asks the other device to change a run or start a timer of its own. Nothing changes here
    /// until it answers; a command is never queued.
    @discardableResult
    func perform(_ action: SyncCommand.Action, timeout: Duration) async -> Bool {
        // Both attempts carry this one command, so the owner applies it at most once.
        let command = SyncCommand(action: action, issuedAt: .now)
        let target = switch action {
        case .start(let timerID): timerID
        case .pause(let runID), .resume(let runID), .addTime(let runID, _), .lap(let runID), .stop(let runID): runID
        }
        commandCounts[target, default: 0] += 1
        pending.insert(target)
        defer {
            commandCounts[target, default: 1] -= 1
            if commandCounts[target] == 0 {
                commandCounts[target] = nil
                pending.remove(target)
            }
        }

        do {
            let data = try SyncEnvelope.encode(.command(command))
            let answer: Data
            do {
                answer = try await send(data, timeout: timeout)
            } catch {
                answer = try await send(data, timeout: timeout)
            }
            guard let reply = read(answer) else {
                failure = .refused
                return false
            }
            receive(reply.snapshot)
            switch reply.outcome {
            case .applied:
                failure = nil
                return true
            case .received, .unknownRun, .unknownTimer, .notApplicable, .unsupportedVersion:
                failure = .refused
                return false
            }
        } catch {
            Self.log.info("Command not delivered: \(error)")
            failure = .notReachable
            return false
        }
    }

    /// Watch: continues a phone run here. This device alerts for it from now on, whether or not
    /// the phone can be told yet. False if the timer already runs here.
    @discardableResult
    func takeOver(_ run: TimerRun) async -> Bool {
        // The newest copy, which the claim is dated by.
        let phone = store.mirror.snapshot
        let newest = phone?.runs.first(where: { $0.id == run.id }) ?? run
        // The run first, so its alerts exist before the phone hears it can drop its own.
        guard device == .watch, service.takeOver(newest) else { return false }
        // Not so old that the claim is soon forgotten.
        let copied = max(phone?.sentAt ?? .now, Date.now.addingTimeInterval(-SyncStore.retention / 2))
        // The runs its chain starts as well: the phone may have started them already.
        store.claim([run.id] + service.chainedRunIDs(of: newest), at: copied)
        publish()
        service.reloadWidgets()
        onPeerChange?()
        if await exchangeSnapshots() { return true }
        guard channel.isActivated else { return true }
        do {
            channel.queue(try SyncEnvelope.encode(fitting: snapshot()))
        } catch {
            Self.log.error("Takeover not encodable: \(error)")
        }
        return true
    }

    /// The decoded reply, noting whether the two builds understand each other.
    private func read(_ data: Data) -> SyncReply? {
        do {
            guard case .reply(let reply) = try SyncEnvelope.decode(data) else { return nil }
            isPeerOutdated = reply.outcome == .unsupportedVersion
            return reply
        } catch SyncError.unsupportedVersion {
            isPeerOutdated = true
            return nil
        } catch {
            Self.log.error("Unreadable reply: \(error)")
            return nil
        }
    }

    /// `transport.send` bounded by `timeout`. Whichever of answer and timeout comes first is
    /// taken; the other is dropped with the stream.
    private func send(_ data: Data, timeout: Duration) async throws -> Data {
        let (results, continuation) = AsyncStream.makeStream(of: Result<Data, any Error>.self)
        let sending = Task { [channel] in
            do {
                continuation.yield(.success(try await channel.send(data)))
            } catch {
                continuation.yield(.failure(error))
            }
            continuation.finish()
        }
        let expiry = Task {
            do { try await Task.sleep(for: timeout) } catch { return }
            continuation.yield(.failure(SendTimedOut()))
            continuation.finish()
        }
        defer {
            sending.cancel()
            expiry.cancel()
        }
        for await result in results { return try result.get() }
        throw CancellationError()
    }
}
