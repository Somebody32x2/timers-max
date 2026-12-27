import SwiftUI
import TimerKit

/// Shown over every tab while timers ring in the app: what is up, with Stop,
/// add time and Snooze.
struct RingingBanner: View {
    private let center = RingCenter.shared

    var body: some View {
        if !center.ringing.isEmpty {
            // Scrolls only when many ring at once.
            ViewThatFits(in: .vertical) {
                cards
                ScrollView { cards }
            }
        }
    }

    private var cards: some View {
        VStack(spacing: 8) {
            ForEach(center.ringing) { RingingCard(ring: $0) }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .frame(maxWidth: 560)
    }
}

private struct RingingCard: View {
    let ring: RingCenter.Ringing

    var body: some View {
        let service = TimerService.shared
        VStack(spacing: 12) {
            Button {
                service.openTimerID = ring.id
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: ring.symbol)
                        .font(.title2)
                        .foregroundStyle(Color(hex: ring.colorHex))
                    VStack(alignment: .leading) {
                        Text(ring.name)
                            .font(.headline)
                            .lineLimit(1)
                        status
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if let item = service.item(id: ring.id) {
                buttons(for: item, service: service)
            }
        }
        .padding()
        .background(.regularMaterial, in: .rect(cornerRadius: 24))
        .overlay {
            RoundedRectangle(cornerRadius: 24).strokeBorder(Color(hex: ring.colorHex), lineWidth: 2)
        }
    }

    private var status: Text {
        ring.isOvertime
            ? Text("\(Text("Overtime")) \(Text(ring.startedAt, style: .timer))")
            : Text("Time's up")
    }

    private func buttons(for item: TimerItem, service: TimerService) -> some View {
        let amount = service.quickAddAmounts(for: item).first ?? 60
        return HStack(spacing: 8) {
            Button {
                service.stop(item)
                silence()
            } label: {
                label(Text("Stop"))
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .accessibilityIdentifier(AccessibilityID.ringStop)

            Button {
                service.addTime(item, seconds: amount)
                silence()
            } label: {
                label(Text(verbatim: QuickAdd.label(amount)))
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier(AccessibilityID.ringAdd)

            Button {
                // An overtime timer keeps counting: snoozing only silences it.
                if !ring.isOvertime { service.addTime(item, seconds: service.snoozeAmount(for: item)) }
                silence()
            } label: {
                label(Text("Snooze"))
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier(AccessibilityID.ringSnooze)
        }
        .controlSize(.large)
    }

    private func label(_ text: Text) -> some View {
        text
            .font(.headline)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 32)
    }

    /// A finished run is not changed by `stop`, so the ring is ended here too.
    private func silence() {
        RingCenter.shared.stop(timerID: ring.id)
    }
}
