import Foundation
import UserNotifications

/// Installs the app's side effects: AlarmKit alarms and notifications, Live
/// Activities and in-app sounds, haptics and speech.
@MainActor
enum SystemServices {
    private static var isInstalled = false
    private static let notificationDelegate = NotificationDelegate()

    static func install(on service: TimerService) {
        guard !isInstalled else { return }
        isInstalled = true

        UNUserNotificationCenter.current().delegate = notificationDelegate
        SoundPlayer.shared.configureSession()

        let alarms = AlarmScheduler()
        let liveActivities = LiveActivityController()
        let player = AlertPlayer(alarms: alarms)
        service.sideEffects.append(contentsOf: [alarms, liveActivities, player] as [any TimerSideEffects])

        alarms.install(on: service)
        liveActivities.reattach(service: service)
    }
}

/// Shows timer notifications while the app is in the foreground. Sound is left
/// to the in-app `AlertPlayer`, which already plays every alert it crosses;
/// finish and overtime still show a banner, minor alerts go to the list only.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let info = notification.request.content.userInfo
        guard info[TimerNotificationKey.timerID] != nil else {
            completionHandler([.banner, .list, .sound])
            return
        }
        let isMajor = info[TimerNotificationKey.isMajor] as? Bool ?? false
        completionHandler(isMajor ? [.banner, .list] : [.list])
    }
}
