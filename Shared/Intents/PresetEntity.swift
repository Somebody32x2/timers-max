import AppIntents
import Foundation
import TimerKit

/// A built-in preset (`Presets.all`), identified by its name.
struct PresetEntity: AppEntity, Identifiable, Hashable, Sendable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Preset"
    static let defaultQuery = PresetEntityQuery()

    /// The preset name (unique within `Presets.all`).
    var id: String
    var symbol: String
    var colorHex: String
    var summary: String

    var name: String { id }

    init(_ preset: WidgetSnapshot.Preset) {
        id = preset.name
        symbol = preset.symbol
        colorHex = preset.colorHex
        summary = preset.summary
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            subtitle: "\(summary)",
            image: DisplayRepresentation.Image(systemName: symbol)
        )
    }

    /// The library definition this entity stands for.
    var definition: TimerDefinition? { Presets.all.first { $0.name == id } }

    static var all: [PresetEntity] { WidgetSnapshot.presetEntries.map(PresetEntity.init) }

    /// Default for configurable widgets and controls: Tea, else the first preset.
    static var fallback: PresetEntity? {
        let all = all
        return all.first { $0.id == "Tea" } ?? all.first
    }
}

struct PresetEntityQuery: EntityStringQuery {
    func entities(for identifiers: [PresetEntity.ID]) async throws -> [PresetEntity] {
        let all = PresetEntity.all
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }

    func entities(matching string: String) async throws -> [PresetEntity] {
        let needle = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return PresetEntity.all }
        return PresetEntity.all.filter { $0.name.localizedStandardContains(needle) }
    }

    func suggestedEntities() async throws -> [PresetEntity] {
        PresetEntity.all
    }

    func defaultResult() async -> PresetEntity? {
        PresetEntity.fallback
    }
}
