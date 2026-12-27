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

    static func load() -> AppSettings {
        guard let data = AppGroup.defaults.data(forKey: key),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            var fresh = AppSettings()
            // Settings never saved but a store exists: an install from before ring settings,
            // whose timers keep ringing as they did.
            if FileManager.default.fileExists(atPath: TimersSchema.storeURL.path(percentEncoded: false)) {
                fresh.ringDefault = nil
            }
            // Saved at once: the store is created right after, so the next launch would
            // otherwise take this fresh install for an old one.
            if !AppGroup.isExtension, !AppGroup.isUITesting { fresh.save() }
            return fresh
        }
        return settings
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { AppGroup.defaults.set(data, forKey: Self.key) }
    }
}

/// Typeface choices for timer digits. All are bold and use monospaced digits so
/// the numbers don't jitter while counting.
enum TimerFontStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case standard, rounded, condensed, mono, serif, heavy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: String(localized: "SF Pro")
        case .rounded: String(localized: "Rounded")
        case .condensed: String(localized: "Condensed")
        case .mono: String(localized: "Monospaced")
        case .serif: String(localized: "Serif")
        case .heavy: String(localized: "Heavy")
        }
    }
}
