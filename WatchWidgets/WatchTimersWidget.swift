import SwiftUI
import WidgetKit

struct WatchTimersProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchTimersEntry {
        WatchTimersEntry(date: .now, timers: [])
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (WatchTimersEntry) -> Void) {
        let isPreview = context.isPreview
        Task { @MainActor in
            if isPreview {
                completion(WatchTimersSource.sample)
            } else {
                let now = Date.now
                completion(WatchTimersEntry(date: now, timers: WatchTimersSource.load().timers(at: now)))
            }
        }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (WidgetKit.Timeline<WatchTimersEntry>) -> Void) {
        Task { @MainActor in
            completion(WatchTimersSource.load().timeline(now: .now))
        }
    }
}

/// The next timer to finish, on either device, on the watch face and in the Smart Stack.
struct WatchTimersWidget: Widget {
    static let kind = "WatchTimersWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: WatchTimersProvider()) { entry in
            WatchTimersWidgetView(entry: entry)
        }
        .configurationDisplayName("Timers")
        .description("Your next timer to finish, from the watch and the iPhone.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryInline, .accessoryRectangular])
    }
}

private struct WatchTimersWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchTimersEntry

    var body: some View {
        ComplicationView(family: family, entry: entry)
            .containerBackground(for: .widget) { Color.clear }
    }
}
