import Foundation
import TimerKit

/// Texts and sounds for scheduled alerts, shared by in-app playback and notifications.
enum AlertCue {
    /// Count-in ticks and "Go".
    static let tickSound = "beep"
    /// Halfway, every-N and time-left reminders.
    static let reminderSound = "pulse"

    /// Localized announcement / notification body for `alert`.
    static func text(for alert: ScheduledAlert) -> String {
        switch alert.kind {
        case .countIn(let n): n.formatted()
        case .start: String(localized: "Go")
        case .segment(let name, _): name
        case .halfway: String(localized: "Halfway")
        case .interval(let elapsed): String(localized: "\(TimeFormat.spoken(elapsed)) elapsed")
        case .remaining(let remaining): String(localized: "\(TimeFormat.spoken(remaining)) left")
        case .finish: String(localized: "Time's up")
        case .finalCount(let n): n.formatted()
        case .cuePoint(let point): text(for: point)
        case .overtime(let over): String(localized: "\(TimeFormat.spoken(over)) over")
        }
    }

    /// The bundled sound for `alert` in `run` ("none" = silent).
    static func sound(for alert: ScheduledAlert, run: TimerRun) -> String {
        switch alert.kind {
        case .countIn, .start:
            tickSound
        case .segment(_, let index):
            run.timeline.segments.first { $0.index == index }?.segment.sound ?? run.definition.sound
        case .halfway, .interval, .remaining, .cuePoint:
            reminderSound
        case .finalCount:
            tickSound
        case .finish, .overtime:
            run.definition.sound
        }
    }

    /// Localized name of a cue point.
    static func text(for point: CuePoint) -> String {
        switch point.anchor {
        case .elapsed: String(localized: "\(TimeFormat.spoken(point.value)) elapsed")
        case .remaining: String(localized: "\(TimeFormat.spoken(point.value)) left")
        case .percent: String(localized: "\(Int(point.value)) percent")
        }
    }
}

extension ScheduledAlert {
    /// A change to another segment, not the first segment beginning with the run.
    func isSegmentChange(in run: TimerRun) -> Bool {
        if case .segment = kind { offset > run.timeline.countIn } else { false }
    }
}

extension TimerDefinition {
    /// A stopwatch without reminders never alerts, so only its device is worth naming.
    var neverAlerts: Bool {
        if case .stopwatch = kind { alerts.every == nil } else { false }
    }
}
