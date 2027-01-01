import Foundation

/// How long an alert sounds.
public enum RingDuration: Codable, Hashable, Sendable {
    case once
    case seconds(TimeInterval)
    case untilStopped

    public static let presets: [RingDuration] = [
        .once, .seconds(5), .seconds(15), .seconds(30), .seconds(60), .seconds(300), .untilStopped,
    ]

    /// Fixed ringing time; nil for `once` (the sound plays one time) and `untilStopped`.
    public var length: TimeInterval? {
        if case .seconds(let s) = self { s } else { nil }
    }

    /// "Once", "5 seconds", "1 minute", "Until stopped".
    public var label: String {
        switch self {
        case .once: "Once"
        case .seconds(let s): spokenEnglish(s)
        case .untilStopped: "Until stopped"
        }
    }
}

/// TimerKit's strings are English whatever the device locale.
private func spokenEnglish(_ seconds: TimeInterval) -> String {
    TimeFormat.spoken(seconds, locale: Locale(identifier: "en_US"))
}

/// What happens after zero on a timer that counts overtime.
public struct OvertimeReminders: Codable, Hashable, Sendable {
    /// Seconds between reminders; nil = no reminders (silent counting).
    public var interval: TimeInterval?
    /// nil = until stopped.
    public var maxCount: Int?
    /// Softer reminder sound.
    public var quietSound: Bool

    public init(interval: TimeInterval? = 60, maxCount: Int? = 10, quietSound: Bool = true) {
        self.interval = interval.flatMap { $0 > 0 ? $0 : nil }
        self.maxCount = maxCount.map { max(0, $0) }
        self.quietSound = quietSound
    }

    /// Whether any reminder ever sounds.
    public var isActive: Bool { (interval ?? 0) > 0 && maxCount != 0 }
}

/// How a timer rings, at zero and after.
public struct RingSettings: Codable, Hashable, Sendable {
    /// At zero, timers without overtime.
    public var ring: RingDuration
    /// At zero, timers that count overtime.
    public var overtimeRing: RingDuration
    /// After zero, overtime timers.
    public var reminders: OvertimeReminders
    public var risingVolume: Bool
    public var vibrationOnly: Bool
    /// Programs: ringing at each segment change; nil = a short cue.
    public var segmentRing: RingDuration?

    public init(
        ring: RingDuration = .untilStopped,
        overtimeRing: RingDuration = .seconds(5),
        reminders: OvertimeReminders = OvertimeReminders(),
        risingVolume: Bool = false,
        vibrationOnly: Bool = false,
        segmentRing: RingDuration? = nil
    ) {
        self.ring = ring
        self.overtimeRing = overtimeRing
        self.reminders = reminders
        self.risingVolume = risingVolume
        self.vibrationOnly = vibrationOnly
        self.segmentRing = segmentRing
    }

    /// Fresh installs: rings until stopped; overtime timers ring 5 s then a quiet pulse every minute, 10 times.
    public static let recommended = RingSettings()

    /// The behaviour of a timer's alerts without ring settings: finish rings until stopped
    /// (AlarmKit) / once in app; overtime rings once then repeats every `overtimeRepeat`
    /// up to `overtimeMaxRepeats` with the normal sound.
    public static func legacy(_ alerts: AlertConfig) -> RingSettings {
        RingSettings(
            ring: .untilStopped,
            overtimeRing: .once,
            reminders: OvertimeReminders(interval: alerts.overtimeRepeat, maxCount: alerts.overtimeMaxRepeats, quietSound: false)
        )
    }

    /// One sentence describing the ringing of a timer that does or does not count overtime.
    public func summary(overcount: Bool) -> String {
        let atZero = overcount ? overtimeRing : ring
        let verb = vibrationOnly ? "Vibrates" : "Rings"
        let head: String
        switch atZero {
        case .untilStopped: return "\(verb) until stopped."
        case .once: head = "\(verb) once at zero"
        case .seconds(let s): head = "\(verb) \(spokenEnglish(s)) at zero"
        }
        guard overcount else { return head + "." }
        guard reminders.isActive, let interval = reminders.interval else { return head + ", then counts silently." }
        let pulse = vibrationOnly ? "vibration" : reminders.quietSound ? "pulse" : "reminder"
        if reminders.maxCount == 1 {
            return "\(head), then one \(pulse) \(spokenEnglish(interval)) later."
        }
        let every = switch interval {
        case 60: "minute"
        case 3600: "hour"
        default: spokenEnglish(interval)
        }
        let until = reminders.maxCount.map { "for \(spokenEnglish(interval * Double($0)))" } ?? "until stopped"
        return "\(head), then a \(pulse) every \(every) \(until)."
    }

    /// Where the system (app closed) rings differently from this setting, as notes for the
    /// settings screen; empty when it matches.
    public func systemNotes(overcount: Bool, usesAlarmKit: Bool) -> [String] {
        let atZero = overcount ? overtimeRing : ring
        var notes: [String] = []
        if usesAlarmKit {
            // AlarmKit alarms have no fixed length.
            if atZero != .untilStopped {
                notes.append("With the app closed, the system alarm rings until you stop or snooze it.")
            }
        } else if atZero != .once {
            // UNNotificationSound: plays once; longer than 30 s falls back to the default sound.
            notes.append("With the app closed, a notification sound plays only once and lasts 30 seconds at most.")
        }
        if overcount, reminders.isActive, atZero != .untilStopped {
            notes.append("With the app closed, reminders arrive as separate notifications.")
        }
        if risingVolume {
            notes.append("Rising volume applies only while the app is open.")
        }
        if vibrationOnly {
            notes.append("Vibration only applies only while the app is open.")
        }
        return notes
    }
}
