import Foundation
import TimerKit
import UserNotifications
import WatchConnectivity
import WidgetKit

/// Installs the watch's side effects and runs what the app does on activation
/// and on background wakes.
@MainActor
enum WatchServices {
    private static var model: WatchModel?
    private static var haptics: WatchHaptics?
    private static var alerts: WatchAlerts?
    private static var didPrune = false

    /// The history kept on the watch; the iPhone has all of it.
    private static let historyKept: TimeInterval = 30 * 24 * 3600

    static func install(on service: TimerService) -> WatchModel {
        if let model { return model }
        let haptics = WatchHaptics(service: service)
        let alerts = WatchAlerts(service: service, haptics: haptics)
        service.sideEffects.append(contentsOf: [haptics, alerts] as [any TimerSideEffects])
        service.missingAlerts = { await WatchServices.missingAlerts() }
        var link: SyncLink?
        var transport: (any SyncTransport)?
        if !AppGroup.isUITesting { transport = WatchSessionTransport() }
        #if DEBUG
        transport = transport ?? DemoPeer.transport(for: .watch)
        #endif
        if let transport {
            let phone = SyncLink(device: .watch, service: service, transport: transport, store: SyncStore())
            service.sideEffects.append(phone)
            service.peer = phone
            link = phone
        }
        // Last: it shows what the others have already handled.
        let model = WatchModel(service: service, haptics: haptics, alerts: alerts, link: link)
        service.sideEffects.append(model)
        self.model = model
        self.haptics = haptics
        self.alerts = alerts
        alerts.open = { [weak model] in model?.open(timerID: $0) }
        alerts.install()
        link?.onPeerChange = { [weak model, weak alerts] in
            // A changed library may change the timers that chains start.
            alerts?.rebalance()
            model?.reload()
            // The service reloads widgets for its own runs only.
            WidgetCenter.shared.reloadAllTimelines()
        }
        link?.activate()
        return model
    }

    /// The start behind Siri, widgets and controls: the model's, as the app's buttons use.
    /// Returns what to answer.
    static func start(_ request: WatchStartRequest) async throws -> String {
        guard let model else { throw TimerCommands.Failure.storeUnavailable }
        let service = model.service
        // A run may have finished while the app was suspended; it must not be opened as running.
        service.refresh()
        let before = Set(model.runs.map(\.id))
        switch request {
        case .preset(let preset): model.startPreset(preset)
        case .stopwatch: model.startStopwatch()
        }
        // The model shows the run it started or found.
        guard case .run(let id) = model.path.last, let run = model.run(id: id)?.run else {
            throw TimerCommands.Failure.presetNotFound
        }
        await service.settle()
        let name = run.definition.name
        if before.contains(id) {
            let status = TimerCommands.status(name: name, run: run)
            return run.isPaused ? status : String(localized: "Already running. \(status)")
        }
        let sentence = String(localized: "Started \(name)")
        guard !run.timeline.isStopwatch else { return sentence }
        return TimerCommands.warned(sentence, await service.missingAlerts?())
    }

    /// Never "not asked yet": starting a timer here asks by itself.
    private nonisolated static func missingAlerts() async -> MissingAlerts? {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied ? .denied : nil
    }

    static func appBecameActive() {
        guard let model else { return }
        let service = model.service
        haptics?.appBecameActive()
        service.followTimeZoneChange()
        alerts?.appBecameActive()
        service.refresh()
        haptics?.resumeRinging()
        service.removeIdleLocalTimers(libraryIDs: model.link?.store.libraryIDs ?? [])
        if !didPrune {
            didPrune = true
            service.pruneHistory(before: Date.now.addingTimeInterval(-historyKept))
        }
        model.reload()
        if let link = model.link {
            Task { await link.exchange() }
        }
    }

    static func appResignedActive() {
        haptics?.appResignedActive()
    }

    /// Requested for when a chain fires, shortly after another finish, or once part of the
    /// planned notifications is through: catch up, plan again and tell the iPhone.
    static func backgroundRefresh() async {
        guard let model else { return }
        model.service.refresh()
        // An overtime timer's finish is no change, yet the next finish needs a refresh too.
        alerts?.rebalance()
        model.reload()
        model.link?.publish()
        await model.service.settle()
    }

    /// Returning from the task suspends the app, so waits for what woke it to arrive.
    static func receiveDeliveries() async {
        guard let model, model.link != nil else { return }
        let session = WCSession.default
        let deadline = ContinuousClock.now + .seconds(10)
        while session.activationState != .activated || session.hasContentPending,
              ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
        }
        // Delivered payloads reach the main actor after the session stops reporting them.
        try? await Task.sleep(for: .milliseconds(500))
        await model.service.settle()
    }
}

extension TimerService {
    /// What Stop means on the watch, in the app and on a notification: a running timer is
    /// stopped and cleared, an ended one cleared. A stopwatch keeps its result on screen.
    func stopAndClear(_ item: TimerItem) {
        guard let run = item.run else { return }
        if !run.isEnded {
            stop(item)
            // A chain back to the same timer has started its next run already.
            guard !run.timeline.isStopwatch, item.run?.id == run.id else { return }
        }
        reset(item)
    }
}
