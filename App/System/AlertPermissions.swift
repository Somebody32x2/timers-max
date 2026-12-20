import AlarmKit
import Foundation
import UserNotifications

/// Which system mechanism can alert the user while the app is not in the foreground.
@MainActor
enum AlertPermissions {
    enum Status: Sendable {
        /// AlarmKit alarms (break through silent mode and Focus) plus notifications.
        case alarmKit
        /// Time-sensitive local notifications only.
        case notifications
        case denied
        case notDetermined
    }

    /// AlarmKit is used from iOS 26.1 on (the system-provided stop button presentation).
    static var isAlarmKitAvailable: Bool {
        if #available(iOS 26.1, *) { return true }
        return false
    }

    /// Whether finish alerts should go through AlarmKit with these settings.
    static func usesAlarmKit(settings: AppSettings) -> Bool {
        isAlarmKitAvailable && settings.useAlarmKit && AlarmManager.shared.authorizationState == .authorized
    }

    static func currentStatus() async -> Status {
        let alarmState = alarmKitState
        if alarmState == .authorized { return .alarmKit }
        switch await notificationStatus() {
        case .authorized, .provisional, .ephemeral:
            return .notifications
        case .denied:
            return alarmState == .notDetermined ? .notDetermined : .denied
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .notDetermined
        }
    }

    /// Asks for AlarmKit (when enabled in settings) and notification permission,
    /// prompting only for what is still undetermined. Never prompts under `-uitest`.
    static func request() async -> Status {
        guard !AppGroup.isUITesting else { return await currentStatus() }
        if alarmKitState == .notDetermined {
            _ = await requestAlarmKit()
        }
        // Notifications also carry the intermediate alerts when AlarmKit handles the finish.
        if await notificationStatus() == .notDetermined {
            _ = await requestNotifications()
        }
        return await currentStatus()
    }

    /// AlarmKit authorization, treated as denied when unavailable or turned off in settings.
    private static var alarmKitState: AlarmManager.AuthorizationState {
        guard isAlarmKitAvailable, TimerService.shared.settings.useAlarmKit else { return .denied }
        return AlarmManager.shared.authorizationState
    }

    private nonisolated static func notificationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private nonisolated static func requestNotifications() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    private nonisolated static func requestAlarmKit() async -> AlarmManager.AuthorizationState {
        (try? await AlarmManager.shared.requestAuthorization()) ?? .denied
    }
}
