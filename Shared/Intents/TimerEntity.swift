import AppIntents
import Foundation

/// A timer from the user's boards, for Siri, Shortcuts and widget buttons.
struct TimerEntity: AppEntity, Identifiable, Hashable, Sendable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Timer"
    static let defaultQuery = TimerEntityQuery()

    var id: UUID
    var name: String
    var symbol: String

    init(id: UUID, name: String, symbol: String) {
        self.id = id
        self.name = name
        self.symbol = symbol
    }

    /// Call on the main actor (SwiftData main context).
    init(item: TimerItem) {
        self.init(id: item.id, name: item.name, symbol: item.definition.symbol)
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: DisplayRepresentation.Image(systemName: symbol))
    }
}

/// Resolves timers from `TimerService.shared` (the app's SwiftData store).
struct TimerEntityQuery: EntityStringQuery {
    func entities(for identifiers: [TimerEntity.ID]) async throws -> [TimerEntity] {
        await MainActor.run {
            let service = TimerService.shared
            return identifiers.compactMap { id in service.item(id: id).map(TimerEntity.init(item:)) }
        }
    }

    func entities(matching string: String) async throws -> [TimerEntity] {
        let needle = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return await MainActor.run {
            let items = TimerService.shared.allItems()
            guard !needle.isEmpty else { return items.map(TimerEntity.init(item:)) }
            return items
                .filter { $0.name.localizedStandardContains(needle) }
                .map(TimerEntity.init(item:))
        }
    }

    func suggestedEntities() async throws -> [TimerEntity] {
        await MainActor.run {
            let service = TimerService.shared
            // Running timers first: they are the likeliest targets of pause/stop/remaining.
            let items = service.allItems()
            let active = items.filter(\.isActive)
            let idle = items.filter { !$0.isActive }
            return (active + idle).map(TimerEntity.init(item:))
        }
    }
}
