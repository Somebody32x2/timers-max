#if DEBUG
import Foundation
import SwiftData
import TimerKit

/// The other device, simulated in this process, so that the screens which need one can be
/// seen and tested on an unpaired simulator. It is a `TimerService`, `SyncStore` and
/// `SyncLink` of its own with nothing but the link as side effect: it alerts for nothing.
/// Only for UI tests launched with `-demoPeer`.
@MainActor
enum DemoPeer {
    private static let suite = "com.samuelshuster.timersmax.demoPeer"

    /// The app's end of the link to a freshly seeded peer of the app, which is `device`.
    /// Nil unless the launch arguments ask for the demo.
    static func transport(for device: SyncDevice) -> (any SyncTransport)? {
        guard AppGroup.isUITesting, ProcessInfo.processInfo.arguments.contains("-demoPeer"),
              let container = try? TimersSchema.openContainer(inMemory: true),
              let defaults = UserDefaults(suiteName: suite) else { return nil }
        defaults.removePersistentDomain(forName: suite)
        let folder = URL.temporaryDirectory.appending(path: "DemoPeer", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let peerDevice: SyncDevice = device == .phone ? .watch : .phone
        let appEnd = DemoTransport(dropsLibrary: false)
        // A watch applies a library's defaults to its settings, which are saved in the app
        // group the app shares with this process: the demo watch gets none. (The service's
        // own initial settings are not saved under `-uitest`.)
        let peerEnd = DemoTransport(dropsLibrary: peerDevice == .watch)
        appEnd.peer = peerEnd
        peerEnd.peer = appEnd

        let service = TimerService(container: container)
        let link = SyncLink(device: peerDevice, service: service, transport: peerEnd,
                            store: SyncStore(defaults: defaults, folder: folder))
        service.sideEffects = [link]
        switch peerDevice {
        case .phone: seedPhone(service)
        case .watch: seedWatch(service)
        }
        link.activate()
        // Commands act on advanced runs, and finishes are published.
        Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                service.refresh()
            }
        }
        return appEnd
    }

    private static func seedPhone(_ service: TimerService) {
        let pasta = service.create(TimerDefinition(name: "Pasta", colorHex: "#FFB224", symbol: "fork.knife",
                                                   kind: .countdown(9 * 60), countIn: .off))
        service.create(TimerDefinition(name: "Laundry", colorHex: "#0091FF", symbol: "washer",
                                       kind: .countdown(45 * 60)))
        service.create(Presets.tabata().duplicated(name: "Morning run"))
        service.create(TimerDefinition(name: "Wake up", colorHex: "#8E4EC6", symbol: "alarm",
                                       kind: .alarm(ClockTime(hour: 7, minute: 0))))
        service.start(pasta, at: Date.now.addingTimeInterval(-120))
        startTrack(service)
    }

    private static func seedWatch(_ service: TimerService) {
        let plank = service.create(TimerDefinition(name: "Plank", colorHex: "#30A46C", symbol: "figure.core.training",
                                                   kind: .countdown(3600), countIn: .off))
        service.start(plank)
        startTrack(service)
    }

    /// A stopwatch running with two laps.
    private static func startTrack(_ service: TimerService) {
        let track = service.create(TimerDefinition(name: "Track", colorHex: "#E5484D", symbol: "stopwatch",
                                                   kind: .stopwatch, countIn: .off))
        let now = Date.now
        service.start(track, at: now.addingTimeInterval(-150))
        service.lap(track, at: now.addingTimeInterval(-90))
        service.lap(track, at: now.addingTimeInterval(-28))
    }
}

/// One end of the in-process link: activated once its link says so, reachable once both
/// are. Whatever is not answered arrives on a later main-actor turn.
@MainActor
private final class DemoTransport: SyncTransport {
    private struct Unavailable: Error {}

    weak var delegate: (any SyncTransportDelegate)?
    weak var peer: DemoTransport?
    private(set) var isActivated = false
    /// Snapshots reaching this end lose their library.
    private let dropsLibrary: Bool

    var isReachable: Bool { isActivated && peer?.isActivated == true }
    var canWakeComplication: Bool { false }

    init(dropsLibrary: Bool) {
        self.dropsLibrary = dropsLibrary
    }

    func activate() {
        isActivated = true
        delegate?.transportStateChanged()
        peer?.delegate?.transportStateChanged()
    }

    func updateContext(_ data: Data) throws {
        guard isActivated else { throw Unavailable() }
        deliver(data)
    }

    func sendComplication(_ data: Data) { deliver(data) }

    func queue(_ data: Data) { deliver(data) }

    func send(_ data: Data) async throws -> Data {
        guard isReachable, let peer, let receiver = peer.delegate else { throw Unavailable() }
        let reply = await receiver.transport(received: peer.incoming(data))
        return reply.map(incoming) ?? Data()
    }

    private func deliver(_ data: Data) {
        Task { [peer] in
            guard let peer else { return }
            _ = await peer.delegate?.transport(received: peer.incoming(data))
        }
    }

    /// `data` as this end receives it.
    private func incoming(_ data: Data) -> Data {
        guard dropsLibrary, let message = try? SyncEnvelope.decode(data) else { return data }
        let stripped: SyncMessage
        switch message {
        case .snapshot(var snapshot):
            snapshot.library = nil
            stripped = .snapshot(snapshot)
        case .reply(var reply):
            reply.snapshot.library = nil
            stripped = .reply(reply)
        case .command, .ended:
            return data
        }
        return (try? SyncEnvelope.encode(stripped)) ?? data
    }
}
#endif
