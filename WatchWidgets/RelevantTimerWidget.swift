import AppIntents
import RelevanceKit
import SwiftUI
import WidgetKit

/// Which run a suggested widget shows. Filled in by `RelevantTimerProvider`, never by the user.
struct RelevantTimerIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Timer"
    static let isDiscoverable = false

    @Parameter(title: "Timer")
    var timerID: String?

    init() {}

    init(timerID: UUID) {
        self.timerID = timerID.uuidString
    }
}

struct RelevantTimerEntry: RelevanceEntry {
    let content: WatchTimersEntry
}

struct RelevantTimerProvider: RelevanceEntriesProvider {
    func relevance() async -> WidgetRelevance<RelevantTimerIntent> {
        let runs = await WatchTimersSource.load().relevantRuns(now: .now)
        return WidgetRelevance(runs.map { run in
            WidgetRelevanceAttribute(configuration: RelevantTimerIntent(timerID: run.timerID),
                                     context: .date(interval: run.interval, kind: .default))
        })
    }

    func entry(configuration: RelevantTimerIntent, context: Context) async throws -> RelevantTimerEntry {
        if let timerID = configuration.timerID.flatMap(UUID.init(uuidString:)) {
            return RelevantTimerEntry(content: await WatchTimersSource.load().relevantEntry(timerID: timerID, now: .now))
        }
        // The widget gallery asks without a run.
        if context.isPreview { return RelevantTimerEntry(content: await WatchTimersSource.sample) }
        return placeholder(context: context)
    }

    func placeholder(context: Context) -> RelevantTimerEntry {
        RelevantTimerEntry(content: WatchTimersEntry(date: .now, timers: []))
    }
}

/// Puts each of the watch's running timers into the Smart Stack around its finish. It stands
/// in for the timeline widget there, so the stack never shows the same run twice.
struct RelevantTimerWidget: Widget {
    static let kind = "RelevantTimerWidget"

    var body: some WidgetConfiguration {
        RelevanceConfiguration(kind: Self.kind, provider: RelevantTimerProvider()) { entry in
            ComplicationView(family: .accessoryRectangular, entry: entry.content)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Timers")
        .description("Your next timer to finish, from the watch and the iPhone.")
        .associatedKind(WatchTimersWidget.kind)
    }
}
