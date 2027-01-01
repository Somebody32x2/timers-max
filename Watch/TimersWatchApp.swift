import SwiftUI
import TimerKit

@main
struct TimersWatchApp: App {
    /// nil when the store could not be opened.
    private let model: WatchModel?

    init() {
        // Before anything else: an intent may have launched the app.
        WatchStartHook.start = { try await WatchServices.start($0) }
        WatchShortcuts.updateAppShortcutParameters()
        let service = TimerService.shared
        guard service.storeError == nil else {
            model = nil
            return
        }
        // Before the notifications are planned: they must be planned for this zone's times.
        service.followTimeZoneChange()
        model = WatchServices.install(on: service)
        service.refresh()
        service.reloadWidgets()
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-complicationGallery") {
                ComplicationGallery()
            } else {
                content
            }
            #else
            content
            #endif
        }
        .backgroundTask(.appRefresh(WatchAlerts.refreshIdentifier)) {
            await WatchServices.backgroundRefresh()
        }
        .backgroundTask(.watchConnectivity) {
            await WatchServices.receiveDeliveries()
        }
    }

    @ViewBuilder private var content: some View {
        if let model {
            WatchRootView(model: model)
        } else {
            Text("Timers couldn't be opened. Restart your Apple Watch.")
                .multilineTextAlignment(.center)
        }
    }
}

private struct WatchRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    let model: WatchModel

    var body: some View {
        RunListView()
            .environment(model)
            // Restarted on every change of the runs; nil while not active.
            .task(id: scenePhase == .active ? model.runs : nil) { await refreshLoop() }
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active {
                    WatchServices.appBecameActive()
                } else {
                    WatchServices.appResignedActive()
                }
            }
            .onOpenURL { url in
                // From complications and the Smart Stack: timers://timer/<uuid>,
                // timers://library when nothing runs, and timers://preset/<name> to start one.
                guard url.scheme == "timers" else { return }
                if url.host() == "library" {
                    model.path = [.library]
                } else if url.host() == "timer", let id = UUID(uuidString: url.lastPathComponent) {
                    model.open(timerID: id)
                } else if url.host() == "preset",
                          let preset = WatchPresetEntity.named(url.lastPathComponent)?.definition {
                    Task { _ = try? await WatchServices.start(.preset(preset)) }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
                model.service.followTimeZoneChange()
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)) { _ in
                model.service.handleClockChange()
            }
    }

    /// Advances the runs when the next alert is due. Views draw time themselves,
    /// so there is nothing to poll for in between.
    private func refreshLoop() async {
        guard scenePhase == .active else { return }
        while !Task.isCancelled {
            model.service.refresh()
            let now = Date.now
            // A hair late, so the alert has been crossed on waking.
            let wait = model.nextAlertDate(after: now).map { $0.timeIntervalSince(now) + 0.02 } ?? 30
            try? await Task.sleep(for: .seconds(min(30, max(0.05, wait))))
        }
    }
}
