import SwiftUI

extension View {
    /// Closes this sheet when a notification, widget or Live Activity opens a timer, which would stay
    /// hidden behind it. While `holdingEdits`, the timer waits until the sheet is closed instead.
    func closesForOpenedTimer(holdingEdits: Bool = false) -> some View {
        modifier(ClosesForOpenedTimer(holdingEdits: holdingEdits))
    }
}

private struct ClosesForOpenedTimer: ViewModifier {
    let holdingEdits: Bool

    @Environment(TimerService.self) private var service
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .onChange(of: service.openedTimers) { dismiss() }
            .onChange(of: holdingEdits) { _, holds in service.sheetHoldsEdits = holds }
            .onDisappear { if holdingEdits { service.sheetHoldsEdits = false } }
    }
}
