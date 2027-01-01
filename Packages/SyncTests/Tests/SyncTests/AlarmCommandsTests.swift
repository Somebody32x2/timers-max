import Foundation
import Testing
import TimerKit
@testable import SyncCore

@MainActor
struct AlarmCommandsTests {
    let device: Device

    init() throws {
        device = try Device(.phone)
    }

    private func commands() async throws -> TimerCommands { try await TimerCommands(service: device.service) }

    private func time(_ hour: Int, _ minute: Int) -> DateComponents { DateComponents(hour: hour, minute: minute) }

    /// The run of `id` is set to ring at this time of day.
    private func expectRings(_ id: UUID, _ hour: Int, _ minute: Int) throws {
        let run = try #require(device.run(id))
        let due = ClockTime(hour: hour, minute: minute).nextOccurrence(after: run.clock.startedAt)
        let fire = try #require(run.finishDate)
        #expect(abs(fire.timeIntervalSince(due)) < 1)
    }

    @Test func createdAlarmIsOn() async throws {
        let item = try await commands().createAlarm(time: time(7, 30), label: nil, recurrence: nil).item
        #expect(item.name == "Alarm")
        #expect(item.definition.kind == .alarm(ClockTime(hour: 7, minute: 30)))
        try expectRings(item.id, 7, 30)
    }

    @Test func anAlarmThatIsOffIsUsedAgain() async throws {
        let commands = try await commands()
        let first = try await commands.createAlarm(time: time(7, 0), label: "Work", recurrence: nil).item
        _ = try await commands.dismissAlarm(first.id)
        let second = try await commands.createAlarm(time: time(7, 0), label: "Work", recurrence: nil).item
        #expect(second.id == first.id)
        #expect(second.isActive)
        #expect(commands.alarms().count == 1)
    }

    @Test func repeatsAndAMissingHourAreRefused() async throws {
        let commands = try await commands()
        await #expect(throws: TimerCommands.ClockFailure.repeatingAlarm) {
            _ = try await commands.createAlarm(time: time(7, 0), label: nil,
                                               recurrence: Calendar.RecurrenceRule(calendar: .current, frequency: .daily))
        }
        await #expect(throws: TimerCommands.ClockFailure.noAlarmTime) {
            _ = try await commands.createAlarm(time: DateComponents(minute: 5), label: nil, recurrence: nil)
        }
        #expect(commands.alarms().isEmpty)
    }

    @Test func aNewTimeRestartsAnAlarmThatIsOn() async throws {
        let commands = try await commands()
        let item = try await commands.createAlarm(time: time(7, 0), label: nil, recurrence: nil).item
        _ = try await commands.updateAlarm(item.id, isEnabled: nil, time: time(8, 30), label: "Gym", recurrence: nil)
        #expect(item.name == "Gym")
        #expect(item.definition.kind == .alarm(ClockTime(hour: 8, minute: 30)))
        try expectRings(item.id, 8, 30)
    }

    @Test func turningOffAndOn() async throws {
        let commands = try await commands()
        let item = try await commands.createAlarm(time: time(7, 0), label: nil, recurrence: nil).item
        _ = try await commands.updateAlarm(item.id, isEnabled: false, time: nil, label: nil, recurrence: nil)
        #expect(!item.isActive)
        // A new time alone leaves it off, and says so.
        let changed = try await commands.updateAlarm(item.id, isEnabled: nil, time: time(9, 15), label: nil, recurrence: nil)
        #expect(!item.isActive)
        #expect(changed.sentence.contains("It is off."))
        _ = try await commands.updateAlarm(item.id, isEnabled: true, time: nil, label: nil, recurrence: nil)
        try expectRings(item.id, 9, 15)
    }

    @Test func snoozingARingingAlarm() async throws {
        let item = try await commands().createAlarm(time: time(7, 0), label: nil, recurrence: nil).item
        // Started more than a day ago: it has rung.
        device.service.reset(item)
        device.service.start(item, at: .now.addingTimeInterval(-90_000))
        _ = try await commands().snoozeAlarm(item.id, seconds: 600)
        let run = try #require(device.run(item.id))
        #expect(run.snoozedAt != nil)
        let fire = try #require(run.finishDate)
        #expect(abs(fire.timeIntervalSinceNow - 600) < 5)
    }

    @Test(arguments: [true, false])
    func anAlarmThatRangAndWasNeverStoppedRingsAgain(byCreating: Bool) async throws {
        let commands = try await commands()
        let item = try await commands.createAlarm(time: time(7, 0), label: nil, recurrence: nil).item
        device.service.reset(item)
        device.service.start(item, at: .now.addingTimeInterval(-90_000))

        if byCreating {
            let again = try await commands.createAlarm(time: time(7, 0), label: nil, recurrence: nil).item
            #expect(again.id == item.id)
        } else {
            _ = try await commands.updateAlarm(item.id, isEnabled: true, time: nil, label: nil, recurrence: nil)
        }

        let fire = try #require(device.run(item.id)?.finishDate)
        #expect(fire > .now)
        try expectRings(item.id, 7, 0)
    }

    @Test func renamingARunningAlarmRenamesWhatRings() async throws {
        let commands = try await commands()
        let item = try await commands.createAlarm(time: time(7, 0), label: nil, recurrence: nil).item

        _ = try await commands.rename(commands.current(item.id), to: "Gym")
        #expect(device.run(item.id)?.definition.name == "Gym")

        _ = try await commands.updateAlarm(item.id, isEnabled: nil, time: nil, label: "Swim", recurrence: nil)
        #expect(device.run(item.id)?.definition.name == "Swim")
    }

    @Test func anotherDayThanTheNextIsRefused() async throws {
        let commands = try await commands()
        let calendar = Calendar.current
        let next = ClockTime(hour: 7, minute: 0).nextOccurrence(after: .now)
        let later = try #require(calendar.date(byAdding: .day, value: 2, to: next))
        let refused = TimerCommands.ClockFailure.otherDay(next.formatted(date: .omitted, time: .shortened))

        for components in [DateComponents(day: calendar.component(.day, from: later), hour: 7),
                           DateComponents(hour: 7, weekday: calendar.component(.weekday, from: later))] {
            await #expect(throws: refused) {
                _ = try await commands.createAlarm(time: components, label: nil, recurrence: nil)
            }
        }
        #expect(commands.alarms().isEmpty)
        _ = try await commands.createAlarm(
            time: DateComponents(day: calendar.component(.day, from: next), hour: 7,
                                 weekday: calendar.component(.weekday, from: next)),
            label: nil, recurrence: nil)
    }

    @Test func deletingRemovesTheAlarm() async throws {
        let commands = try await commands()
        let item = try await commands.createAlarm(time: time(7, 0), label: nil, recurrence: nil).item
        let id = item.id
        _ = try await commands.deleteAlarm(id)
        #expect(device.service.item(id: id) == nil)
        await #expect(throws: TimerCommands.Failure.timerNotFound) {
            _ = try await commands.dismissAlarm(id)
        }
    }
}
