import SwiftData
import SwiftUI
import TimerKit

/// Sheet listing archived timers, with Unarchive and Delete.
struct ArchivedTimersView: View {
    @Environment(TimerService.self) private var service
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<TimerItem> { $0.isArchived == true }, sort: \TimerItem.name)
    private var items: [TimerItem]
    @State private var pendingDelete: TimerItem?

    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty {
                    ContentUnavailableView(
                        "No Archived Timers",
                        systemImage: "archivebox",
                        description: Text("Archived timers are hidden from the board but keep their history.")
                    )
                } else {
                    List(items) { item in
                        row(item)
                            .swipeActions(edge: .leading) {
                                Button("Unarchive", systemImage: "tray.and.arrow.up") { service.setArchived(item, false) }
                                    .tint(.green)
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Delete", systemImage: "trash") { pendingDelete = item }
                                    .tint(.red)
                            }
                    }
                }
            }
            .navigationTitle("Archived")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog(
                Text("Delete “\(pendingDelete?.name ?? "")”?"),
                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                titleVisibility: .visible,
                presenting: pendingDelete
            ) { item in
                Button("Delete Timer", role: .destructive) {
                    service.delete(item)
                    pendingDelete = nil
                }
            }
        }
    }

    private func row(_ item: TimerItem) -> some View {
        let definition = item.definition
        return HStack(spacing: 12) {
            Image(systemName: definition.symbol)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color(hex: definition.colorHex))
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(definition.name)
                Text(TimerFace.summary(of: definition))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Button("Unarchive", systemImage: "tray.and.arrow.up") { service.setArchived(item, false) }
                Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = item }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
            }
            .accessibilityLabel(Text("Actions for \(definition.name)"))
        }
    }
}
