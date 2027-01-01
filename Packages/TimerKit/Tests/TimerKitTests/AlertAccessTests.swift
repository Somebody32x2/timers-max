import Testing
import TimerKit

struct AlertAccessTests {
    struct Case: Sendable {
        let alarms: AlertAccess.Alarms
        let notifications: AlertAccess.Notifications
        let level: AlertAccess.Level
        let step: AlertAccess.Step?

        init(_ alarms: AlertAccess.Alarms, _ notifications: AlertAccess.Notifications,
             _ level: AlertAccess.Level, _ step: AlertAccess.Step?) {
            self.alarms = alarms
            self.notifications = notifications
            self.level = level
            self.step = step
        }
    }

    static let cases: [Case] = [
        Case(.unavailable, .notDetermined, .notRequested, .ask),
        Case(.unavailable, .denied, .none, .openSettings),
        Case(.unavailable, .authorized, .notificationsOnly, nil),
        Case(.turnedOff, .notDetermined, .notRequested, .ask),
        Case(.turnedOff, .denied, .none, .openSettings),
        Case(.turnedOff, .authorized, .notificationsOnly, .turnOnAlarms),
        Case(.notDetermined, .notDetermined, .notRequested, .ask),
        Case(.notDetermined, .denied, .notRequested, .ask),
        Case(.notDetermined, .authorized, .notificationsOnly, .ask),
        Case(.denied, .notDetermined, .notRequested, .ask),
        Case(.denied, .denied, .none, .openSettings),
        Case(.denied, .authorized, .notificationsOnly, .openSettings),
        Case(.authorized, .notDetermined, .alarmsOnly, .ask),
        Case(.authorized, .denied, .alarmsOnly, .openSettings),
        Case(.authorized, .authorized, .full, nil),
    ]

    @Test(arguments: cases)
    func levelAndNextStep(_ expected: Case) {
        let access = AlertAccess(alarms: expected.alarms, notifications: expected.notifications)
        #expect(access.level == expected.level)
        #expect(access.nextStep == expected.step)
    }
}
