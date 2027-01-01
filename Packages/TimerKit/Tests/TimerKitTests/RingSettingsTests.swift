import Foundation
import Testing
@testable import TimerKit

@Suite struct RingSettingsTests {
    private func overtimes(_ config: AlertConfig, ring: RingSettings?, upTo: TimeInterval = 10_000) -> [TimeInterval] {
        let run = TimerRun(definition: countdown(60, alerts: config), defaultCountIn: .off, startedAt: t0)
        return AlertScheduler.alerts(timeline: run.timeline, config: config, countIn: .off, in: 0...upTo, ring: ring)
            .filter { if case .overtime = $0.kind { true } else { false } }
            .map(\.offset)
    }

    @Test func legacyMappingSchedulesLikeTheAlertConfig() {
        let configs = [
            AlertConfig(),
            AlertConfig(overtimeRepeat: 30, overtimeMaxRepeats: 3),
            AlertConfig(overtimeRepeat: nil),
            AlertConfig(overtimeMaxRepeats: 0),
        ]
        for config in configs {
            #expect(overtimes(config, ring: .legacy(config)) == overtimes(config, ring: nil))
        }
        #expect(overtimes(configs[1], ring: nil) == [90, 120, 150])
    }

    @Test func recommendedRemindsEveryMinuteTenTimes() {
        #expect(overtimes(AlertConfig(overtimeRepeat: nil), ring: .recommended) == (2...11).map { Double($0) * 60 })
    }

    @Test func remindersWithoutMaximumAreClippedByTheRange() {
        let ring = RingSettings(reminders: OvertimeReminders(interval: 30, maxCount: nil))
        #expect(overtimes(AlertConfig(), ring: ring, upTo: 180) == [90, 120, 150, 180])
    }

    @Test func crossedFindsALateReminderOfAnEndlessSeries() {
        let ring = RingSettings(reminders: OvertimeReminders(interval: 60, maxCount: nil))
        let run = TimerRun(definition: countdown(60), defaultCountIn: .off, startedAt: t0)
        let crossed = AlertScheduler.crossed(for: run, from: at(100_019), to: at(100_021), ring: ring)
        #expect(crossed.map(\.kind) == [.overtime(99_960)])
    }

    @Test func upcomingCoversAllRemindersBeyondTheHorizon() {
        let run = TimerRun(definition: countdown(60), defaultCountIn: .off, startedAt: t0)
        let dates = AlertScheduler.upcoming(for: run, after: at(1), horizon: 10, ring: .recommended).map(\.date)
        #expect(dates.last == at(660))
    }

    @Test func summaries() {
        #expect(RingSettings.recommended.summary(overcount: true)
            == "Rings 5 seconds at zero, then a pulse every minute for 10 minutes.")
        #expect(RingSettings.recommended.summary(overcount: false) == "Rings until stopped.")
        let silent = RingSettings(overtimeRing: .once, reminders: OvertimeReminders(interval: nil))
        #expect(silent.summary(overcount: true) == "Rings once at zero, then counts silently.")
    }

    @Test func labels() {
        #expect(RingDuration.presets.map(\.label)
            == ["Once", "5 seconds", "15 seconds", "30 seconds", "1 minute", "5 minutes", "Until stopped"])
    }

    @Test func systemNotesAreEmptyWhenTheSystemMatches() {
        #expect(RingSettings.recommended.systemNotes(overcount: false, usesAlarmKit: true).isEmpty)
        #expect(RingSettings(ring: .once).systemNotes(overcount: false, usesAlarmKit: false).isEmpty)
        #expect(!RingSettings(ring: .once).systemNotes(overcount: false, usesAlarmKit: true).isEmpty)
        #expect(!RingSettings.recommended.systemNotes(overcount: false, usesAlarmKit: false).isEmpty)
    }

    @Test func alertConfigSavedWithoutRingDecodes() throws {
        let json = """
        {"halfway":false,"remainingMarks":[],"announceSegments":true,"speak":true,"haptics":true,\
        "overtimeRepeat":60,"overtimeMaxRepeats":10}
        """
        let config = try JSONDecoder().decode(AlertConfig.self, from: Data(json.utf8))
        #expect(config.ring == nil)
        #expect(config == AlertConfig())
    }

    @Test func ringSettingsSurviveEncoding() throws {
        let ring = RingSettings(overtimeRing: .untilStopped, reminders: OvertimeReminders(interval: nil, maxCount: nil),
                                segmentRing: .seconds(15))
        let config = AlertConfig(ring: ring)
        let decoded = try JSONDecoder().decode(AlertConfig.self, from: JSONEncoder().encode(config))
        #expect(decoded.ring == ring)
    }
}
