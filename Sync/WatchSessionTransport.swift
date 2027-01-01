// WatchConnectivity does not exist on macOS, where the sync tests run.
#if os(iOS) || os(watchOS)
import Foundation
import WatchConnectivity

/// `SyncTransport` over `WCSession`. The delegate is called on a background queue, so those
/// methods are nonisolated and hand only `Data` to the main actor.
@MainActor
final class WatchSessionTransport: NSObject, SyncTransport {
    /// Every dictionary transfer carries its message under this one key.
    private nonisolated static let key = "m"

    weak var delegate: (any SyncTransportDelegate)?
    private var session: WCSession { .default }

    var isActivated: Bool {
        guard session.activationState == .activated else { return false }
        #if os(iOS)
        return session.isPaired && session.isWatchAppInstalled
        #else
        return session.isCompanionAppInstalled
        #endif
    }

    var isReachable: Bool { session.activationState == .activated && session.isReachable }

    var canWakeComplication: Bool {
        #if os(iOS)
        session.activationState == .activated && session.isComplicationEnabled
            && session.remainingComplicationUserInfoTransfers > 0
        #else
        false
        #endif
    }

    func activate() {
        // Nothing to activate: that is the result.
        guard WCSession.isSupported() else {
            delegate?.transportStateChanged()
            return
        }
        session.delegate = self
        session.activate()
    }

    func updateContext(_ data: Data) throws {
        try session.updateApplicationContext([Self.key: data])
    }

    func sendComplication(_ data: Data) {
        #if os(iOS)
        session.transferCurrentComplicationUserInfo([Self.key: data])
        #endif
    }

    func queue(_ data: Data) {
        session.transferUserInfo([Self.key: data])
    }

    func send(_ data: Data) async throws -> Data {
        guard isReachable else { throw WCError(.notReachable) }
        return try await withCheckedThrowingContinuation { continuation in
            // WatchConnectivity calls exactly one of the two. `@Sendable` keeps them off the
            // main actor: it calls them on its own queue.
            session.sendMessageData(data, replyHandler: { @Sendable reply in
                continuation.resume(returning: reply)
            }, errorHandler: { @Sendable error in
                continuation.resume(throwing: error)
            })
        }
    }

    private nonisolated func stateChanged() {
        Task { @MainActor in delegate?.transportStateChanged() }
    }

    private nonisolated func received(_ data: Data) {
        Task { @MainActor in _ = await delegate?.transport(received: data) }
    }
}

/// `@unchecked` because WatchConnectivity's reply block is not marked `Sendable`. It may be
/// called from any thread, and only the one task it is handed to calls it, once.
private struct ReplyHandler: @unchecked Sendable {
    let send: (Data) -> Void
}

extension WatchSessionTransport: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                             error: (any Error)?) {
        stateChanged()
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        stateChanged()
    }

    #if os(iOS)
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        stateChanged()
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {
        stateChanged()
    }

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // The user switched watches: connect to the new one.
        session.activate()
        stateChanged()
    }
    #else
    nonisolated func sessionCompanionAppInstalledDidChange(_ session: WCSession) {
        stateChanged()
    }
    #endif

    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        received(messageData)
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data,
                             replyHandler: @escaping (Data) -> Void) {
        let reply = ReplyHandler(send: replyHandler)
        // The sender waits until this is called, so it is called even with nothing to say.
        Task { @MainActor in
            let answer = await delegate?.transport(received: messageData)
            reply.send(answer ?? Data())
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        if let data = applicationContext[Self.key] as? Data { received(data) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        if let data = userInfo[Self.key] as? Data { received(data) }
    }
}
#endif
