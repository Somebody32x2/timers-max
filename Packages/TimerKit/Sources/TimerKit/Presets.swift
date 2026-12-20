import Foundation

/// Built-in presets library.
public enum Presets {
    public static func pomodoro() -> TimerDefinition {
        let focus = ProgramNode.segment(Segment(name: "Focus", role: .work, duration: 25 * 60))
        let short = ProgramNode.segment(Segment(name: "Short break", role: .rest, duration: 5 * 60))
        let long = ProgramNode.segment(Segment(name: "Long break", role: .rest, duration: 15 * 60, colorHex: "#0091FF"))
        let block = ProgramNode.block(ProgramBlock(name: "Pomodoros", repeats: 3, children: [focus, short]))
        return TimerDefinition(
            name: "Pomodoro", colorHex: "#E5484D", symbol: "brain.head.profile",
            notes: "4 × 25 min focus with short breaks, then a long break.",
            kind: .program(Program(nodes: [block, focus, long])),
            countIn: .off, overcount: false,
            alerts: AlertConfig(remainingMarks: [60])
        )
    }

    public static func tabata() -> TimerDefinition {
        TimerDefinition(
            name: "Tabata", colorHex: "#F76808", symbol: "flame",
            notes: "8 rounds of 20 s work / 10 s rest.",
            kind: .program(Program(nodes: [
                .segment(Segment(role: .prepare, duration: 10)),
                .block(ProgramBlock(name: "Rounds", repeats: 8, children: [
                    .segment(Segment(role: .work, duration: 20)),
                    .segment(Segment(role: .rest, duration: 10)),
                ])),
            ])),
            countIn: CountIn(seconds: 3), overcount: false
        )
    }

    public static func emom(minutes: Int = 10) -> TimerDefinition {
        TimerDefinition(
            name: "EMOM", colorHex: "#12A594", symbol: "figure.strengthtraining.traditional",
            notes: "Every minute on the minute.",
            kind: .program(Program(nodes: [
                .block(ProgramBlock(name: "Minutes", repeats: minutes, children: [
                    .segment(Segment(name: "Minute", role: .work, duration: 60)),
                ])),
            ])),
            countIn: CountIn(seconds: 5), overcount: false,
            alerts: AlertConfig(remainingMarks: [10])
        )
    }

    public static func hiit() -> TimerDefinition {
        TimerDefinition(
            name: "HIIT", colorHex: "#D6409F", symbol: "bolt.heart",
            notes: "Warm-up, 2 sets of 4 × 40/20, cool-down.",
            kind: .program(Program(nodes: [
                .segment(Segment(name: "Warm-up", role: .prepare, duration: 120)),
                .block(ProgramBlock(name: "Sets", repeats: 2, children: [
                    .block(ProgramBlock(name: "Intervals", repeats: 4, children: [
                        .segment(Segment(role: .work, duration: 40)),
                        .segment(Segment(role: .rest, duration: 20)),
                    ])),
                    .segment(Segment(name: "Set break", role: .rest, duration: 60)),
                ])),
                .segment(Segment(role: .coolDown, duration: 180)),
            ])),
            countIn: CountIn(seconds: 3), overcount: false,
            alerts: AlertConfig(halfway: true)
        )
    }

    public static func countdown(_ name: String, minutes: Double, symbol: String, colorHex: String) -> TimerDefinition {
        TimerDefinition(name: name, colorHex: colorHex, symbol: symbol, kind: .countdown(minutes * 60))
    }

    /// The presets library, in display order.
    public static var all: [TimerDefinition] {
        [
            pomodoro(), tabata(), emom(), hiit(),
            countdown("Tea", minutes: 3, symbol: "cup.and.saucer", colorHex: "#30A46C"),
            countdown("Soft egg", minutes: 6, symbol: "frying.pan", colorHex: "#F5B700"),
            countdown("Power nap", minutes: 20, symbol: "bed.double", colorHex: "#6E56CF"),
            countdown("Plank", minutes: 1, symbol: "figure.core.training", colorHex: "#0091FF"),
            TimerDefinition(name: "Stopwatch", colorHex: "#8D8D8D", symbol: "stopwatch", kind: .stopwatch, countIn: .off),
            TimerDefinition(name: "Wake up", colorHex: "#FFB224", symbol: "alarm", kind: .alarm(ClockTime(hour: 7, minute: 30))),
        ]
    }
}
