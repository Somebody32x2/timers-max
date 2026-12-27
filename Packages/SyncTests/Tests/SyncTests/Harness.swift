import Foundation
import SwiftData
import Testing
import TimerKit
@testable import SyncCore

enum LinkError: Error { case notActivated, notReachable, replyLost }

/// One end of an in-process link. Nothing is delivered on its own: `send` reaches the peer at
/// once, contexts and queued transfers when the test says so.
@MainActor
final class LoopbackTransport: SyncTransport {
    weak var delegate: (any SyncTransportDelegate)?
    weak var peer: LoopbackTransport?
    var isActivated = false
    var isReachable = false
    var canWakeComplication = false

    private(set) var contexts: [Data] = []
    private(set) var complications: [Data] = []
    private(set) var queued: [Data] = []
    private(set) var sent: [Data] = []
    /// This many answers get lost after the peer handled the message.
    var repliesToDrop = 0
    /// `send` never answers.
    var hangs = false

    func activate() {
        isActivated = true
        delegate?.transportStateChanged()
    }

    func updateContext(_ data: Data) throws {
        guard isActivated else { throw LinkError.notActivated }
        contexts.append(data)
    }

    func sendComplication(_ data: Data) { complications.append(data) }

    func queue(_ data: Data) {
        #expect(isActivated)
        queued.append(data)
    }

    func send(_ data: Data) async throws -> Data {
        sent.append(data)
        if hangs { try await Task.sleep(for: .seconds(60)) }
        guard isReachable, let receiver = peer?.delegate else { throw LinkError.notReachable }
        let reply = await receiver.transport(received: data)
        if repliesToDrop > 0 {
            repliesToDrop -= 1
            throw LinkError.replyLost
        }
        return reply ?? Data()
    }

    /// Hands the newest application context to the peer.
    func deliverContext() async {
        guard let data = contexts.last else { return }
        await deliver(data)
    }

    /// Hands a message to the peer as the system would, also one delivered before.
    @discardableResult
    func deliver(_ data: Data) async -> Data? {
        await peer?.delegate?.transport(received: data)
    }

    func deliverQueued() async {
        let waiting = queued
        queued = []
        for data in waiting { await deliver(data) }
    }
}

@MainActor
final class RecordingEffect: TimerSideEffects {
    struct Event: Equatable {
        var change: TimerChange
        var timerID: UUID
        var runID: UUID?
    }

    private(set) var events: [Event] = []
    private(set) var ticked: [UUID] = []
    var onChange: ((TimerChange) -> Void)?

    func timerDidChange(_ item: TimerItem, change: TimerChange, service: TimerService) {
        events.append(Event(change: change, timerID: item.id, runID: item.run?.id))
        onChange?(change)
    }

    func tick(_ items: [TimerItem], from: Date?, to: Date, service: TimerService) {
        ticked += items.compactMap(\.run?.id)
    }

    func changes(of timerID: UUID) -> [TimerChange] { events.filter { $0.timerID == timerID }.map(\.change) }

    func clear() { events = [] }
}

/// One device with its own store and defaults.
@MainActor
final class Device {
    let service: TimerService
    let store: SyncStore
    let transport = LoopbackTransport()
    let effect = RecordingEffect()
    let link: SyncLink
    /// Where `store` keeps what it remembers.
    let defaults: UserDefaults

    private let suite = "SyncTests.\(UUID().uuidString)"
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "SyncTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    init(_ device: SyncDevice) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        service = TimerService(container: try TimersSchema.openContainer(inMemory: true))
        // Not whatever the app group of this Mac happens to hold.
        service.settings = AppSettings()
        defaults = try #require(UserDefaults(suiteName: suite))
        store = SyncStore(defaults: defaults, folder: folder)
        link = SyncLink(device: device, service: service, transport: transport, store: store)
        service.sideEffects = [effect, link]
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    /// A ten-minute countdown without count-in.
    func timer(_ name: String = "Tea", seconds: TimeInterval = 600, overcount: Bool = true) -> TimerItem {
        service.create(TimerDefinition(name: name, kind: .countdown(seconds), countIn: CountIn(seconds: 0),
                                       overcount: overcount))
    }

    /// "Tea" and the half-hour timer its chain starts.
    func chain(seconds: TimeInterval = 600, delay: TimeInterval = 0, trigger: TimerChain.Trigger = .dismissed,
               condition: TimerChain.Condition = .completed) -> (first: TimerItem, next: TimerItem) {
        let next = timer("Oven", seconds: 1800)
        var definition = TimerDefinition(name: "Tea", kind: .countdown(seconds), countIn: CountIn(seconds: 0))
        definition.chain = TimerChain(nextID: next.id, delay: delay, trigger: trigger, condition: condition)
        return (service.create(definition), next)
    }

    /// The stored run of the timer, if any.
    func run(_ timerID: UUID) -> TimerRun? { service.item(id: timerID)?.run }

    func logEntries() throws -> [LogEntry] { try service.context.fetch(FetchDescriptor<LogEntry>()) }
    func records() throws -> [RunRecord] { try service.context.fetch(FetchDescriptor<RunRecord>()) }
}

/// An iPhone and a watch, activated.
@MainActor
struct Pair {
    let phone: Device
    let watch: Device

    init(reachable: Bool = true) async throws {
        phone = try Device(.phone)
        watch = try Device(.watch)
        phone.transport.peer = watch.transport
        watch.transport.peer = phone.transport
        phone.link.activate()
        watch.link.activate()
        await settle()
        if reachable { await setReachable(true) }
    }

    func settle() async {
        await phone.link.settle()
        await watch.link.settle()
    }

    func setReachable(_ reachable: Bool) async {
        phone.transport.isReachable = reachable
        watch.transport.isReachable = reachable
        phone.link.transportStateChanged()
        watch.link.transportStateChanged()
        await settle()
    }

    /// The phone's newest context reaches the watch.
    func syncToWatch() async {
        await phone.link.settle()
        await phone.transport.deliverContext()
        await settle()
    }

    /// The watch's newest context reaches the phone.
    func syncToPhone() async {
        await watch.link.settle()
        await watch.transport.deliverContext()
        await settle()
    }

    /// A phone run the watch already mirrors.
    func phoneRun(_ name: String = "Tea") async throws -> (item: TimerItem, run: TimerRun) {
        let item = phone.timer(name)
        return (item, try await mirrored(item))
    }

    /// Starts `item` on the phone, `ago` seconds back, and gives the watch's copy of the run.
    func mirrored(_ item: TimerItem, startedAgo ago: TimeInterval = 0) async throws -> TimerRun {
        phone.service.start(item, at: .now.addingTimeInterval(-ago))
        return try await mirroredRun(of: item)
    }

    func mirroredRun(of item: TimerItem) async throws -> TimerRun {
        await syncToWatch()
        return try #require(watch.link.peerRuns().first { $0.definition.id == item.id })
    }

    /// The watch's own item of a phone timer.
    func watchItem(_ item: TimerItem) throws -> TimerItem { try #require(watch.service.item(id: item.id)) }
}
