import Foundation

/// The messages the iPhone and the watch exchange, and the rules both apply to them.
/// One device owns each run; the other shows a copy and sends commands.
public enum SyncDevice: String, Codable, Hashable, Sendable { case phone, watch }

/// Timers and defaults the watch needs. Written only by the phone.
public struct SyncLibrary: Codable, Hashable, Sendable {
    public var timers: [TimerDefinition]
    public var defaultCountIn: CountIn
    public var quickAdd: [TimeInterval]
    public var hapticsEnabled: Bool
    /// The app-wide ring default; nil = timers without ring settings follow their alerts.
    public var ringDefault: RingSettings?
    /// Raw value of the app's timer font style.
    public var timerFont: String?

    /// Notes are blanked: they can be long and the watch never shows them.
    public init(timers: [TimerDefinition], defaultCountIn: CountIn, quickAdd: [TimeInterval], hapticsEnabled: Bool,
                ringDefault: RingSettings? = nil, timerFont: String? = nil) {
        self.timers = timers.map(\.withoutNotes)
        self.defaultCountIn = defaultCountIn
        self.quickAdd = quickAdd
        self.hapticsEnabled = hapticsEnabled
        self.ringDefault = ringDefault
        self.timerFont = timerFont
    }
}

/// A run and when a device decided about it: the watch took it over, or its user stopped it.
/// A takeover counts from when the phone sent the copy it was made from: what the user did on
/// the phone since is not in that copy.
public struct SyncClaim: Codable, Hashable, Sendable {
    public var runID: UUID
    public var date: Date

    public init(runID: UUID, date: Date) {
        self.runID = runID
        self.date = date
    }
}

/// Everything one device owns, always complete: a run missing here is no longer
/// owned by `device`. The receiver replaces its copy and never merges runs.
public struct SyncSnapshot: Codable, Hashable, Sendable {
    public var device: SyncDevice
    /// Changes when the app is reinstalled, which restarts `sequence`.
    public var installID: UUID
    /// Rises with every snapshot built. Not `Int`, which has 32 bits on some watches.
    public var sequence: Int64
    public var sentAt: Date
    /// Active runs owned by `device`, without their logs and notes.
    public var runs: [TimerRun]
    /// Watch: phone runs it took over, and the runs their chains start, kept 36 h, also after they end.
    public var claimed: [SyncClaim]
    /// Phone: runs the user stopped there before zero, kept 36 h.
    public var endedByUser: [SyncClaim]
    /// The receiver's `claimed` or `endedByUser` entries that do not hold, because the run
    /// went its own way on `device`. The receiver forgets them.
    public var refused: [SyncClaim]
    /// Phone only; nil = unchanged. Always set in the application context.
    public var library: SyncLibrary?

    public init(device: SyncDevice, installID: UUID, sequence: Int64, sentAt: Date, runs: [TimerRun],
                claimed: [SyncClaim] = [], endedByUser: [SyncClaim] = [], refused: [SyncClaim] = [],
                library: SyncLibrary? = nil) {
        self.device = device
        self.installID = installID
        self.sequence = sequence
        self.sentAt = sentAt
        self.runs = runs.map {
            var run = $0.strippingLog()
            run.definition = run.definition.withoutNotes
            return run
        }
        self.claimed = claimed
        self.endedByUser = endedByUser
        self.refused = refused
        self.library = library
    }
}

/// A request to the owner of a run. Never applied by the sender.
public struct SyncCommand: Codable, Hashable, Sendable, Identifiable {
    public enum Action: Codable, Hashable, Sendable {
        case start(timerID: UUID)
        case pause(runID: UUID)
        case resume(runID: UUID)
        case addTime(runID: UUID, seconds: TimeInterval)
        case lap(runID: UUID)
        case stop(runID: UUID)
    }

    /// Reused when the same tap is retried, so "+1m" is never applied twice.
    public var id: UUID
    public var action: Action
    public var issuedAt: Date

    public init(id: UUID = UUID(), action: Action, issuedAt: Date) {
        self.id = id
        self.action = action
        self.issuedAt = issuedAt
    }
}

public struct SyncReply: Codable, Hashable, Sendable {
    public enum Outcome: String, Codable, Hashable, Sendable {
        case applied, received, unknownRun, unknownTimer, notApplicable
        /// The peer's message version is unknown here.
        case unsupportedVersion
    }

    public var outcome: Outcome
    /// The replier's state after handling the message.
    public var snapshot: SyncSnapshot

    public init(outcome: Outcome, snapshot: SyncSnapshot) {
        self.outcome = outcome
        self.snapshot = snapshot
    }
}

/// An ended watch run for the phone's history. Long logs are split over several
/// messages; each can be imported alone, in any order, more than once.
public struct SyncEndedRun: Codable, Hashable, Sendable {
    public var run: TimerRun
    public var events: [RunLogEvent]
    /// When the watch took the run over; nil for one started there. The run's end may arrive
    /// before any snapshot with the claim.
    public var claimedAt: Date?

    public init(run: TimerRun, events: [RunLogEvent]) {
        self.run = run.strippingLog()
        self.events = events
    }

    /// `events` in order, at most `size` per message. A run without events still
    /// gives one message, so its record reaches the history.
    public static func chunks(run: TimerRun, events: [RunLogEvent], size: Int = 100) -> [SyncEndedRun] {
        let size = max(1, size)
        guard events.count > size else { return [SyncEndedRun(run: run, events: events)] }
        let run = run.strippingLog()
        return stride(from: 0, to: events.count, by: size).map {
            SyncEndedRun(run: run, events: Array(events[$0..<min($0 + size, events.count)]))
        }
    }
}

public enum SyncMessage: Codable, Hashable, Sendable {
    case snapshot(SyncSnapshot)
    case command(SyncCommand)
    case reply(SyncReply)
    case ended(SyncEndedRun)
}

public enum SyncError: Error, Equatable { case unsupportedVersion(Int) }

/// The wire format: JSON, or a marker byte followed by zlib-compressed JSON.
public struct SyncEnvelope: Codable, Sendable {
    public static let currentVersion = 1
    /// Largest payload sent; WatchConnectivity refuses about 65 KB.
    public static let maxPayload = 60_000

    public var version: Int
    public var message: SyncMessage

    private struct Header: Decodable { var version: Int }

    /// First byte of a compressed payload; plain JSON starts with "{".
    private static let compressedMarker: UInt8 = 0x01
    private static let compressionThreshold = 1024

    /// Default date coding on purpose: `LogExporter`'s ISO 8601 drops fractions of a second.
    public static func encode(_ message: SyncMessage) throws -> Data {
        let json = try JSONEncoder().encode(SyncEnvelope(version: currentVersion, message: message))
        guard json.count > compressionThreshold else { return json }
        var data = Data([compressedMarker])
        data.append(try (json as NSData).compressed(using: .zlib) as Data)
        return data
    }

    /// The snapshot as a message of at most `maxPayload` bytes, halving the number of
    /// library timers until it fits. With none left the library is omitted (unchanged
    /// for the receiver). Runs are never dropped.
    public static func encode(fitting snapshot: SyncSnapshot) throws -> Data {
        var snapshot = snapshot
        return try fit(&snapshot)
    }

    /// The reply with its library cut exactly as in the snapshot alone, or the receiver would
    /// drop timers and get them back by turns. What the reply adds to it is a few bytes, less
    /// than WatchConnectivity takes beyond `maxPayload`.
    public static func encode(fitting reply: SyncReply) throws -> Data {
        let data = try encode(.reply(reply))
        guard data.count > maxPayload else { return data }
        var reply = reply
        _ = try fit(&reply.snapshot)
        return try encode(.reply(reply))
    }

    /// Cuts the snapshot's library until it fits, and gives the message it then makes.
    private static func fit(_ snapshot: inout SyncSnapshot) throws -> Data {
        while true {
            let data = try encode(.snapshot(snapshot))
            guard data.count > maxPayload, let count = snapshot.library?.timers.count, count > 0 else { return data }
            if count == 1 {
                snapshot.library = nil
            } else {
                snapshot.library?.timers.removeLast(count - count / 2)
            }
        }
    }

    public static func decode(_ data: Data) throws -> SyncMessage {
        let json = try data.first == compressedMarker
            ? (data.dropFirst() as NSData).decompressed(using: .zlib) as Data
            : data
        let decoder = JSONDecoder()
        // The version first: a newer message may hold cases unknown here.
        let version = try decoder.decode(Header.self, from: json).version
        guard version == currentVersion else { throw SyncError.unsupportedVersion(version) }
        return try decoder.decode(SyncEnvelope.self, from: json).message
    }
}

/// The last accepted snapshot of the other device.
public struct SyncMirror: Codable, Hashable, Sendable {
    public private(set) var snapshot: SyncSnapshot?

    public init() {}

    /// False when `new` is a repeat or arrived late.
    @discardableResult
    public mutating func accept(_ new: SyncSnapshot) -> Bool {
        var next = new
        if let old = snapshot {
            if old.installID == new.installID {
                guard new.sequence > old.sequence else { return false }
            } else {
                guard new.sentAt > old.sentAt else { return false }
            }
            next.library = new.library ?? old.library
        }
        snapshot = next
        return true
    }
}

public enum SyncRules {
    /// How far back a delayed command may take effect.
    public static let maxBackdate: TimeInterval = 10
    /// How long a finished countdown of the other device stays listed.
    private static let finishedLinger: TimeInterval = 60

    /// Phone: claims that do not take the run, because the user changed it here after the claim
    /// in a way the watch does not carry on:
    /// - it was snoozed here: the watch may be done with it;
    /// - it follows a run stopped or snoozed here (`ownFollowers`, with the date of that), and
    ///   the watch does not have it running (`watchRuns`): it may never start there.
    public static func phoneRefusals(claims: [SyncClaim], owned: [TimerRun], watchRuns: Set<UUID>,
                                     ownFollowers: [UUID: Date]) -> [SyncClaim] {
        claims.filter { claim in
            if let snoozedAt = owned.first(where: { $0.id == claim.runID })?.snoozedAt, snoozedAt > claim.date { return true }
            guard let date = ownFollowers[claim.runID], date > claim.date else { return false }
            return !watchRuns.contains(claim.runID)
        }
    }

    /// Phone: the claims that take one of its own runs.
    public static func phoneReleases(claims: [SyncClaim], owned: [TimerRun], watchRuns: Set<UUID>,
                                     ownFollowers: [UUID: Date]) -> [SyncClaim] {
        let ids = Set(owned.map(\.id))
        let claims = claims.filter { ids.contains($0.runID) }
        guard !claims.isEmpty else { return [] }
        let refused = Set(phoneRefusals(claims: claims, owned: owned, watchRuns: watchRuns, ownFollowers: ownFollowers))
        return claims.filter { !refused.contains($0) }
    }

    /// Whether the phone user's stop also ends `run`, the watch's version claimed at `claimedAt`.
    /// Not one snoozed on the watch since the takeover, nor one that only started there after
    /// the phone's version was stopped.
    public static func stopHolds(_ stop: SyncClaim, for run: TimerRun, claimedAt: Date?) -> Bool {
        run.clock.startedAt <= stop.date && (run.snoozedAt ?? .distantPast) <= (claimedAt ?? .distantPast)
    }

    /// Watch: taken-over runs the user stopped on the phone.
    public static func watchReleases(owned: [TimerRun], claimed: [SyncClaim], phone: SyncSnapshot) -> Set<UUID> {
        Set(phone.endedByUser.compactMap { stop in
            guard let run = owned.first(where: { $0.id == stop.runID }),
                  let claim = claimed.first(where: { $0.runID == stop.runID }),
                  stopHolds(stop, for: run, claimedAt: claim.date) else { return nil }
            return run.id
        })
    }

    /// Runs of the other device to show. A copy is never advanced, so a countdown
    /// without overcount is judged by its finish date.
    public static func visible(_ peer: SyncSnapshot, claimed: Set<UUID>, endedHere: Set<UUID>, now: Date) -> [TimerRun] {
        peer.runs.filter { run in
            guard !run.isEnded, !claimed.contains(run.id), !endedHere.contains(run.id) else { return false }
            guard !run.definition.overcount, let finish = run.finishDate else { return true }
            return now.timeIntervalSince(finish) <= finishedLinger
        }
    }

    /// When a command takes effect: at the tap, but never in the future, more than
    /// `maxBackdate` ago, or before something the run already recorded. Stored runs
    /// keep no events, so the record is the clock, the laps and `loggedThrough`.
    public static func actionDate(issuedAt: Date, run: TimerRun?, now: Date) -> Date {
        var floor = now.addingTimeInterval(-maxBackdate)
        if let run {
            let pause = run.clock.pauses.last
            // Nil while an open pause precedes that offset; the pause's start covers it.
            let logged = run.loggedThrough >= 0 ? run.clock.date(forElapsed: run.loggedThrough) : nil
            for date in [run.clock.startedAt, pause?.start, pause?.end, run.laps.last?.date, logged, run.endedAt] {
                if let date { floor = max(floor, date) }
            }
        }
        return min(max(issuedAt, floor), now)
    }
}

extension FinishTogether {
    /// Lets the members held by a paused member go on, now that this one left for the other
    /// device; not while another member holds them. The members left here say nothing about
    /// the end planned with the one that left, so none starts earlier than planned.
    public static func resumeHeld(_ runs: inout [TimerRun], at date: Date) {
        var aligned = runs
        align(&aligned, at: date)
        for i in runs.indices where runs[i].isHeld == true && aligned[i].isHeld != true {
            let planned = runs[i].startDelay ?? 0
            runs[i] = aligned[i]
            runs[i].startDelay = max(runs[i].startDelay ?? 0, planned)
        }
    }
}

private extension TimerDefinition {
    var withoutNotes: TimerDefinition {
        var copy = self
        copy.notes = ""
        return copy
    }
}
