#if DEBUG
import SwiftUI
import WidgetKit

/// Every complication family for every sample, at its size on a 45/46 mm watch, for
/// screenshots. Opened with the launch argument `-complicationGallery`.
struct ComplicationGallery: View {
    var body: some View {
        TabView {
            ForEach(WatchTimersSource.samples, id: \.title) { sample in
                page(sample.title, sample.entry)
            }
        }
        .tabViewStyle(.verticalPage)
    }

    private func page(_ title: String, _ entry: WatchTimersEntry) -> some View {
        VStack(spacing: 6) {
            Text(verbatim: title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("watch.gallery.\(title)")
            HStack(alignment: .top, spacing: 16) {
                circle(.accessoryCircular, entry)
                VStack(spacing: 2) {
                    circle(.accessoryCorner, entry)
                    ComplicationCornerLabel(timer: entry.next, reference: entry.date)
                        .font(.caption2)
                        .lineLimit(1)
                        .multilineTextAlignment(.center)
                        .frame(width: 60)
                }
            }
            ComplicationView(family: .accessoryInline, entry: entry)
                .font(.footnote)
                .lineLimit(1)
                .frame(width: 170, height: 20)
            ComplicationView(family: .accessoryRectangular, entry: entry)
                .frame(width: 170, height: 70)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func circle(_ family: WidgetFamily, _ entry: WatchTimersEntry) -> some View {
        ComplicationView(family: family, entry: entry)
            .frame(width: 50, height: 50)
            .background(.quaternary, in: Circle())
    }
}
#endif
