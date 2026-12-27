import AppIntents

/// Siri / Spotlight / Shortcuts phrases. Call `TimersShortcuts.updateAppShortcutParameters()`
/// after the timer library changes so timer names are recognized in phrases.
struct TimersShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartTimerIntent(),
            phrases: [
                "Start \(\.$timer) in \(.applicationName)",
                "Start the \(\.$timer) timer in \(.applicationName)",
                "Start a \(.applicationName) timer",
            ],
            shortTitle: "Start Timer",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: PauseTimerIntent(),
            phrases: [
                "Pause \(\.$timer) in \(.applicationName)",
                "Pause the \(\.$timer) timer in \(.applicationName)",
                "Pause a \(.applicationName) timer",
            ],
            shortTitle: "Pause Timer",
            systemImageName: "pause.fill"
        )
        AppShortcut(
            intent: ResumeTimerIntent(),
            phrases: [
                "Resume \(\.$timer) in \(.applicationName)",
                "Resume a \(.applicationName) timer",
            ],
            shortTitle: "Resume Timer",
            systemImageName: "playpause.fill"
        )
        AppShortcut(
            intent: StopTimerIntent(),
            phrases: [
                "Stop \(\.$timer) in \(.applicationName)",
                "Stop the \(\.$timer) timer in \(.applicationName)",
                "Stop a \(.applicationName) timer",
            ],
            shortTitle: "Stop Timer",
            systemImageName: "stop.fill"
        )
        AppShortcut(
            intent: AddTimeIntent(),
            phrases: [
                "Add time to \(\.$timer) in \(.applicationName)",
            ],
            shortTitle: "Add Time",
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: StartPresetIntent(),
            phrases: [
                "Start \(\.$preset) preset in \(.applicationName)",
                "Start a \(\.$preset) in \(.applicationName)",
                "Start a preset in \(.applicationName)",
            ],
            shortTitle: "Start Preset",
            systemImageName: "square.grid.2x2"
        )
        AppShortcut(
            intent: CreateTimerFromTextIntent(),
            phrases: [
                "Create a timer from text in \(.applicationName)",
                "Type a timer in \(.applicationName)",
            ],
            shortTitle: "Timer from Text",
            systemImageName: "keyboard"
        )
        AppShortcut(
            intent: GetRemainingTimeIntent(),
            phrases: [
                "How much time is left on \(\.$timer) in \(.applicationName)",
                "How long is left on \(\.$timer) in \(.applicationName)",
                "Check \(\.$timer) in \(.applicationName)",
                "How much time is left in \(.applicationName)",
            ],
            shortTitle: "Time Left",
            systemImageName: "hourglass"
        )
    }

    static var shortcutTileColor: ShortcutTileColor { .orange }
}
