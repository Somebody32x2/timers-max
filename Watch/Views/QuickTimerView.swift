import SwiftUI
import TimerKit

/// A countdown set with the Digital Crown: fine steps for short times, coarse for long.
struct QuickTimerView: View {
    /// 5 s steps to 1 min, 30 s to 10 min, 1 min to 1 h, 5 min to 12 h.
    private static let lengths: [TimeInterval] =
        [
            stride(from: 5.0, through: 60, by: 5), stride(from: 90.0, through: 600, by: 30),
            stride(from: 660.0, through: 3600, by: 60), stride(from: 3900.0, through: 43_200, by: 300),
        ].flatMap { $0 }
    private static let shortcuts: [TimeInterval] = [60, 180, 300, 600]

    @Environment(WatchModel.self) private var model
    /// Crown position: an index into `lengths`, so every detent is one step.
    @State private var position = Double(QuickTimerView.lengths.firstIndex(of: 300) ?? 0)

    private var seconds: TimeInterval {
        Self.lengths[min(Self.lengths.count - 1, max(0, Int(position.rounded())))]
    }

    var body: some View {
        VStack(spacing: 6) {
            digits
            HStack(spacing: 4) {
                ForEach(Self.shortcuts, id: \.self) { shortcut in
                    Button {
                        position = Double(Self.lengths.firstIndex(of: shortcut) ?? 0)
                    } label: {
                        Text(verbatim: WatchStyle.buttonTime(shortcut))
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .background(seconds == shortcut ? AnyShapeStyle(Color.orange.opacity(0.4)) : AnyShapeStyle(.quaternary),
                                        in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: TimeFormat.spoken(shortcut)))
                    .accessibilityAddTraits(seconds == shortcut ? .isSelected : [])
                }
            }
            Button {
                model.startQuick(seconds: seconds)
            } label: {
                Text("Start")
                    .font(.title3.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .handGestureShortcut(.primaryAction)
            .accessibilityIdentifier("watch.quick.start")
        }
        .tint(.orange)
        .focusable()
        .digitalCrownRotation($position, from: 0, through: Double(Self.lengths.count - 1), by: 1,
                              sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
        .navigationTitle("Quick Timer")
    }

    private var digits: some View {
        GeometryReader { proxy in
            Text(verbatim: TimeFormat.clock(seconds))
                .timerDigits(model.service.settings.timerFontStyle,
                             size: min(proxy.size.height * 0.85, proxy.size.width * 0.34))
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Length"))
        .accessibilityValue(Text(verbatim: TimeFormat.spoken(seconds)))
        .accessibilityAdjustableAction { direction in
            let step: Double = direction == .increment ? 1 : -1
            position = min(Double(Self.lengths.count - 1), max(0, position.rounded() + step))
        }
    }
}
