import ActivityKit
import AlarmKit
import AppIntents
import Foundation
import SwiftUI
import UserNotifications

/// "Start" button of a scheduled start's system alarm.
struct ScheduledStartIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Scheduled Timer"
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Timer ID")
    var timerID: String

    init() {}

    init(timerID: UUID) {
        self.timerID = timerID.uuidString
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let service = TimerService.shared
        if let id = UUID(uuidString: timerID), let item = service.item(id: id) {
            service.startScheduled(item)
        }
        await service.settle()
        return .result()
    }
}

/// Stop button of a scheduled start's system alarm: skips this start.
struct ScheduledSkipIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Skip Scheduled Start"
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Timer ID")
    var timerID: String

    init() {}

    init(timerID: UUID) {
        self.timerID = timerID.uuidString
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let service = TimerService.shared
        if let id = UUID(uuidString: timerID), let item = service.item(id: id) {
            service.dismissScheduled(item)
        }
        await service.settle()
        return .result()
    }
}

extension AlarmScheduler: StartAlarmScheduling {
    /// Timer id → date (seconds) of the start that has a system alarm.
    private static let startMapKey = "alarmScheduler.startAlarms.v1"

    /// AlarmKit id of a timer's start alarm, distinct from its finish alarm (the timer id).
    nonisolated static func startAlarmID(for timerID: UUID) -> UUID {
        var bytes = timerID.uuid
        bytes.0 ^= 0xFF
        bytes.15 ^= 0xFF
        return UUID(uuid: bytes)
    }

    func handlesStart(of timerID: UUID, at date: Date) -> Bool {
        let map = AppGroup.defaults.dictionary(forKey: Self.startMapKey) as? [String: Double] ?? [:]
        return map[timerID.uuidString] == date.timeIntervalSinceReferenceDate
    }

    func setStartAlarm(_ alarm: StartAlarm?, for timerID: UUID) {
        var useAlarmKit = false
        if #available(iOS 26.1, *) {
            useAlarmKit = AlertPermissions.usesAlarmKit(settings: TimerService.shared.settings)
        }
        let added = markStartAlarm(alarm, for: timerID, useAlarmKit: useAlarmKit)
        let generation = (startGenerations[timerID] ?? 0) + 1
        startGenerations[timerID] = generation

        let previous = startQueue
        startQueue = Task { [weak self, useAlarmKit] in
            await previous?.value
            guard await !Self.replaceStartAlarm(alarm, for: timerID, useAlarmKit: useAlarmKit),
                  let self, self.startGenerations[timerID] == generation else { return }
            // AlarmKit refused: the notification is in place, so this start has no system alarm.
            if self.markStartAlarm(alarm, for: timerID, useAlarmKit: false) { self.rebalance(.shared) }
        }
        if added { rebalance(.shared) }
    }

    /// Records how the next start of `timerID` alerts; true if that added a notification.
    private func markStartAlarm(_ alarm: StartAlarm?, for timerID: UUID, useAlarmKit: Bool) -> Bool {
        var map = AppGroup.defaults.dictionary(forKey: Self.startMapKey) as? [String: Double] ?? [:]
        map[timerID.uuidString] = useAlarmKit ? alarm?.date.timeIntervalSinceReferenceDate : nil
        AppGroup.defaults.set(map, forKey: Self.startMapKey)
        if alarm != nil, !useAlarmKit { return startNotifications.insert(timerID).inserted }
        startNotifications.remove(timerID)
        return false
    }

    /// False if AlarmKit was asked for the alarm and refused it.
    private nonisolated static func replaceStartAlarm(_ alarm: StartAlarm?, for timerID: UUID, useAlarmKit: Bool) async -> Bool {
        let center = UNUserNotificationCenter.current()
        // Not a UUID prefix, so the timer alert purge leaves it alone.
        let identifier = "schedule.\(timerID.uuidString)"
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        let alarmID = startAlarmID(for: timerID)
        let manager = AlarmManager.shared
        if let existing = (try? manager.alarms)?.first(where: { $0.id == alarmID }) {
            if existing.state == .alerting { try? manager.stop(id: alarmID) }
            try? manager.cancel(id: alarmID)
        }
        guard let alarm else { return true }
        var refused = false
        if useAlarmKit, #available(iOS 26.1, *) {
            if await scheduleStart(alarm, id: alarmID) { return true }
            refused = true
        }
        let content = UNMutableNotificationContent()
        content.title = alarm.title
        content.body = String(localized: "Scheduled start. Open to start the timer.")
        content.interruptionLevel = .timeSensitive
        content.userInfo = [TimerNotificationKey.scheduledTimerID: timerID.uuidString]
        if alarm.sound != "none" {
            content.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: "\(alarm.sound).wav"))
        }
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: alarm.date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        return !refused
    }

    @available(iOS 26.1, *)
    private nonisolated static func scheduleStart(_ plan: StartAlarm, id: UUID) async -> Bool {
        let tint = Color(hex: plan.colorHex)
        let start = AlarmButton(text: "Start", textColor: tint, systemImageName: "play.fill")
        let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(stringLiteral: plan.title),
            secondaryButton: start,
            secondaryButtonBehavior: .custom
        )
        let attributes = AlarmAttributes<TimerAlarmMetadata>(
            presentation: AlarmPresentation(alert: alert),
            metadata: TimerAlarmMetadata(timerID: plan.timerID),
            tintColor: tint
        )
        let sound: AlertConfiguration.AlertSound = plan.sound == "none" ? .default : .named("\(plan.sound).wav")
        let configuration = AlarmManager.AlarmConfiguration<TimerAlarmMetadata>(
            schedule: .fixed(plan.date),
            attributes: attributes,
            stopIntent: ScheduledSkipIntent(timerID: plan.timerID),
            secondaryIntent: ScheduledStartIntent(timerID: plan.timerID),
            sound: sound
        )
        do {
            _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
            return true
        } catch {
            return false
        }
    }
}
