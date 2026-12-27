import SwiftUI
import TimerKit

/// Root screen: what is running, the two quickest starts, then the iPhone's timers.
struct RunListView: View {
    /// Library timers listed here before the full Library.
    private static let shownTimers = 3

    @Environment(WatchModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            List {
                if model.alertsDenied { alertsNotice }
                ForEach(model.runs) { run in
                    NavigationLink(value: WatchRoute.run(run.id)) {
                        WatchRunRow(run: run, font: model.service.settings.timerFontStyle)
                    }
                    .accessibilityIdentifier("watch.run.\(run.run.definition.name)")
                }
                Button {
                    model.startStopwatch()
                } label: {
                    startLabel("Stopwatch", symbol: "stopwatch")
                }
                .accessibilityIdentifier("watch.start.stopwatch")
                NavigationLink(value: WatchRoute.quickTimer) {
                    startLabel("Quick Timer", symbol: "timer")
                }
                .accessibilityIdentifier("watch.start.quick")
                Section {
                    ForEach(idleTimers) { item in
                        WatchTimerRow(definition: item.definition, live: nil,
                                      isPending: model.link?.pending.contains(item.id) ?? false) {
                            model.start(item)
                        }
                        .accessibilityIdentifier("watch.timer.\(item.name)")
                    }
                    NavigationLink(value: WatchRoute.library) {
                        Label("Library", systemImage: "square.grid.2x2")
                    }
                    .accessibilityIdentifier("watch.library")
                }
            }
            .navigationTitle("Timers")
            .navigationDestination(for: WatchRoute.self) { route in
                switch route {
                case .run(let id): RunDestination(id: id)
                case .library: LibraryView()
                case .quickTimer: QuickTimerView()
                }
            }
        }
        .alert("iPhone not reachable", isPresented: needsPhone) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Bring your iPhone nearby and try again.")
        }
        .alert("Notifications are off", isPresented: takeoverBlocked) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Allow notifications for Timers Max in your watch’s Settings, then try again. The timer keeps alerting on your iPhone.")
        }
    }

    /// The first library timers that are not already listed as running.
    private var idleTimers: [TimerItem] {
        let running = Set(model.runs.map(\.timerID))
        return Array(model.libraryTimers.lazy.filter { !running.contains($0.id) }.prefix(Self.shownTimers))
    }

    private var needsPhone: Binding<Bool> {
        Binding(get: { model.needsPhone }, set: { if !$0 { model.link?.clearFailure() } })
    }

    private var takeoverBlocked: Binding<Bool> {
        Binding(get: { model.takeoverBlocked }, set: { if !$0 { model.clearTakeoverBlocked() } })
    }

    private var alertsNotice: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text("Notifications are off")
                    .font(.headline)
                Text("Timers can't alert you. Allow notifications in Settings.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "bell.slash")
                .foregroundStyle(.orange)
        }
        .accessibilityElement(children: .combine)
    }

    private func startLabel(_ title: LocalizedStringKey, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.title3.weight(.semibold))
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
    }
}

/// The screen of one run, looked up live; leaves once the run is gone.
private struct RunDestination: View {
    let id: UUID

    @Environment(WatchModel.self) private var model

    var body: some View {
        if let run = model.run(id: id) {
            if run.run.timeline.isStopwatch {
                StopwatchView(run: run)
            } else {
                RunView(run: run)
            }
        } else {
            Color.clear
                .onAppear { model.path.removeAll { $0 == .run(id) } }
        }
    }
}
