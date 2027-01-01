import SwiftUI

/// Header above a board: act on all its timers together.
struct GroupControls: View {
    let items: [TimerItem]

    @Environment(TimerService.self) private var service

    var body: some View {
        HStack(spacing: 16) {
            button("Start All", "play.fill", .start)
            button("Finish Together", "flag.checkered", .finishTogether)
            button("Pause All", "pause.fill", .pause)
            button("Resume All", "playpause.fill", .resume)
            button("Add 1 Minute to All", "goforward.60", .addMinute)
            button("Reset All", "arrow.counterclockwise", .reset)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.bordered)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func button(_ title: LocalizedStringKey, _ symbol: String, _ action: GroupAction) -> some View {
        Button(title, systemImage: symbol) { service.perform(action, on: items) }
    }
}
