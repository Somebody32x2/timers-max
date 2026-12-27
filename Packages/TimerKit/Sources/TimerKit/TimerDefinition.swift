import Foundation

/// Wall-clock alarm target ("at 7:30"). Resolved against the current calendar and
/// time zone, so a time-zone change keeps the alarm at 7:30 local time.
public struct ClockTime: Codable, Hashable, Sendable {
    public var hour: Int
    public var minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
    }

    /// The first `hour:minute` strictly after `date` in `calendar`'s time zone.
    public func nextOccurrence(after date: Date, calendar: Calendar = .current) -> Date {
        let match = DateComponents(hour: hour, minute: minute, second: 0)
        return calendar.nextDate(after: date, matching: match, matchingPolicy: .nextTime, direction: .forward)
            ?? date.addingTimeInterval(86_400)
    }
}

/// What a timer measures.
public enum TimerKind: Hashable, Sendable {
    case countdown(TimeInterval)
    case stopwatch
    case alarm(ClockTime)
    case program(Program)

    public var label: String {
        switch self {
        case .countdown: "Countdown"
        case .stopwatch: "Stopwatch"
        case .alarm: "Alarm"
        case .program: "Interval program"
        }
    }
}

extension TimerKind: Codable {
    private enum CodingKeys: String, CodingKey { case type, duration, time, program }
    private enum Kind: String, Codable { case countdown, stopwatch, alarm, program }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(Kind.self, forKey: .type) {
        case .countdown: self = .countdown(try c.decode(TimeInterval.self, forKey: .duration))
        case .stopwatch: self = .stopwatch
        case .alarm: self = .alarm(try c.decode(ClockTime.self, forKey: .time))
        case .program: self = .program(try c.decode(Program.self, forKey: .program))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .countdown(let d):
            try c.encode(Kind.countdown, forKey: .type)
            try c.encode(d, forKey: .duration)
        case .stopwatch:
            try c.encode(Kind.stopwatch, forKey: .type)
        case .alarm(let t):
            try c.encode(Kind.alarm, forKey: .type)
            try c.encode(t, forKey: .time)
        case .program(let p):
            try c.encode(Kind.program, forKey: .type)
            try c.encode(p, forKey: .program)
        }
    }
}

/// Pre-roll before the timer proper starts.
public struct CountIn: Codable, Hashable, Sendable {
    public var seconds: Int
    public var sound: Bool
    public var haptic: Bool
    public var spoken: Bool

    public init(seconds: Int = 3, sound: Bool = true, haptic: Bool = true, spoken: Bool = true) {
        self.seconds = max(0, seconds)
        self.sound = sound
        self.haptic = haptic
        self.spoken = spoken
    }

    public static let off = CountIn(seconds: 0, sound: false, haptic: false, spoken: false)
}

/// Intermediate, finish and overtime alert settings.
public struct AlertConfig: Codable, Hashable, Sendable {
    public var halfway: Bool
    /// Alert every N seconds of active time (nil = off).
    public var every: TimeInterval?
    /// Alert when this many seconds remain (e.g. 60 = "1 minute left").
    public var remainingMarks: [TimeInterval]
    /// Announce each program segment by name.
    public var announceSegments: Bool
    public var speak: Bool
    public var haptics: Bool
    /// Repeat the overtime alert every N seconds while overcounting (nil = once).
    public var overtimeRepeat: TimeInterval?
    /// Maximum overtime repeats (bounded so schedules stay finite).
    public var overtimeMaxRepeats: Int
    /// Countdown and cue points; nil = none. Optional so timers saved before it existed still decode.
    public var cues: CueSettings?
    /// How this timer rings; nil = follow the app's default. Optional, so older timers still decode.
    public var ring: RingSettings?

    public init(
        halfway: Bool = false,
        every: TimeInterval? = nil,
        remainingMarks: [TimeInterval] = [],
        announceSegments: Bool = true,
        speak: Bool = true,
        haptics: Bool = true,
        overtimeRepeat: TimeInterval? = 60,
        overtimeMaxRepeats: Int = 10,
        cues: CueSettings? = nil,
        ring: RingSettings? = nil
    ) {
        self.halfway = halfway
        self.every = every.flatMap { $0 > 0 ? $0 : nil }
        self.remainingMarks = remainingMarks.filter { $0 > 0 }
        self.announceSegments = announceSegments
        self.speak = speak
        self.haptics = haptics
        self.overtimeRepeat = overtimeRepeat.flatMap { $0 > 0 ? $0 : nil }
        self.overtimeMaxRepeats = max(0, overtimeMaxRepeats)
        self.cues = cues
        self.ring = ring
    }
}

/// What happens when a timer reaches zero.
public enum RepeatMode: Hashable, Sendable, Codable {
    /// Stop (or overcount if enabled).
    case once
    /// Run the whole timer this many times in total, back to back.
    case times(Int)
    /// Restart forever until stopped.
    case forever

    public var cycles: Int? {
        switch self {
        case .once: 1
        case .times(let n): max(1, n)
        case .forever: nil
        }
    }
}

/// A user-defined timer. Value type shared by the app, extension and export files.
public struct TimerDefinition: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var colorHex: String
    public var symbol: String
    public var sound: String
    public var notes: String
    public var kind: TimerKind
    /// nil = use the app-wide default count-in.
    public var countIn: CountIn?
    public var overcount: Bool
    public var alerts: AlertConfig
    public var repeatMode: RepeatMode
    /// Quick-add buttons ("+10s", "+1m") in seconds; nil = app default.
    public var quickAdd: [TimeInterval]?
    /// Start-time buttons that change a countdown's duration before it starts; nil = app default.
    public var startQuickAdd: [TimeInterval]?
    /// Timer to start after this one. Optional, so saved definitions still decode.
    public var chain: TimerChain?

    public init(
        id: UUID = UUID(),
        name: String,
        colorHex: String = "#FF8A00",
        symbol: String = "timer",
        sound: String = SoundLibrary.defaultSound,
        notes: String = "",
        kind: TimerKind,
        countIn: CountIn? = nil,
        overcount: Bool = true,
        alerts: AlertConfig = AlertConfig(),
        repeatMode: RepeatMode = .once,
        quickAdd: [TimeInterval]? = nil,
        startQuickAdd: [TimeInterval]? = nil
    ) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.symbol = symbol
        self.sound = sound
        self.notes = notes
        self.kind = kind
        self.countIn = countIn
        self.overcount = overcount
        self.alerts = alerts
        self.repeatMode = repeatMode
        self.quickAdd = quickAdd.map(QuickAdd.normalized)
        self.startQuickAdd = startQuickAdd.map(QuickAdd.normalized)
    }

    /// Whether start-time buttons apply: only countdowns have a start time to change.
    public var canAdjustStartTime: Bool {
        if case .countdown = kind { return true }
        return false
    }

    /// Changes a countdown's duration by `delta` seconds, clamped to `QuickAdd.startTimeRange`.
    /// Returns false (and changes nothing) for other kinds or when already at the limit.
    @discardableResult
    public mutating func adjustStartTime(by delta: TimeInterval) -> Bool {
        guard case .countdown(let duration) = kind else { return false }
        let range = QuickAdd.startTimeRange
        // A duration already outside the range (the editor allows more hours) is never pulled into it.
        let adjusted = min(max(duration + delta, min(range.lowerBound, duration)), max(range.upperBound, duration))
        guard adjusted != duration else { return false }
        kind = .countdown(adjusted)
        return true
    }

    /// Copy with a fresh identity, for "Duplicate".
    public func duplicated(name newName: String? = nil) -> TimerDefinition {
        var copy = self
        copy.id = UUID()
        copy.name = newName ?? "\(name) copy"
        return copy
    }
}

/// Built-in alert sounds (system sound names bundled with the app as tones).
public enum SoundLibrary {
    public static let defaultSound = "chime"
    public static let all: [String] = ["chime", "bell", "beep", "pulse", "gong", "none"]
}

/// Customizable "+N" buttons that extend a running timer.
public enum QuickAdd {
    /// App default when neither the timer nor the settings define amounts.
    public static let defaultAmounts: [TimeInterval] = [10, 60, 300]
    /// Amounts offered in pickers, ascending.
    public static let choices: [TimeInterval] = [1, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600]
    /// At most this many buttons are shown.
    public static let maxCount = 4
    /// Durations start-time buttons can reach: 1 second to the editor's 9999 hours.
    public static let startTimeRange: ClosedRange<TimeInterval> = 1...(9999 * 3600)

    /// Compact "minus" title: "−1s", "−1m 30s".
    public static func minusLabel(_ seconds: TimeInterval) -> String {
        "\u{2212}" + TimeFormat.short(seconds)
    }

    /// Positive, de-duplicated, ascending, capped at `maxCount`.
    public static func normalized(_ amounts: [TimeInterval]) -> [TimeInterval] {
        Array(Set(amounts.filter { $0 > 0 && $0.isFinite }).sorted().prefix(maxCount))
    }

    /// Compact button title: "+1s", "+30s", "+1m", "+1m 30s", "+1h".
    public static func label(_ seconds: TimeInterval) -> String {
        "+" + TimeFormat.short(seconds)
    }
}
