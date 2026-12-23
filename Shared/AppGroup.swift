import Foundation
import TimerKit

/// App-group constants shared by the app, widget extension and intents.
enum AppGroup {
    static let identifier = "group.com.sam.timers"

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
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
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
