import AppIntents

/// Answers on the watch for every running timer, its own and the iPhone's, without opening the app.
struct WatchTimeLeftIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Remaining Time"
    static let description: IntentDescription? = IntentDescription("Tells you how much time your running timers have left.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let commands = try await TimerCommands()
        let targets = commands.targets(for: .timeLeft)
        guard !targets.isEmpty else { throw TimerCommands.Failure.noneRunning }
        let text = commands.timeLeft(targets)
        return .result(value: text, dialog: "\(text)")
    }
}

/// The watch's own Siri phrases: the iPhone app's shortcuts do not run on the watch.
struct WatchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: WatchStartPresetIntent(),
            phrases: [
                "Start \(\.$preset) preset in \(.applicationName)",
                "Start a \(\.$preset) in \(.applicationName)",
                "Start a preset in \(.applicationName)",
            ],
            shortTitle: "Start Preset",
            systemImageName: "square.grid.2x2"
        )
        AppShortcut(
            intent: WatchStartStopwatchIntent(),
            phrases: [
                "Start the stopwatch in \(.applicationName)",
                "Start a \(.applicationName) stopwatch",
            ],
            shortTitle: "Start Stopwatch",
            systemImageName: "stopwatch"
        )
        AppShortcut(
            intent: WatchTimeLeftIntent(),
            phrases: [
                "How much time is left in \(.applicationName)",
                "How long is left in \(.applicationName)",
            ],
            shortTitle: "Time Left",
            systemImageName: "hourglass"
        )
    }

    static var shortcutTileColor: ShortcutTileColor { .orange }
}
