import AppIntents
import Foundation
import TimerKit

// In the watch app and its widget extension. Only the app can plan alerts, save and tell the
// iPhone, so these intents open it and start there.

/// What an intent asks the watch app to start.
enum WatchStartRequest: Sendable {
    case preset(TimerDefinition)
    case stopwatch
}

/// The way from an intent to the app's start, which returns the sentence to answer with.
@MainActor
enum WatchStartHook {
    /// Set by the watch app; nil in the widget extension.
    static var start: (@MainActor (WatchStartRequest) async throws -> String)?

    static func perform(_ request: WatchStartRequest) async throws -> String {
        guard let start else { throw WatchStartError.notInApp }
        return try await start(request)
    }
}

enum WatchStartError: Error, CustomLocalizedStringResourceConvertible {
    case notInApp

    var localizedStringResource: LocalizedStringResource { "Open Timers Max to start a timer." }
}

/// A built-in preset the watch can start, identified by its canonical (English) name.
struct WatchPresetEntity: AppEntity, Identifiable, Hashable, Sendable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Preset"
    static let defaultQuery = WatchPresetQuery()

    var id: String
    var symbol: String
    var colorHex: String
    var summary: String

    /// The name in the user's language.
    var name: String { PresetText.localizedName(id) }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(summary)",
                              image: DisplayRepresentation.Image(systemName: symbol))
    }

    /// The library definition, in the user's language.
    var definition: TimerDefinition? { Presets.all.first { $0.name == id }.map(PresetText.localized) }

    /// Clock-time presets are left out: their alarm needs the iPhone.
    static var all: [WatchPresetEntity] {
        let alarms = Set(Presets.all.filter { if case .alarm = $0.kind { true } else { false } }.map(\.name))
        return WidgetSnapshot.presetEntries.filter { !alarms.contains($0.name) }
            .map { WatchPresetEntity(id: $0.name, symbol: $0.symbol, colorHex: $0.colorHex, summary: $0.summary) }
    }

    static func named(_ id: String) -> WatchPresetEntity? { all.first { $0.id == id } }

    /// Default for the configurable control: Tea, else the first preset.
    static var fallback: WatchPresetEntity? { named("Tea") ?? all.first }
}

struct WatchPresetQuery: EntityStringQuery {
    func entities(for identifiers: [WatchPresetEntity.ID]) async throws -> [WatchPresetEntity] {
        let all = WatchPresetEntity.all
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }

    func entities(matching string: String) async throws -> [WatchPresetEntity] {
        let needle = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return WatchPresetEntity.all }
        return WatchPresetEntity.all.filter {
            $0.name.localizedStandardContains(needle) || $0.id.localizedStandardContains(needle)
        }
    }

    func suggestedEntities() async throws -> [WatchPresetEntity] {
        WatchPresetEntity.all
    }

    func defaultResult() async -> WatchPresetEntity? {
        WatchPresetEntity.fallback
    }
}

struct WatchStartPresetIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Preset"
    static let description: IntentDescription? = IntentDescription("Starts a timer from the presets library.")
    static let supportedModes: IntentModes = .foreground
    @available(watchOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }
    static var parameterSummary: some ParameterSummary { Summary("Start \(\.$preset)") }

    @Parameter(title: "Preset")
    var preset: WatchPresetEntity

    init() {}

    init(preset: WatchPresetEntity) {
        self.preset = preset
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let definition = preset.definition else { throw TimerCommands.Failure.presetNotFound }
        let sentence = try await WatchStartHook.perform(.preset(definition))
        return .result(dialog: "\(sentence)")
    }
}

struct WatchStartStopwatchIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Stopwatch"
    static let description: IntentDescription? = IntentDescription("Starts a stopwatch.")
    static let supportedModes: IntentModes = .foreground
    @available(watchOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let sentence = try await WatchStartHook.perform(.stopwatch)
        return .result(dialog: "\(sentence)")
    }
}
