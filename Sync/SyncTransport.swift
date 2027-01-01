import Foundation

/// The channel to the other device, as `SyncLink` uses it. Tests connect two links with a
/// fake; the apps use `WatchSessionTransport`.
@MainActor
protocol SyncTransport: AnyObject {
    var delegate: (any SyncTransportDelegate)? { get set }
    /// Activated, and the counterpart app is installed.
    var isActivated: Bool { get }
    var isReachable: Bool { get }
    /// iPhone: the complication is enabled and has transfers left. False on the watch.
    var canWakeComplication: Bool { get }
    func activate()
    /// Replaces the state the peer reads next; only the newest survives. Throws when not activated.
    func updateContext(_ data: Data) throws
    /// Wakes the peer's complication. Does nothing on the watch.
    func sendComplication(_ data: Data)
    /// Delivered in order, also after this app exits. Call only when activated.
    func queue(_ data: Data)
    /// Sends now and returns the reply (empty when there is none). Throws when not reachable.
    func send(_ data: Data) async throws -> Data
}

@MainActor
protocol SyncTransportDelegate: AnyObject {
    /// Activation (also a failed one), reachability or the counterpart app's installation changed.
    func transportStateChanged()
    /// Handles a message; the result is the reply when the sender waits for one.
    func transport(received data: Data) async -> Data?
}
