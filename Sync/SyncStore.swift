import Foundation
import Observation
import TimerKit

/// What sync must remember across launches: this install's identity, which runs changed hands
/// or were stopped, the last snapshot of the other device and what is still to be handed over.
/// Only the app writes; the widget extension reads through the static `readPeer` and `readClaimed`.
@MainActor
@Observable
final class SyncStore {
    /// How long a claimed or ended run id matters: longer than any queued transfer is late.
    nonisolated static let retention: TimeInterval = 36 * 3600
    private static let handledLimit = 50

    private enum Key {
        static let installID = "sync.installID"
        static let sequence = "sync.sequence"
        static let claimed = "sync.claimed"
        static let endedByUser = "sync.endedByUser"
        static let ownFollowers = "sync.ownFollowers"
        static let handled = "sync.handledCommands"
        static let libraryIDs = "sync.libraryIDs"
    }

    private nonisolated static let mirrorFile = "peer-snapshot.json"
    private static let pendingFile = "pending-ended.json"

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let folder: URL

    /// Created once per install: a new one tells the peer that `sequence` started over.
    let installID: UUID
    private(set) var mirror: SyncMirror
    /// Ids of the last applied library.
    var libraryIDs: Set<UUID> {
        didSet { defaults.set(libraryIDs.map(\.uuidString), forKey: Key.libraryIDs) }
    }
    /// Chunks of ended runs not yet handed to the system.
    private(set) var pendingEnded: [SyncEndedRun]

    /// Run id to the date it was claimed or ended; entries past `retention` no longer count.
    private var claimedDates: [UUID: Date]
    private var endedDates: [UUID: Date]
    private var followerDates: [UUID: Date]

    init(defaults: UserDefaults = AppGroup.defaults, folder: URL = AppGroup.containerURL) {
        self.defaults = defaults
        self.folder = folder
        if let stored = defaults.string(forKey: Key.installID).flatMap(UUID.init(uuidString:)) {
            installID = stored
        } else {
            installID = UUID()
            defaults.set(installID.uuidString, forKey: Key.installID)
        }
        mirror = Self.readMirror(folder: folder)
        libraryIDs = Set((defaults.stringArray(forKey: Key.libraryIDs) ?? []).compactMap(UUID.init(uuidString:)))
        pendingEnded = (try? Data(contentsOf: folder.appending(path: Self.pendingFile)))
            .flatMap { try? JSONDecoder().decode([SyncEndedRun].self, from: $0) } ?? []
        claimedDates = Self.readDates(Key.claimed, from: defaults)
        endedDates = Self.readDates(Key.endedByUser, from: defaults)
        followerDates = Self.readDates(Key.ownFollowers, from: defaults)
    }

    /// At least the milliseconds since 1970: after a restore from a backup the stored number is
    /// older than what the peer has seen, under the same `installID`.
    func nextSequence() -> Int64 {
        let stored = (defaults.object(forKey: Key.sequence) as? NSNumber)?.int64Value ?? 0
        let next = max(stored + 1, Int64(Date.now.timeIntervalSince1970 * 1000))
        defaults.set(NSNumber(value: next), forKey: Key.sequence)
        return next
    }

    // MARK: Runs that changed hands or were stopped

    /// Watch: phone runs taken over, and runs a chain started or will start here after them.
    var claimed: Set<UUID> { Set(Self.current(claimedDates).keys) }
    var claims: [SyncClaim] { Self.current(claimedDates).map { SyncClaim(runID: $0.key, date: $0.value) } }

    func claim(_ runIDs: [UUID], at date: Date) {
        note(runIDs, at: date, in: &claimedDates, key: Key.claimed)
    }

    /// Drops claims the phone refused, but none made again since.
    func forgetClaims(_ refused: [SyncClaim]) {
        forget(refused, in: &claimedDates, key: Key.claimed)
    }

    /// Phone: runs the user stopped before zero.
    var endedByUser: Set<UUID> { Set(Self.current(endedDates).keys) }
    var stops: [SyncClaim] { Self.current(endedDates).map { SyncClaim(runID: $0.key, date: $0.value) } }

    func noteEndedByUser(_ runID: UUID, at date: Date = .now) {
        note([runID], at: date, in: &endedDates, key: Key.endedByUser)
    }

    /// Drops stops that do not hold for the watch's version of the run.
    func forgetStops(_ refused: [SyncClaim]) {
        forget(refused, in: &endedDates, key: Key.endedByUser)
    }

    /// Phone: runs that the chain of a run stopped or snoozed here starts, with the date of that.
    var ownFollowers: [UUID: Date] { Self.current(followerDates) }

    func noteOwnFollowers(_ runIDs: [UUID], at date: Date) {
        note(runIDs, at: date, in: &followerDates, key: Key.ownFollowers)
    }

    // MARK: Commands

    func hasHandled(_ commandID: UUID) -> Bool {
        defaults.stringArray(forKey: Key.handled)?.contains(commandID.uuidString) == true
    }

    func noteHandled(_ commandID: UUID) {
        var handled = defaults.stringArray(forKey: Key.handled) ?? []
        guard !handled.contains(commandID.uuidString) else { return }
        handled.append(commandID.uuidString)
        defaults.set(Array(handled.suffix(Self.handledLimit)), forKey: Key.handled)
    }

    // MARK: Peer

    /// False when `snapshot` is a repeat or arrived late.
    @discardableResult
    func accept(_ snapshot: SyncSnapshot) -> Bool {
        var next = mirror
        guard next.accept(snapshot) else { return false }
        mirror = next
        write(next, to: Self.mirrorFile)
        return true
    }

    nonisolated static func readPeer(folder: URL = AppGroup.containerURL) -> SyncSnapshot? {
        readMirror(folder: folder).snapshot
    }

    nonisolated static func readClaimed(defaults: UserDefaults = AppGroup.defaults) -> Set<UUID> {
        Set(current(readDates(Key.claimed, from: defaults)).keys)
    }

    // MARK: Ended runs

    func addPendingEnded(_ chunks: [SyncEndedRun]) {
        guard !chunks.isEmpty else { return }
        pendingEnded += chunks
        write(pendingEnded, to: Self.pendingFile)
    }

    func removePendingEnded() {
        pendingEnded = []
        try? FileManager.default.removeItem(at: folder.appending(path: Self.pendingFile))
    }

    // MARK: Storage

    /// An unreadable file (say, from a newer build) counts as none.
    private nonisolated static func readMirror(folder: URL) -> SyncMirror {
        (try? Data(contentsOf: folder.appending(path: mirrorFile)))
            .flatMap { try? JSONDecoder().decode(SyncMirror.self, from: $0) } ?? SyncMirror()
    }

    private nonisolated static func readDates(_ key: String, from defaults: UserDefaults) -> [UUID: Date] {
        var dates: [UUID: Date] = [:]
        for (key, value) in defaults.dictionary(forKey: key) ?? [:] {
            if let id = UUID(uuidString: key), let date = value as? Date { dates[id] = date }
        }
        return dates
    }

    private nonisolated static func current(_ dates: [UUID: Date]) -> [UUID: Date] {
        let cutoff = Date.now.addingTimeInterval(-retention)
        return dates.filter { $0.value > cutoff }
    }

    /// The latest date of a run counts.
    private func note(_ ids: [UUID], at date: Date, in dates: inout [UUID: Date], key: String) {
        guard !ids.isEmpty else { return }
        for id in ids { dates[id] = max(dates[id] ?? date, date) }
        dates = Self.current(dates)
        save(dates, key: key)
    }

    private func forget(_ refused: [SyncClaim], in dates: inout [UUID: Date], key: String) {
        let known = refused.filter { dates[$0.runID] == $0.date }
        guard !known.isEmpty else { return }
        for entry in known { dates[entry.runID] = nil }
        save(dates, key: key)
    }

    private func save(_ dates: [UUID: Date], key: String) {
        defaults.set(Dictionary(uniqueKeysWithValues: dates.map { ($0.key.uuidString, $0.value) }), forKey: key)
    }

    private func write(_ value: some Encodable, to file: String) {
        // Best effort: the value stays in memory, and the peer's next snapshot replaces the file.
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: folder.appending(path: file), options: .atomic)
    }
}
