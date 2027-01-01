import SwiftUI
import TimerKit

/// Total-time preview of the program being edited.
struct ProgramPreviewSection: View {
    let program: Program

    var body: some View {
        let summary = ProgramSummary(program)
        Section("Preview") {
            LabeledContent("Total Time", value: TimeFormat.short(summary.total))
            LabeledContent("Work", value: TimeFormat.short(summary.work))
            LabeledContent("Rest", value: TimeFormat.short(summary.rest))
            LabeledContent("Steps", value: "\(summary.steps)")
        }
    }
}
