import AppIntents
import CoreSpotlight
import Foundation

extension TimerEntity: IndexedEntity {}

/// Opens one timer: what a tap on its Spotlight result does, and Siri's "open".
struct OpenTimerIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Timer"
    static let description: IntentDescription? = IntentDescription("Opens one of your timers in the app.")
    static let supportedModes: IntentModes = .foreground
    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$target)") }

    @Parameter(title: "Timer")
    var target: TimerEntity

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        // The same path as a tapped notification: a deleted timer shows the board.
        TimerService.shared.openTimerID = target.id
        return .result()
    }
}

/// Keeps the user's timers in Spotlight, which Siri searches too.
@MainActor
enum TimerSpotlight {
    private static var isOutdated = false
    private static var worker: Task<Void, Never>?

    /// Replaces the index shortly: edits that follow each other closely cause one update.
    static func setNeedsUpdate() {
        guard !AppGroup.isUITesting else { return }
        isOutdated = true
        guard worker == nil else { return }
        worker = Task {
            while isOutdated {
                try? await Task.sleep(for: .seconds(1))
                isOutdated = false
                await replaceIndex(with: TimerService.shared.allItems().map(TimerEntity.init(item:)))
            }
            worker = nil
        }
    }

    private nonisolated static func replaceIndex(with timers: [TimerEntity]) async {
        let index = CSSearchableIndex(name: "Timers", protectionClass: .completeUntilFirstUserAuthentication)
        // A failure leaves the old entries; the next change or launch replaces them.
        try? await index.deleteAppEntities(ofType: TimerEntity.self)
        try? await index.indexAppEntities(timers)
    }
}
