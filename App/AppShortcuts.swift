import AppIntents

/// Siri / Spotlight / Shortcuts phrases. Call `TimersShortcuts.updateAppShortcutParameters()`
/// after the timer library changes so timer names are recognized in phrases.
struct TimersShortcuts: AppShortcutsProvider {
    /// At most 10 (the system's limit), most useful first.
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartTimerIntent(),
            phrases: [
                "Start \(\.$timer) in \(.applicationName)",
                "Start a \(.applicationName) timer",
            ],
            shortTitle: "Start Timer",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: StartPresetIntent(),
            phrases: [
                "Start a \(\.$preset) in \(.applicationName)",
                "Start \(\.$preset) preset in \(.applicationName)",
                "Start a preset in \(.applicationName)",
            ],
            shortTitle: "Start Preset",
            systemImageName: "square.grid.2x2"
        )
        AppShortcut(
            intent: GetRemainingTimeIntent(),
            phrases: [
                "How much time is left in \(.applicationName)",
                "How long is left in \(.applicationName)",
                "How much time is left on \(\.$timer) in \(.applicationName)",
                "How long is left on \(\.$timer) in \(.applicationName)",
            ],
            shortTitle: "Time Left",
            systemImageName: "hourglass"
        )
        AppShortcut(
            intent: PauseTimerIntent(),
            phrases: [
                "Pause my timer in \(.applicationName)",
                "Pause the timer in \(.applicationName)",
                "Pause \(\.$timer) in \(.applicationName)",
                "Pause a \(.applicationName) timer",
            ],
            shortTitle: "Pause Timer",
            systemImageName: "pause.fill"
        )
        AppShortcut(
            intent: ResumeTimerIntent(),
            phrases: [
                "Resume my timer in \(.applicationName)",
                "Resume the timer in \(.applicationName)",
                "Resume \(\.$timer) in \(.applicationName)",
                "Resume a \(.applicationName) timer",
            ],
            shortTitle: "Resume Timer",
            systemImageName: "playpause.fill"
        )
        AppShortcut(
            intent: StopTimerIntent(),
            phrases: [
                "Stop the timer in \(.applicationName)",
                "Stop my timer in \(.applicationName)",
                "Stop \(\.$timer) in \(.applicationName)",
                "Stop a \(.applicationName) timer",
            ],
            shortTitle: "Stop Timer",
            systemImageName: "stop.fill"
        )
        AppShortcut(
            intent: AddTimeIntent(),
            phrases: [
                "Add a minute in \(.applicationName)",
                "Add time in \(.applicationName)",
                "Add a minute to \(\.$timer) in \(.applicationName)",
                "Add time to \(\.$timer) in \(.applicationName)",
            ],
            shortTitle: "Add Time",
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: StartStopwatchIntent(),
            phrases: [
                "Start the stopwatch in \(.applicationName)",
                "Start a stopwatch in \(.applicationName)",
                "Start a \(.applicationName) stopwatch",
            ],
            shortTitle: "Start Stopwatch",
            systemImageName: "stopwatch"
        )
        AppShortcut(
            intent: LapTimerIntent(),
            phrases: [
                "Lap in \(.applicationName)",
                "Lap the stopwatch in \(.applicationName)",
                "Record a lap in \(.applicationName)",
                "Lap \(\.$timer) in \(.applicationName)",
            ],
            shortTitle: "Lap Stopwatch",
            systemImageName: "flag"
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
    }

    static var shortcutTileColor: ShortcutTileColor { .orange }
}
