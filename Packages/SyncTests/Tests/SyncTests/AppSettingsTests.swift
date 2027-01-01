import Foundation
import Testing
import TimerKit
@testable import SyncCore

/// Stored settings: what one version wrote, any later or damaged state still reads key by key.
struct AppSettingsTests {
    private static let key = "appSettings.v1"

    /// JSON as the current version writes it, with every key set to a non-default value.
    private static let saved = """
        {
          "defaultCountIn": {"seconds": 10, "sound": false, "haptic": false, "spoken": false},
          "defaultSound": "gong",
          "boardLayout": "list",
          "useAlarmKit": false,
          "speakAnnouncements": false,
          "hapticsEnabled": false,
          "keepScreenOn": true,
          "quickAdd": [5, 30],
          "timerFont": "serif",
          "startQuickAddMatchesQuickAdd": false,
          "startQuickAdd": [60, 600],
          "countdownVoiceChoice": "both",
          "ringDefault": {
            "ring": {"seconds": {"_0": 30}},
            "overtimeRing": {"once": {}},
            "reminders": {"interval": 120, "maxCount": 3, "quietSound": false},
            "risingVolume": true,
            "vibrationOnly": true,
            "segmentRing": {"untilStopped": {}}
          }
        }
        """

    private static var everything: AppSettings {
        var settings = AppSettings()
        settings.defaultCountIn = CountIn(seconds: 10, sound: false, haptic: false, spoken: false)
        settings.defaultSound = "gong"
        settings.boardLayout = .list
        settings.useAlarmKit = false
        settings.speakAnnouncements = false
        settings.hapticsEnabled = false
        settings.keepScreenOn = true
        settings.quickAdd = [5, 30]
        settings.timerFont = .serif
        settings.startQuickAddMatchesQuickAdd = false
        settings.startQuickAdd = [60, 600]
        settings.countdownVoiceChoice = .both
        settings.ringDefault = RingSettings(
            ring: .seconds(30),
            overtimeRing: .once,
            reminders: OvertimeReminders(interval: 120, maxCount: 3, quietSound: false),
            risingVolume: true,
            vibrationOnly: true,
            segmentRing: .untilStopped
        )
        return settings
    }

    private func decode(_ json: String) throws -> AppSettings {
        try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
    }

    /// `saved` with `change` applied to its top-level object.
    private func decode(changing change: (inout [String: Any]) -> Void) throws -> AppSettings {
        var object = try #require(try JSONSerialization.jsonObject(with: Data(Self.saved.utf8)) as? [String: Any])
        change(&object)
        return try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func withSuite(_ body: (UserDefaults) throws -> Void) throws {
        let suite = "AppSettingsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(defaults)
    }

    @Test func everyPropertySurvivesSaveAndLoad() throws {
        try withSuite { defaults in
            Self.everything.save(to: defaults)
            #expect(AppSettings.load(from: defaults) == Self.everything)
        }
    }

    @Test func currentFormatDecodes() throws {
        #expect(try decode(Self.saved) == Self.everything)
    }

    @Test func unknownCaseLosesOnlyThatValue() throws {
        var expected = Self.everything
        expected.timerFont = nil
        #expect(try decode(changing: { $0["timerFont"] = "handwritten" }) == expected)

        expected = Self.everything
        expected.boardLayout = .grid
        #expect(try decode(changing: { $0["boardLayout"] = "carousel" }) == expected)

        expected = Self.everything
        expected.countdownVoiceChoice = nil
        #expect(try decode(changing: { $0["countdownVoiceChoice"] = "choir" }) == expected)
    }

    @Test func missingKeysGiveDefaults() throws {
        var expected = AppSettings()
        expected.ringDefault = nil
        #expect(try decode("{}") == expected)
    }

    @Test func absentRingDefaultStaysNil() throws {
        var expected = Self.everything
        expected.ringDefault = nil
        #expect(try decode(changing: { $0["ringDefault"] = nil }) == expected)
        #expect(try decode(changing: { $0["ringDefault"] = "loud" }) == expected)
    }

    @Test func wrongTypeKeepsTheOthers() throws {
        var expected = Self.everything
        expected.keepScreenOn = false
        #expect(try decode(changing: { $0["keepScreenOn"] = "yes" }) == expected)

        expected = Self.everything
        expected.quickAdd = nil
        #expect(try decode(changing: { $0["quickAdd"] = 5 }) == expected)
    }

    @Test(arguments: [(-5, 0), (600, 60)])
    func countInIsClamped(stored: Int, expected: Int) throws {
        let settings = try decode(changing: {
            $0["defaultCountIn"] = ["seconds": stored, "sound": true, "haptic": true, "spoken": true]
        })
        #expect(settings.defaultCountIn.seconds == expected)
    }

    @Test func nonsenseRingValuesAreClamped() throws {
        let ring = try #require(try decode(changing: {
            $0["ringDefault"] = [
                "ring": ["seconds": ["_0": 0.5]],
                "overtimeRing": ["seconds": ["_0": -3]],
                "reminders": ["interval": 0, "maxCount": -2, "quietSound": true],
                "risingVolume": false,
                "vibrationOnly": false,
                "segmentRing": ["seconds": ["_0": 0]],
            ] as [String: Any]
        }).ringDefault)
        #expect(ring.ring == .once)
        #expect(ring.overtimeRing == .once)
        #expect(ring.segmentRing == .once)
        #expect(ring.reminders.interval == nil)
        #expect(ring.reminders.maxCount == 0)
    }

    @Test func unreadableFieldLosesOnlyItselfInAGroup() throws {
        var expected = Self.everything
        expected.ringDefault?.overtimeRing = RingSettings().overtimeRing
        expected.ringDefault?.reminders.maxCount = OvertimeReminders().maxCount
        expected.defaultCountIn.sound = CountIn().sound
        let settings = try decode(changing: {
            var ring = $0["ringDefault"] as? [String: Any] ?? [:]
            ring["overtimeRing"] = ["fanfare": [String: Any]()]
            ring["reminders"] = ["interval": 120, "maxCount": "often", "quietSound": false] as [String: Any]
            $0["ringDefault"] = ring
            $0["defaultCountIn"] = ["seconds": 10, "sound": "loud", "haptic": false, "spoken": false] as [String: Any]
        })
        #expect(settings == expected)
    }

    /// Nothing stored for them means "no reminders" and "no limit", not the defaults.
    @Test func absentReminderValuesStayNil() throws {
        let settings = try decode(changing: {
            var ring = $0["ringDefault"] as? [String: Any] ?? [:]
            ring["reminders"] = ["quietSound": false]
            $0["ringDefault"] = ring
        })
        #expect(settings.ringDefault?.reminders.interval == nil)
        #expect(settings.ringDefault?.reminders.maxCount == nil)
    }

    @Test func hugeNumbersAreDropped() throws {
        let settings = try decode(changing: {
            $0["quickAdd"] = [1e300, 30]
            $0["ringDefault"] = [
                "ring": ["seconds": ["_0": 1e300]],
                "overtimeRing": ["once": [String: Any]()],
                "reminders": ["interval": 1e300, "maxCount": 5_000, "quietSound": true] as [String: Any],
                "risingVolume": false,
                "vibrationOnly": false,
            ] as [String: Any]
        })
        #expect(settings.quickAddAmounts == [30])
        #expect(settings.ringDefault?.ring == .untilStopped)
        #expect(settings.ringDefault?.reminders.interval == nil)
        #expect(settings.ringDefault?.reminders.maxCount == 1_000)
    }

    @Test(arguments: ["", "trombone"])
    func unknownSoundGivesTheDefault(stored: String) throws {
        #expect(try decode(changing: { $0["defaultSound"] = stored }).defaultSound == SoundLibrary.defaultSound)
    }

    @Test func emptyButtonListsGiveTheDefaultButtons() throws {
        let settings = try decode(changing: { $0["quickAdd"] = [Double](); $0["startQuickAdd"] = [0, -5] })
        #expect(settings.quickAddAmounts == QuickAdd.defaultAmounts)
        #expect(settings.customStartQuickAddAmounts == QuickAdd.defaultAmounts)
    }

    @Test func unreadableDataFallsBackWithoutOverwriting() throws {
        try withSuite { defaults in
            let data = Data("[1, 2".utf8)
            defaults.set(data, forKey: Self.key)

            let settings = AppSettings.load(from: defaults)

            var expected = AppSettings()
            // Depends on whether a store file exists.
            expected.ringDefault = settings.ringDefault
            #expect(settings == expected)
            #expect(defaults.data(forKey: Self.key) == data)
        }
    }
}
