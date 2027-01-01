import AppIntents
import Foundation
import TimerKit

// Alarm timers as Apple's Clock alarms. They ring once; "on" means the timer has an active run.

@available(iOS 27.0, *)
@AppEnum(schema: .clock.alarmTriggerState)
enum ClockAlarmTriggerState: String {
    case firing
    case snoozed
    case none

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .firing: "Firing",
        .snoozed: "Snoozed",
        .none: "None"
    ]
}

@available(iOS 27.0, *)
@AppEntity(schema: .clock.alarm)
struct ClockAlarmEntity {
    static let defaultQuery = ClockAlarmQuery()

    let id: UUID

    var time: DateComponents
    var isEnabled: Bool
    var label: String?
    var recurrenceDays: Calendar.RecurrenceRule?
    var canSnooze: Bool
    var triggerState: ClockAlarmTriggerState

    var displayRepresentation: DisplayRepresentation {
        let next = Calendar.current.nextDate(after: .now, matching: time, matchingPolicy: .nextTime)
        let clock = next?.formatted(date: .omitted, time: .shortened) ?? ""
        return DisplayRepresentation(title: "\(label ?? "")", subtitle: "\(clock)")
    }

    @MainActor
    init(_ item: TimerItem, _ commands: TimerCommands, now: Date = .now) {
        // Active runs and ones that just finished, on either device.
        let runs = commands.targets(for: .stop, now: now).filter { $0.id == item.id }.compactMap(\.run)
        let run = runs.first { !$0.isEnded } ?? runs.first
        let trigger: ClockAlarmTriggerState = if let run {
            if run.isEnded || run.snapshot(at: now).isOvertime {
                .firing
            } else if run.snoozedAt != nil {
                .snoozed
            } else {
                ClockAlarmTriggerState.none
            }
        } else {
            ClockAlarmTriggerState.none
        }
        id = item.id
        if case .alarm(let ringTime) = item.definition.kind {
            time = DateComponents(hour: ringTime.hour, minute: ringTime.minute)
        } else {
            time = DateComponents()
        }
        isEnabled = TimerCommands.willRing(run)
        label = item.name
        recurrenceDays = nil
        canSnooze = true
        triggerState = trigger
    }

    struct ClockAlarmQuery: EntityStringQuery {
        @MainActor
        func entities(for identifiers: [UUID]) async throws -> [ClockAlarmEntity] {
            let commands = try await TimerCommands()
            return commands.alarms().filter { identifiers.contains($0.id) }.map { ClockAlarmEntity($0, commands) }
        }

        @MainActor
        func entities(matching string: String) async throws -> [ClockAlarmEntity] {
            try await suggestedEntities().filter { $0.label?.localizedStandardContains(string) == true }
        }

        /// Those that are on first.
        @MainActor
        func suggestedEntities() async throws -> [ClockAlarmEntity] {
            let commands = try await TimerCommands()
            let all = commands.alarms().map { ClockAlarmEntity($0, commands) }
            return all.filter(\.isEnabled) + all.filter { !$0.isEnabled }
        }
    }
}

@available(iOS 27.0, *)
@AppIntent(schema: .clock.createAlarm)
struct ClockCreateAlarmIntent: LiveActivityIntent {
    var time: DateComponents
    var label: String?
    var recurrenceDays: Calendar.RecurrenceRule?
    @Parameter(default: true)
    var canSnooze: Bool

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<ClockAlarmEntity> & ProvidesDialog {
        let commands = try await TimerCommands()
        let (item, sentence) = try await commands.createAlarm(time: time, label: label, recurrence: recurrenceDays)
        return .result(value: ClockAlarmEntity(item, commands), dialog: "\(sentence)")
    }
}

@available(iOS 27.0, *)
@AppIntent(schema: .clock.updateAlarm)
struct ClockUpdateAlarmIntent: LiveActivityIntent {
    var alarm: ClockAlarmEntity
    var isEnabled: Bool?
    var time: DateComponents?
    var label: String?
    var recurrenceDays: Calendar.RecurrenceRule?
    var allowsSnooze: Bool?

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<ClockAlarmEntity> & ProvidesDialog {
        let commands = try await TimerCommands()
        let (item, sentence) = try await commands.updateAlarm(
            alarm.id, isEnabled: isEnabled, time: time, label: label, recurrence: recurrenceDays)
        return .result(value: ClockAlarmEntity(item, commands), dialog: "\(sentence)")
    }
}

@available(iOS 27.0, *)
@AppIntent(schema: .clock.dismissAlarm)
struct ClockDismissAlarmIntent: LiveActivityIntent {
    var alarm: ClockAlarmEntity

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<ClockAlarmEntity> & ProvidesDialog {
        let commands = try await TimerCommands()
        let (item, sentence) = try await commands.dismissAlarm(alarm.id)
        return .result(value: ClockAlarmEntity(item, commands), dialog: "\(sentence)")
    }
}

@available(iOS 27.0, *)
@AppIntent(schema: .clock.snoozeAlarm)
struct ClockSnoozeAlarmIntent: LiveActivityIntent {
    var alarm: ClockAlarmEntity
    var duration: Duration

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<ClockAlarmEntity> & ProvidesDialog {
        let commands = try await TimerCommands()
        let (item, sentence) = try await commands.snoozeAlarm(alarm.id, seconds: duration / .seconds(1))
        return .result(value: ClockAlarmEntity(item, commands), dialog: "\(sentence)")
    }
}

@available(iOS 27.0, *)
@AppIntent(schema: .clock.deleteAlarm)
struct ClockDeleteAlarmIntent: DeleteIntent, LiveActivityIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    var entities: [ClockAlarmEntity]

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let commands = try await TimerCommands()
        let names = entities.map { $0.label ?? String(localized: "Alarm") }.formatted(.list(type: .and))
        try await requestConfirmation(dialog: "Delete \(names)?")
        let sentence = try await commands.deleteAlarms(entities.map(\.id))
        return .result(dialog: "\(sentence)")
    }
}
