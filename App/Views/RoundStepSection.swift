import SwiftUI
import TimerKit

/// "+5s each round" control for one segment.
struct RoundStepSection: View {
    @Binding var step: TimeInterval?

    var body: some View {
        Section {
            Stepper(value: seconds, in: -300...300, step: 5) {
                LabeledContent("Change Each Round", value: step.map(Self.signed) ?? String(localized: "None"))
            }
        } footer: {
            Text("Applies on each repeat of the enclosing block, or each program round outside a block. A shortened segment keeps at least one second.")
        }
    }

    private var seconds: Binding<Int> {
        Binding(
            get: { Int(step ?? 0) },
            set: { step = $0 == 0 ? nil : TimeInterval($0) }
        )
    }

    nonisolated static func signed(_ step: TimeInterval) -> String {
        step < 0 ? QuickAdd.minusLabel(-step) : QuickAdd.label(step)
    }

    nonisolated static func shortLabel(_ step: TimeInterval) -> String {
        String(localized: "\(signed(step)) per round")
    }
}
