import Foundation
import TimerKit

/// What the Clock schemas need beyond the shared commands: alarms, renaming and resetting a stopwatch.
extension TimerCommands {
    enum ClockFailure: Error, Equatable, CustomLocalizedStringResourceConvertible {
        case repeatingAlarm, noAlarmTime, sleepTimer
        case renameElsewhere(String)
        /// The time the alarm would ring at instead.
        case otherDay(String)

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .repeatingAlarm: "Alarms in Timers Max ring once. For repeats, give a timer a scheduled start."
            case .noAlarmTime: "Say what time the alarm should ring."
            case .sleepTimer: "Timers Max can't stop playback. Use the Clock app for a sleep timer."
            case .renameElsewhere(let name): "\(name) runs on your other device, so it can't be renamed here."
            case .otherDay(let time): "Alarms in Timers Max ring at the next \(time). Another day isn't possible."
            }
        }
    }

    /// The timer with this id as a command should see it: its active run, else one that just
    /// finished and may still ring, else whatever `target` finds.
    func current(_ id: UUID) throws -> Target {
        if let live = try? target(id), live.run?.isEnded == false { return live }
        return try targets(for: .stop).first { $0.id == id } ?? target(id)
    }

    /// Renames a timer of this device. Nil if the name is blank.
    func rename(_ target: Target, to name: String) async throws -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        guard let item = target.item else { throw ClockFailure.renameElsewhere(target.name) }
        var definition = item.definition
        definition.name = name
        await update(item, definition)
        return String(localized: "Renamed to \(name)")
    }

    /// Saves a changed timer. A running one also alerts under its new name from now on.
    private func update(_ item: TimerItem, _ definition: TimerDefinition) async {
        if var run = item.run, !run.isEnded {
            run.definition.name = definition.name
            item.run = run
        }
        service.update(item, definition: definition)
        await service.settle()
    }

    /// Stops a stopwatch and clears it. One of the other device is only stopped.
    func resetStopwatch(_ target: Target) async throws -> String {
        _ = try await stop(target)
        if let item = target.item {
            service.reset(item)
            await service.settle()
        }
        return String(localized: "Reset \(target.name)")
    }

    // MARK: Alarms

    /// Whether the alarm still has its ring ahead: not so for one that rang and was never stopped.
    static func willRing(_ run: TimerRun?) -> Bool {
        run.map { !$0.isEnded && !$0.snapshot(at: .now).isOvertime } ?? false
    }

    func alarms() -> [TimerItem] {
        service.allItems().filter { if case .alarm = $0.definition.kind { true } else { false } }
    }

    /// Creates an alarm and turns it on. Reuses one of that name and time that is off.
    func createAlarm(time: DateComponents, label: String?,
                     recurrence: Calendar.RecurrenceRule?) async throws -> (item: TimerItem, sentence: String) {
        guard recurrence == nil else { throw ClockFailure.repeatingAlarm }
        let kind = TimerKind.alarm(try Self.clockTime(time))
        let label = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = label.isEmpty ? String(localized: "Alarm") : label
        let item = alarms().first {
            guard $0.name == name, $0.definition.kind == kind else { return false }
            let found = try? current($0.id)
            // One still ringing on the other device is left to it.
            return found?.run?.isEnded != false || (found?.isRemote == false && !Self.willRing(found?.run))
        } ?? service.create(TimerDefinition(name: name, symbol: "alarm", kind: kind))
        return (item, try await turnOn(item))
    }

    /// Changes time or name, and turns the alarm on or off. A new time restarts one that is on.
    func updateAlarm(_ id: UUID, isEnabled: Bool?, time: DateComponents?, label: String?,
                     recurrence: Calendar.RecurrenceRule?) async throws -> (item: TimerItem, sentence: String) {
        guard recurrence == nil else { throw ClockFailure.repeatingAlarm }
        let item = try alarm(id)
        let kind = try time.map { TimerKind.alarm(try Self.clockTime($0)) }
        let found = try current(id)
        let isOn = found.run?.isEnded == false
        let willRing = Self.willRing(found.run)
        let retimed = kind != nil && kind != item.definition.kind
        let restarts = willRing ? retimed : isEnabled == true || (isOn && retimed)

        // Off: also silences one that just rang. One that is on the other device has to end
        // there before it starts again here.
        if isEnabled == false ? isOn || found.run?.endReason == .finished : restarts && isOn && found.isRemote {
            _ = try await stop(found)
        }

        var definition = item.definition
        if let kind { definition.kind = kind }
        let label = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !label.isEmpty { definition.name = label }
        let changed = definition != item.definition
        if changed { await update(item, definition) }

        let sentence = if isEnabled == false {
            String(localized: "Turned off \(item.name)")
        } else if restarts {
            try await turnOn(item)
        } else if changed {
            isOn ? String(localized: "Changed \(item.name)") : String(localized: "Changed \(item.name). It is off.")
        } else {
            Self.status(name: item.name, run: found.run)
        }
        return (item, sentence)
    }

    /// Silences a ringing or snoozed alarm.
    func dismissAlarm(_ id: UUID) async throws -> (item: TimerItem, sentence: String) {
        let item = try alarm(id)
        return (item, try await stop(current(id)))
    }

    func snoozeAlarm(_ id: UUID, seconds: TimeInterval) async throws -> (item: TimerItem, sentence: String) {
        let item = try alarm(id)
        return (item, try await addTime(seconds, to: current(id)))
    }

    func deleteAlarms(_ ids: [UUID]) async throws -> String {
        try await each(ids) { try await deleteAlarm($0) }
    }

    func deleteAlarm(_ id: UUID) async throws -> String {
        let item = try alarm(id)
        let found = try current(id)
        if found.isRemote, found.run?.isEnded == false { _ = try await stop(found) }
        let name = item.name
        service.delete(item)
        await service.settle()
        return String(localized: "Deleted \(name)")
    }

    private func alarm(_ id: UUID) throws -> TimerItem {
        guard let item = service.item(id: id), !item.isArchived, case .alarm = item.definition.kind else {
            throw Failure.timerNotFound
        }
        return item
    }

    /// Starts afresh, whatever run the alarm has here.
    private func turnOn(_ item: TimerItem) async throws -> String {
        try await start(Target(id: item.id, name: item.name, run: nil, item: item))
    }

    /// An alarm rings at the next such time, so a day asked for has to be that one.
    private static func clockTime(_ components: DateComponents) throws -> ClockTime {
        guard let hour = components.hour else { throw ClockFailure.noAlarmTime }
        let time = ClockTime(hour: hour, minute: components.minute ?? 0)
        let next = time.nextOccurrence(after: .now)
        let calendar = Calendar.current
        guard components.day.map({ $0 == calendar.component(.day, from: next) }) ?? true,
              components.weekday.map({ $0 == calendar.component(.weekday, from: next) }) ?? true else {
            throw ClockFailure.otherDay(next.formatted(date: .omitted, time: .shortened))
        }
        return time
    }
}
