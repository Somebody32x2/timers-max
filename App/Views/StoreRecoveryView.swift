import SwiftUI

/// Shown instead of the app when the timer store can't be opened. Nothing is deleted.
struct StoreRecoveryView: View {
    let error: any Error
    @State private var confirming = false
    @State private var message: String?

    var body: some View {
        ContentUnavailableView {
            Label("Your timers can't be opened", systemImage: "externaldrive.badge.exclamationmark")
        } description: {
            Text(message ?? String(localized: "Free some storage or update the app, then close and reopen it. Your data is still on this device."))
            Text(verbatim: error.localizedDescription).font(.footnote)
        } actions: {
            ShareLink("Save a Copy of the Data", items: files)
            Button("Start Empty", role: .destructive) { confirming = true }
        }
        .confirmationDialog("Start with no timers?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Set Old Data Aside", role: .destructive) {
                do {
                    try TimersSchema.setStoreAside()
                    message = String(localized: "Done. Close and reopen the app.")
                } catch {
                    message = error.localizedDescription
                }
            }
        }
    }

    private var files: [URL] {
        ["", "-wal"].map { URL(filePath: TimersSchema.storeURL.path(percentEncoded: false) + $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    }
}
