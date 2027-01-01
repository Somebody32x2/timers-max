import AppIntents
import Foundation

extension GroupAction: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Board Action"
    static let caseDisplayRepresentations: [GroupAction: DisplayRepresentation] = [
        .start: "Start All",
        .finishTogether: "Finish Together",
        .pause: "Pause All",
        .resume: "Resume All",
        .addMinute: "Add 1 Minute",
        .reset: "Reset All",
    ]
}

/// Acts on every timer of a board at once.
struct BoardActionIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Control Board Timers"
    static let description: IntentDescription? = IntentDescription("Starts, pauses, resumes, extends or resets all timers on a board.")
    static var parameterSummary: some ParameterSummary { Summary("\(\.$action) on board \(\.$board)") }

    @Parameter(title: "Action")
    var action: GroupAction

    @Parameter(title: "Board Name")
    var board: String

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let service = try await TimerCommands().service
        guard let target = service.boards().first(where: { $0.name.localizedCaseInsensitiveCompare(board) == .orderedSame }) else {
            throw BoardNotFound(board: board)
        }
        service.perform(action, on: service.allItems().filter { $0.board?.id == target.id })
        await service.settle()
        let title = String(localized: GroupAction.caseDisplayRepresentations[action]?.title ?? "Board Action")
        return .result(dialog: "\(title): \(target.name)")
    }
}

private struct BoardNotFound: Error, CustomLocalizedStringResourceConvertible {
    var board: String

    var localizedStringResource: LocalizedStringResource { "There is no board named \(board)" }
}
