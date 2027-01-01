import Foundation
import TimerKit

/// App-group constants shared by the app, widget extension and intents.
enum AppGroup {
    static let identifier = "group.com.samuelshuster.timersmax"

    /// Shared container; falls back to Application Support when the app group
    /// is unavailable (unsigned builds).
    static var containerURL: URL {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
            return url
        }
        let url = URL.applicationSupportDirectory
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var defaults: UserDefaults { UserDefaults(suiteName: identifier) ?? .standard }

    static var isExtension: Bool { Bundle.main.bundleURL.pathExtension == "appex" }

    /// True when launched by UI tests (`-uitest`): in-memory store, no permission prompts.
    static var isUITesting: Bool { ProcessInfo.processInfo.arguments.contains("-uitest") }
}

/// App-wide preferences, stored in the app-group defaults so intents and widgets see them.
struct AppSettings: Codable, Hashable, Sendable {
    enum BoardLayout: String, Codable, CaseIterable, Sendable { case grid, list }

    var defaultCountIn: CountIn = CountIn(seconds: 3)
    var defaultSound: String = SoundLibrary.defaultSound
    var boardLayout: BoardLayout = .grid
    /// Use AlarmKit system alarms when authorized (otherwise notifications).
    var useAlarmKit: Bool = true
    var speakAnnouncements: Bool = true
    var hapticsEnabled: Bool = true
    var keepScreenOn: Bool = false
    /// Default quick-add ("+N") amounts in seconds; nil = `QuickAdd.defaultAmounts`.
    /// Optional so settings saved by older builds still decode.
    var quickAdd: [TimeInterval]?
    /// Typeface of the big timer digits; nil = `.standard`.
    var timerFont: TimerFontStyle?

    /// Start-time buttons: nil/true = same as the quick-add buttons; false = `startQuickAdd`.
    var startQuickAddMatchesQuickAdd: Bool?
    /// Separate default start-time amounts in seconds; nil = `QuickAdd.defaultAmounts`.
    var startQuickAdd: [TimeInterval]?

    /// Count-in and final-count ticks as beeps, spoken numbers or both; nil = `.beep`.
    var countdownVoiceChoice: CountdownVoice?
    /// Default ring for timers without their own (`AlertConfig.ring`). nil = today's
    /// behaviour (`RingSettings.legacy`): settings saved before this existed decode as nil,
    /// so existing installs keep ringing as before until changed. Fresh installs start
    /// with `.recommended` (see `load()`).
    var ringDefault: RingSettings? = .recommended

    var countdownVoice: CountdownVoice {
        get { countdownVoiceChoice ?? .beep }
        set { countdownVoiceChoice = newValue }
    }

    /// How `definition` rings: its own setting, else the default, else today's behaviour.
    /// A timer whose overtime repeat was set by hand before ring settings existed keeps
    /// that (as `legacy`) rather than following a later default.
    func ring(for definition: TimerDefinition) -> RingSettings {
        if let own = definition.alerts.ring { return own }
        let stock = AlertConfig()
        let customized = definition.alerts.overtimeRepeat != stock.overtimeRepeat
            || definition.alerts.overtimeMaxRepeats != stock.overtimeMaxRepeats
        if customized { return .legacy(definition.alerts) }
        return ringDefault ?? .legacy(definition.alerts)
    }

    var startQuickAddFollowsQuickAdd: Bool {
        get { startQuickAddMatchesQuickAdd ?? true }
        set { startQuickAddMatchesQuickAdd = newValue }
    }

    /// The separate start-time list (used when `startQuickAddFollowsQuickAdd` is off).
    var customStartQuickAddAmounts: [TimeInterval] {
        get { QuickAdd.normalized(startQuickAdd ?? QuickAdd.defaultAmounts) }
        set { startQuickAdd = QuickAdd.normalized(newValue) }
    }

    /// Default start-time amounts: the quick-add buttons or the separate list.
    var startQuickAddAmounts: [TimeInterval] {
        startQuickAddFollowsQuickAdd ? quickAddAmounts : customStartQuickAddAmounts
    }

    var quickAddAmounts: [TimeInterval] {
        get { QuickAdd.normalized(quickAdd ?? QuickAdd.defaultAmounts) }
        set { quickAdd = QuickAdd.normalized(newValue) }
    }

    var timerFontStyle: TimerFontStyle {
        get { timerFont ?? .standard }
        set { timerFont = newValue }
    }

    private static let key = "appSettings.v1"

    /// The stored settings. Without any, fresh ones, which the app saves at once. Data that is not
    /// a JSON object also gives fresh ones but stays stored until the next `save`.
    static func load(from defaults: UserDefaults = AppGroup.defaults) -> AppSettings {
        let data = defaults.data(forKey: key)
        if let data, let settings = try? JSONDecoder().decode(AppSettings.self, from: data) { return settings }
        var fresh = AppSettings()
        // No readable settings but a store exists: an install from before ring settings,
        // whose timers keep ringing as they did.
        if FileManager.default.fileExists(atPath: TimersSchema.storeURL.path(percentEncoded: false)) {
            fresh.ringDefault = nil
        }
        // Saved at once: the store is created right after, so the next launch would
        // otherwise take this fresh install for an old one.
        if data == nil, !AppGroup.isExtension, !AppGroup.isUITesting { fresh.save(to: defaults) }
        return fresh
    }

    func save(to defaults: UserDefaults = AppGroup.defaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

extension AppSettings {
    /// Reads every key on its own: a missing or unreadable one (say a font of a newer version)
    /// gives that property's default, nil for optionals, and keeps the others.
    /// Throws only when the data is not a keyed object.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys) -> T? {
            try? container.decodeIfPresent(T.self, forKey: key)
        }
        func amounts(_ key: CodingKeys) -> [TimeInterval]? {
            let stored: [TimeInterval]? = read(key)
            // An empty list would show no buttons at all, which the settings never allow.
            return stored.map { QuickAdd.normalized($0.filter(StoredLimits.interval.contains)) }
                .flatMap { $0.isEmpty ? nil : $0 }
        }

        self.init()
        if let fields = StoredFields(in: container, forKey: .defaultCountIn) {
            defaultCountIn = CountIn(
                seconds: min(max(fields.value("seconds", or: defaultCountIn.seconds), 0), 60),
                sound: fields.value("sound", or: defaultCountIn.sound),
                haptic: fields.value("haptic", or: defaultCountIn.haptic),
                spoken: fields.value("spoken", or: defaultCountIn.spoken))
        }
        if let sound: String = read(.defaultSound), SoundLibrary.all.contains(sound) { defaultSound = sound }
        boardLayout = read(.boardLayout) ?? boardLayout
        useAlarmKit = read(.useAlarmKit) ?? useAlarmKit
        speakAnnouncements = read(.speakAnnouncements) ?? speakAnnouncements
        hapticsEnabled = read(.hapticsEnabled) ?? hapticsEnabled
        keepScreenOn = read(.keepScreenOn) ?? keepScreenOn
        quickAdd = amounts(.quickAdd)
        timerFont = read(.timerFont)
        startQuickAddMatchesQuickAdd = read(.startQuickAddMatchesQuickAdd)
        startQuickAdd = amounts(.startQuickAdd)
        countdownVoiceChoice = read(.countdownVoiceChoice)
        // Absent stays nil, not `.recommended`.
        ringDefault = StoredFields(in: container, forKey: .ringDefault).map(RingSettings.init(stored:))
    }
}

/// Bounds of stored numbers. Values beyond them would trap when they are formatted.
private enum StoredLimits {
    static let interval: ClosedRange<TimeInterval> = 1...36_000_000
    static let ring: ClosedRange<TimeInterval> = 1...3_600
    static let reminders = 0...1_000
}

/// The fields of a stored group, each read on its own: an unreadable one costs only itself.
private struct StoredFields {
    struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(_ name: String) { stringValue = name }
        init?(stringValue: String) { self.init(stringValue) }
        init?(intValue: Int) { nil }
    }

    private let container: KeyedDecodingContainer<Key>

    /// Nil when there is no such group, or something else in its place.
    init?<Parent: CodingKey>(in parent: KeyedDecodingContainer<Parent>, forKey key: Parent) {
        guard let nested = try? parent.nestedContainer(keyedBy: Key.self, forKey: key) else { return nil }
        container = nested
    }

    func value<T: Decodable>(_ name: String, or fallback: T) -> T {
        (try? container.decode(T.self, forKey: Key(name))) ?? fallback
    }

    /// Nil when nothing is stored, which means "off" or "no limit"; `fallback` only for an unreadable value.
    func optional<T: Decodable>(_ name: String, or fallback: T?) -> T? {
        let key = Key(name)
        guard container.contains(key), (try? container.decodeNil(forKey: key)) != true else { return nil }
        return (try? container.decode(T.self, forKey: key)) ?? fallback
    }

    func group(_ name: String) -> StoredFields? { StoredFields(in: container, forKey: Key(name)) }
}

private extension RingSettings {
    init(stored fields: StoredFields) {
        let stock = RingSettings()
        var reminders = stock.reminders
        if let group = fields.group("reminders") {
            let interval: TimeInterval? = group.optional("interval", or: reminders.interval)
            let count: Int? = group.optional("maxCount", or: reminders.maxCount)
            reminders = OvertimeReminders(
                interval: interval.flatMap { StoredLimits.interval.contains($0) ? $0 : nil },
                maxCount: count.map { min(max($0, StoredLimits.reminders.lowerBound), StoredLimits.reminders.upperBound) },
                quietSound: group.value("quietSound", or: reminders.quietSound))
        }
        let segmentRing: RingDuration? = fields.optional("segmentRing", or: stock.segmentRing)
        self.init(
            ring: fields.value("ring", or: stock.ring).sanitized,
            overtimeRing: fields.value("overtimeRing", or: stock.overtimeRing).sanitized,
            reminders: reminders,
            risingVolume: fields.value("risingVolume", or: stock.risingVolume),
            vibrationOnly: fields.value("vibrationOnly", or: stock.vibrationOnly),
            segmentRing: segmentRing?.sanitized)
    }
}

private extension RingDuration {
    /// A fixed length that makes no sense becomes `once` when it is too short, `untilStopped` when too long.
    var sanitized: RingDuration {
        guard case .seconds(let length) = self, !StoredLimits.ring.contains(length) else { return self }
        return length > StoredLimits.ring.upperBound ? .untilStopped : .once
    }
}

/// Typeface choices for timer digits. All are bold and use monospaced digits so
/// the numbers don't jitter while counting.
enum TimerFontStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case standard, rounded, condensed, mono, serif, heavy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: String(localized: "Standard")
        case .rounded: String(localized: "Rounded")
        case .condensed: String(localized: "Condensed")
        case .mono: String(localized: "Monospaced")
        case .serif: String(localized: "Serif")
        case .heavy: String(localized: "Heavy")
        }
    }
}
