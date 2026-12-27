import SwiftUI

/// The screens that lead to each other in a circle: a run, its timer's statistics, the laps of all its runs.
/// Links between them carry these values. With the destination view inside the link, going round the circle
/// (statistics > laps > run) made SwiftUI rebuild the screens without end and froze the app.
enum HistoryRoute: Hashable {
    case run(UUID)
    case statistics(timerID: UUID)
    case laps(timerID: UUID)
}

extension View {
    /// Goes on the first screen of every navigation stack in which such a link can appear.
    func historyDestinations() -> some View {
        navigationDestination(for: HistoryRoute.self) { route in
            switch route {
            case .run(let id): RunDetailView(runID: id)
            case .statistics(let timerID): TimerStatsView(timerID: timerID)
            case .laps(let timerID): LapHistoryView(timerID: timerID)
            }
        }
    }
}
