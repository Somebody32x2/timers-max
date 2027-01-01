import AppIntents
import Foundation
import TimerKit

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

    /// A timer running on the other device, which this one may not have.
    init(run: TimerRun) {
        self.init(id: run.definition.id, name: run.definition.name, symbol: run.definition.symbol)
    }

    @MainActor
    init(target: TimerCommands.Target) {
        self.init(id: target.id, name: target.name,
                  symbol: target.item?.definition.symbol ?? target.run?.definition.symbol ?? "timer")
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: DisplayRepresentation.Image(systemName: symbol))
    }
}

/// Resolves timers from `TimerService.shared` (the app's SwiftData store) and the runs of the
/// other device.
struct TimerEntityQuery: EntityStringQuery {
    /// Unknown ids stay as a placeholder, so a widget or control still knows which timer was
    /// chosen; acting on it says that the timer no longer exists.
    func entities(for identifiers: [TimerEntity.ID]) async throws -> [TimerEntity] {
        await MainActor.run {
            let service = TimerService.shared
            let remote = service.peer?.peerRuns(now: .now) ?? []
            return identifiers.map { id in
                if let item = service.item(id: id) { return TimerEntity(item: item) }
                if let run = remote.first(where: { $0.definition.id == id }) { return TimerEntity(run: run) }
                let name = service.storeError == nil ? String(localized: "Deleted timer") : String(localized: "Timer")
                return TimerEntity(id: id, name: name, symbol: "questionmark")
            }
        }
    }

    func entities(matching string: String) async throws -> [TimerEntity] {
        let needle = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return await MainActor.run {
            let all = Self.all()
            guard !needle.isEmpty else { return all }
            return all.filter { $0.name.localizedStandardContains(needle) }
        }
    }

    func suggestedEntities() async throws -> [TimerEntity] {
        await MainActor.run { Self.all() }
    }

    /// Running timers of both devices first: they are the likeliest targets of pause/stop/remaining.
    @MainActor
    private static func all() -> [TimerEntity] {
        let service = TimerService.shared
        let items = service.allItems()
        let active = items.filter(\.isActive)
        var running = Set(active.map(\.id))
        let remote = (service.peer?.peerRuns(now: .now) ?? [])
            .filter { !$0.isEnded && running.insert($0.definition.id).inserted }
        let idle = items.filter { !running.contains($0.id) }
        return active.map(TimerEntity.init(item:)) + remote.map(TimerEntity.init(run:)) + idle.map(TimerEntity.init(item:))
    }
}
