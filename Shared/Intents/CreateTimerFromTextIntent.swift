import AppIntents
import TimerKit

/// The part of the text that could not be understood, for Siri / Shortcuts.
struct TimerTextIntentError: Error, CustomLocalizedStringResourceConvertible {
    var reason: String

    var localizedStringResource: LocalizedStringResource { "\(reason)" }
}

/// Creates a timer from text such as "pasta 9 min" or "25/5 x4 then 15".
struct CreateTimerFromTextIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Create Timer from Text"
    static let description: IntentDescription? = IntentDescription(
        "Creates a timer from text like “pasta 9 min”, “3x 45s work 15s rest” or “at 17:30”."
    )
    static var parameterSummary: some ParameterSummary {
        Summary("Create a timer from \(\.$text)") {
            \.$startNow
        }
    }

    @Parameter(title: "Text", requestValueDialog: "What timer?")
    var text: String

    @Parameter(title: "Start Now", default: true)
    var startNow: Bool

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let parsed: ParsedTimer
        switch TimerTextParser.parse(text) {
        case .success(let value):
            parsed = value
        case .failure(let error):
            throw TimerTextIntentError(reason: "\(error.message) (in “\(text)”: “\(error.excerpt(of: text))”)")
        }
        let service = TimerService.shared
        guard service.storeError == nil else { throw TimerIntentError.storeUnavailable }
        service.refresh()
        let item = service.create(parsed.definition())
        if startNow { service.start(item) }
        await service.settle()
        let dialog = startNow
            ? String(localized: "Started \(item.name): \(parsed.summary)")
            : String(localized: "Added \(item.name): \(parsed.summary)")
        return .result(value: item.name, dialog: "\(dialog)")
    }
}
