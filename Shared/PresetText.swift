import Foundation
import TimerKit

/// The built-in presets and program templates in the user's language.
///
/// `TimerKit` keeps canonical English names, which also identify presets in App Intents
/// and widgets. The app shows these localized forms and stores them when a preset becomes
/// one of the user's timers, so saved timers keep the language they were made in.
enum PresetText {
    /// The localized form of a canonical preset, segment or block name; any other name unchanged.
    static func localizedName(_ name: String) -> String {
        switch name {
        // Presets and templates
        case "Pomodoro": String(localized: "Pomodoro")
        case "Tabata": String(localized: "Tabata")
        case "EMOM": String(localized: "EMOM")
        case "HIIT": String(localized: "HIIT")
        case "Tea": String(localized: "Tea")
        case "Soft egg": String(localized: "Soft egg")
        case "Power nap": String(localized: "Power nap")
        case "Plank": String(localized: "Plank")
        case "Stopwatch": String(localized: "Stopwatch")
        case "Wake up": String(localized: "Wake up")
        case "Ladder": String(localized: "Ladder")
        // Segments (named, and the role defaults)
        case "Focus": String(localized: "Focus")
        case "Short break": String(localized: "Short break")
        case "Long break": String(localized: "Long break")
        case "Minute": String(localized: "Minute")
        case "Warm-up": String(localized: "Warm-up")
        case "Set break": String(localized: "Set break")
        case "Prepare": String(localized: "Prepare")
        case "Work": String(localized: "Work")
        case "Rest": String(localized: "Rest")
        case "Cool-down": String(localized: "Cool-down")
        case "Segment": String(localized: "Segment")
        // Blocks ("Sets" is also a template name)
        case "Pomodoros": String(localized: "Pomodoros")
        case "Rounds": String(localized: "Rounds")
        case "Minutes": String(localized: "Minutes")
        case "Sets": String(localized: "Sets")
        case "Intervals": String(localized: "Intervals")
        case "Block": String(localized: "Block")
        default: name
        }
    }

    /// The localized form of a built-in preset's notes; any other text unchanged.
    static func localizedNotes(_ notes: String) -> String {
        switch notes {
        case "4 × 25 min focus with short breaks, then a long break.":
            String(localized: "4 × 25 min focus with short breaks, then a long break.")
        case "8 rounds of 20 s work / 10 s rest.":
            String(localized: "8 rounds of 20 s work / 10 s rest.")
        case "Every minute on the minute.":
            String(localized: "Every minute on the minute.")
        case "Warm-up, 2 sets of 4 × 40/20, cool-down.":
            String(localized: "Warm-up, 2 sets of 4 × 40/20, cool-down.")
        default: notes
        }
    }

    /// A library definition with its name, notes, segment and block names localized.
    static func localized(_ preset: TimerDefinition) -> TimerDefinition {
        var copy = preset
        copy.name = localizedName(preset.name)
        copy.notes = localizedNotes(preset.notes)
        if case .program(var program) = preset.kind {
            program.nodes = program.nodes.map(localizedNode)
            program.warmUp = program.warmUp.map(localizedSegment)
            program.coolDown = program.coolDown.map(localizedSegment)
            copy.kind = .program(program)
        }
        return copy
    }

    /// A new segment named after its role in the user's language.
    static func segment(_ role: SegmentRole, duration: TimeInterval) -> Segment {
        Segment(name: localizedName(role.defaultName), role: role, duration: duration)
    }

    private static func localizedNode(_ node: ProgramNode) -> ProgramNode {
        switch node {
        case .segment(let segment):
            return .segment(localizedSegment(segment))
        case .block(var block):
            block.name = localizedName(block.name)
            block.children = block.children.map(localizedNode)
            return .block(block)
        }
    }

    private static func localizedSegment(_ segment: Segment) -> Segment {
        var copy = segment
        copy.name = localizedName(segment.name)
        return copy
    }
}
