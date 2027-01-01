import Foundation
import TimerKit

/// Localized forms of TimerKit's English-only ring texts (`RingDuration.label`,
/// `RingSettings.summary` and `systemNotes`).
enum RingText {
    /// "Once", "5 seconds", "1 minute", "Until stopped".
    static func label(_ duration: RingDuration) -> String {
        switch duration {
        case .once: String(localized: "Once")
        case .seconds(let s): TimeFormat.spoken(s)
        case .untilStopped: String(localized: "Until stopped")
        }
    }

    /// One sentence describing the ringing of a timer that does or does not count overtime.
    static func summary(_ settings: RingSettings, overcount: Bool) -> String {
        let vibrates = settings.vibrationOnly
        let head: String
        switch overcount ? settings.overtimeRing : settings.ring {
        case .untilStopped:
            return vibrates ? String(localized: "Vibrates until stopped.") : String(localized: "Rings until stopped.")
        case .once:
            head = vibrates ? String(localized: "Vibrates once at zero") : String(localized: "Rings once at zero")
        case .seconds(let s):
            let length = TimeFormat.spoken(s)
            head = vibrates ? String(localized: "Vibrates \(length) at zero") : String(localized: "Rings \(length) at zero")
        }
        guard overcount else { return head + "." }
        let reminders = settings.reminders
        guard reminders.isActive, let interval = reminders.interval else {
            return String(localized: "\(head), then counts silently.")
        }

        if reminders.maxCount == 1 {
            let delay = TimeFormat.spoken(interval)
            if vibrates { return String(localized: "\(head), then one vibration \(delay) later.") }
            return reminders.quietSound
                ? String(localized: "\(head), then one pulse \(delay) later.")
                : String(localized: "\(head), then one reminder \(delay) later.")
        }

        let cadence = switch interval {
        case 60: String(localized: "every minute")
        case 3600: String(localized: "every hour")
        default: String(localized: "every \(TimeFormat.spoken(interval))")
        }
        guard let count = reminders.maxCount else {
            if vibrates { return String(localized: "\(head), then a vibration \(cadence) until stopped.") }
            return reminders.quietSound
                ? String(localized: "\(head), then a pulse \(cadence) until stopped.")
                : String(localized: "\(head), then a reminder \(cadence) until stopped.")
        }
        let total = TimeFormat.spoken(interval * Double(count))
        if vibrates { return String(localized: "\(head), then a vibration \(cadence) for \(total).") }
        return reminders.quietSound
            ? String(localized: "\(head), then a pulse \(cadence) for \(total).")
            : String(localized: "\(head), then a reminder \(cadence) for \(total).")
    }

    /// Where the system (app closed) rings differently from this setting, as notes for the
    /// settings screen; empty when it matches.
    static func systemNotes(_ settings: RingSettings, overcount: Bool, usesAlarmKit: Bool) -> [String] {
        let atZero = overcount ? settings.overtimeRing : settings.ring
        var notes: [String] = []
        if usesAlarmKit {
            // AlarmKit alarms have no fixed length.
            if atZero != .untilStopped {
                notes.append(String(localized: "With the app closed, the system alarm rings until you stop or snooze it."))
            }
        } else if atZero != .once {
            // UNNotificationSound: plays once; longer than 30 s falls back to the default sound.
            notes.append(String(localized: "With the app closed, a notification sound plays only once and lasts 30 seconds at most."))
        }
        if overcount, settings.reminders.isActive, atZero != .untilStopped {
            notes.append(String(localized: "With the app closed, reminders arrive as separate notifications."))
        }
        if settings.risingVolume {
            notes.append(String(localized: "Rising volume applies only while the app is open."))
        }
        if settings.vibrationOnly {
            notes.append(String(localized: "Vibration only applies only while the app is open."))
        }
        return notes
    }
}
