import Foundation
import TimerKit
import UserNotifications
import WatchConnectivity

/// Installs the app's side effects: AlarmKit alarms and notifications, Live
/// Activities, in-app sounds, haptics and speech, and the link to the watch.
@MainActor
enum SystemServices {
    private static var isInstalled = false
    private static let notificationDelegate = NotificationDelegate()
    private static var alarms: AlarmScheduler?
    private static var liveActivities: LiveActivityController?
    /// Nil on devices that can't pair a watch, and under UI tests without a demo peer.
    static private(set) var watchLink: SyncLink?

    static func install(on service: TimerService) {
        guard !isInstalled else { return }
        isInstalled = true

        UNUserNotificationCenter.current().delegate = notificationDelegate
        SoundPlayer.shared.configureSession()

        let alarms = AlarmScheduler()
        self.alarms = alarms
        let liveActivities = LiveActivityController()
        self.liveActivities = liveActivities
        let player = AlertPlayer(alarms: alarms)
        service.sideEffects.append(contentsOf: [alarms, liveActivities, player] as [any TimerSideEffects])

        service.startAlarms = alarms
        service.missingAlerts = {
            switch await AlertPermissions.currentAccess().level {
            case .notRequested: return MissingAlerts.notAsked
            case .none: return .denied
            case .full, .alarmsOnly, .notificationsOnly: return nil
            }
        }
        alarms.install(on: service)
        liveActivities.reattach(service: service)

        // Also runs when a watch message launches the app in the background. Last, so a
        // change reaches the watch after this phone's own alerts were updated.
        var transport: (any SyncTransport)?
        if WCSession.isSupported(), !AppGroup.isUITesting { transport = WatchSessionTransport() }
        #if DEBUG
        transport = transport ?? DemoPeer.transport(for: .phone)
        #endif
        if let transport {
            let link = SyncLink(device: .phone, service: service, transport: transport, store: SyncStore())
            service.sideEffects.append(link)
            service.peer = link
            watchLink = link
            link.activate()
        }
    }

    static func appBecameActive(_ service: TimerService) {
        alarms?.appBecameActive(service)
        liveActivities?.appBecameActive(service)
        if let watchLink { Task { await watchLink.exchange() } }
    }

    static func appWillResignActive(_ service: TimerService) {
        alarms?.appWillResignActive(service)
        // Reordered timers notify no side effect.
        watchLink?.publish()
    }

    /// The alert permission may have changed outside the app.
    static func recheckPermissions(_ service: TimerService) {
        alarms?.resyncIfPermissionsChanged(service)
    }

    /// The user answered a permission prompt: reschedule everything.
    static func permissionsRequested(_ service: TimerService) {
        alarms?.resyncAll(service)
    }
}

/// Decides what a notification does while the app is in the foreground: the
/// app's own timer alerts are not shown at all, since in-app sound, haptics and
/// the on-screen state replace them. Others show as usual. Tapping a timer's
/// notification opens that timer.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let isTimerAlert = notification.request.content.userInfo[TimerNotificationKey.timerID] != nil
        completionHandler(isTimerAlert ? [] : [.banner, .list, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        defer { completionHandler() }
        let userInfo = response.notification.request.content.userInfo
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let value = (userInfo[TimerNotificationKey.timerID]
                  ?? userInfo[TimerNotificationKey.scheduledTimerID]) as? String,
              let id = UUID(uuidString: value) else { return }
        // The timer's other alerts are about the same finish.
        center.removeDeliveredNotifications(withIdentifiers: AlarmScheduler.identifiers(for: id))
        Task { @MainActor in
            // The same path as `timers://timer/<id>`: RootView and BoardView open it.
            TimerService.shared.openTimerID = id
        }
    }
}
