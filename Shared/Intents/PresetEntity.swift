import AppIntents
import Foundation
import TimerKit

/// A built-in preset (`Presets.all`), identified by its canonical (English) name, which
/// stays the same in every language; shown with its localized name.
struct PresetEntity: AppEntity, Identifiable, Hashable, Sendable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Preset"
    static let defaultQuery = PresetEntityQuery()

    /// The canonical preset name (unique within `Presets.all`).
    var id: String
    var symbol: String
    var colorHex: String
    var summary: String

    /// The name in the user's language.
    var name: String { PresetText.localizedName(id) }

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

    /// The library definition this entity stands for, in the user's language.
    var definition: TimerDefinition? { Presets.all.first { $0.name == id }.map(PresetText.localized) }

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
        return PresetEntity.all.filter {
            $0.name.localizedStandardContains(needle) || $0.id.localizedStandardContains(needle)
        }
    }

    func suggestedEntities() async throws -> [PresetEntity] {
        PresetEntity.all
    }

    func defaultResult() async -> PresetEntity? {
        PresetEntity.fallback
    }
}
