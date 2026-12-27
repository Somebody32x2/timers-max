import SwiftData
import SwiftUI
import TimerKit
import UIKit

/// Root navigation: Timers, Presets, History and Settings tabs (sidebar on iPad).
/// Owns the app's single refresh loop.
struct RootView: View {
    enum Destination: Hashable { case timers, presets, history, settings }

    @Environment(TimerService.self) private var service
    @Query private var items: [TimerItem]
    @State private var selection: Destination = .timers

    /// Changes whenever a timer starts or ends, restarting the refresh loop at once.
    private var activeIDs: [UUID] { items.filter(\.isActive).map(\.id) }

    var body: some View {
        TabView(selection: $selection) {
            Tab("Timers", systemImage: "timer", value: Destination.timers) {
                BoardView { selection = .presets }
            }
            .accessibilityIdentifier(AccessibilityID.tabTimers)

            Tab("Presets", systemImage: "square.stack", value: Destination.presets) {
                PresetsLibraryView()
            }
            .accessibilityIdentifier(AccessibilityID.tabPresets)

            Tab("History", systemImage: "clock.arrow.circlepath", value: Destination.history) {
                HistoryView()
            }
            .accessibilityIdentifier(AccessibilityID.tabHistory)

            Tab("Settings", systemImage: "gearshape", value: Destination.settings) {
                SettingsView()
            }
            .accessibilityIdentifier(AccessibilityID.tabSettings)
        }
        .tabViewStyle(.sidebarAdaptable)
        .task(id: activeIDs) { await refreshLoop() }
        // The ringing banner opens a timer from any tab.
        .onChange(of: service.openTimerID) { _, id in
            if id != nil { selection = .timers }
        }
        .onOpenURL { url in
            // timers://timer/<uuid> from widgets and Live Activities (notification taps set
            // `openTimerID` directly, see `NotificationDelegate`).
            guard url.scheme == "timers", url.host() == "timer",
                  let id = UUID(uuidString: url.lastPathComponent) else { return }
            selection = .timers
            service.openTimerID = id
        }
    }

    /// Advances every run (log back-fill, finishing, side-effect ticks) 4× per second
    /// while any timer is active, once per second otherwise. Display never depends
    /// on this loop: views evaluate runs at their `TimelineView` dates.
    private func refreshLoop() async {
        while !Task.isCancelled {
            let active = !service.activeItems().isEmpty
            service.refresh()
            UIApplication.shared.isIdleTimerDisabled = service.settings.keepScreenOn && active
            try? await Task.sleep(for: active ? .milliseconds(250) : .seconds(1))
        }
    }
}
