import Foundation
import SwiftData
import TimerKit

/// The system alert announcing a scheduled start.
struct StartAlarm: Sendable {
    var timerID: UUID
    var title: String
    var colorHex: String
    var sound: String
    var date: Date
}

/// Scheduled starts on top of the alarm layer. Only the app installs one; without
/// it (widget extension) schedules are never consumed.
@MainActor
protocol StartAlarmScheduling: AnyObject {
    /// Replaces (or with `nil` removes) the pending start alert of `timerID`.
    func setStartAlarm(_ alarm: StartAlarm?, for timerID: UUID)
    /// Whether a system alarm with Start and Stop buttons was set for this start.
    func handlesStart(of timerID: UUID, at date: Date) -> Bool
}

extension TimerItem {
    var schedule: StartSchedule? {
        get { scheduleData.flatMap { try? JSONDecoder().decode(StartSchedule.self, from: $0) } }
        set { scheduleData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }
}

extension TimerService {
    func scheduledItems() -> [TimerItem] {
        let descriptor = FetchDescriptor<TimerItem>(predicate: #Predicate { $0.scheduleData != nil })
        return (try? context.fetch(descriptor)) ?? []
    }

    func setSchedule(_ schedule: StartSchedule?, for item: TimerItem, at now: Date = .now) {
        let old = item.schedule
        guard schedule != nil || old != nil else { return }
        item.schedule = schedule?.replacing(old, at: now)
        save()
        armSchedule(item, at: now)
    }

    /// Sets the alert for the next start. An occurrence that is due and not yet
    /// decided keeps its (possibly ringing) alarm.
    func armSchedule(_ item: TimerItem, at now: Date = .now) {
        guard let startAlarms else { return }
        guard !item.isArchived, let schedule = item.schedule else {
            // A schedule this build can't read (written by a newer one) keeps its alarm.
            if !item.isArchived, item.scheduleData != nil { return }
            return startAlarms.setStartAlarm(nil, for: item.id)
        }
        guard schedule.due(at: now) == nil else { return }
        let definition = item.definition
        let alarm = schedule.nextOccurrence(after: now).map {
            StartAlarm(timerID: item.id, title: definition.name, colorHex: definition.colorHex,
                       sound: definition.sound, date: $0)
        }
        startAlarms.setStartAlarm(alarm, for: item.id)
    }

    func rearmSchedules() {
        for item in scheduledItems() { armSchedule(item) }
    }

    /// Starts, as of its set time, what is due and has no system alarm waiting for
    /// an answer; drops what is older than the grace period.
    func runDueSchedules(at now: Date) {
        guard let startAlarms else { return }
        for item in scheduledItems() {
            guard let schedule = item.schedule, let due = schedule.due(at: now) else { continue }
            switch due {
            case .start(let date):
                if !item.isArchived, startAlarms.handlesStart(of: item.id, at: date) { continue }
                finishOccurrence(of: item, schedule, at: now)
                if !item.isArchived, !item.isActive { start(item, at: date) }
            case .missed:
                finishOccurrence(of: item, schedule, at: now)
            }
        }
    }

    /// The start alarm's "Start" button.
    func startScheduled(_ item: TimerItem, at now: Date = .now) {
        var date = now
        if let schedule = item.schedule {
            if case .start(let due) = schedule.due(at: now) { date = due }
            finishOccurrence(of: item, schedule, at: now)
        }
        if !item.isActive { start(item, at: date) }
    }

    /// The start alarm's "Stop" button: skips this occurrence.
    func dismissScheduled(_ item: TimerItem, at now: Date = .now) {
        guard let schedule = item.schedule else { return }
        finishOccurrence(of: item, schedule, at: now)
    }

    private func finishOccurrence(of item: TimerItem, _ schedule: StartSchedule, at now: Date) {
        item.schedule = schedule.handled(through: now)
        save()
        armSchedule(item, at: now)
    }
}
