import SwiftData
import SwiftUI
import TimerKit

/// Sheet to create, rename, re-symbol, reorder and delete boards.
struct BoardsManagerView: View {
    @Environment(TimerService.self) private var service
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TimerBoard.sortIndex) private var boards: [TimerBoard]
    @State private var pendingDelete: TimerBoard?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(boards) { board in
                        BoardRow(board: board)
                            .deleteDisabled(boards.count <= 1)
                    }
                    .onMove { move(from: $0, to: $1) }
                    .onDelete { offsets in
                        pendingDelete = offsets.first.map { boards[$0] }
                    }
                } footer: {
                    Text("Deleting a board moves its timers to the first remaining board.")
                }
                Section {
                    Button {
                        addBoard()
                    } label: {
                        Label("New Board", systemImage: "plus.circle.fill")
                    }
                }
            }
            .navigationTitle("Boards")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        service.save()
                        dismiss()
                    }
                }
            }
            .confirmationDialog(
                Text("Delete “\(pendingDelete?.name ?? "")”?"),
                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                titleVisibility: .visible,
                presenting: pendingDelete
            ) { board in
                Button("Delete Board", role: .destructive) { delete(board) }
            } message: { board in
                Text("\(board.items.count) timers will move to another board.")
            }
        }
        .onDisappear { service.save() }
    }

    private func addBoard() {
        let next = (boards.map(\.sortIndex).max() ?? -1) + 1
        let board = TimerBoard(name: String(localized: "New Board"), symbol: "square.grid.2x2", sortIndex: next)
        service.context.insert(board)
        service.save()
    }

    private func move(from source: IndexSet, to destination: Int) {
        var ordered = boards
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, board) in ordered.enumerated() where board.sortIndex != index {
            board.sortIndex = index
        }
        service.save()
    }

    private func delete(_ board: TimerBoard) {
        guard let target = boards.first(where: { $0.id != board.id }) else { return }
        for item in board.items { item.board = target }
        service.context.delete(board)
        service.save()
        service.reloadWidgets()
        pendingDelete = nil
    }
}

private struct BoardRow: View {
    @Bindable var board: TimerBoard
    @State private var pickingSymbol = false

    var body: some View {
        HStack(spacing: 12) {
            Button {
                pickingSymbol = true
            } label: {
                Image(systemName: board.symbol)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tint)
                    .frame(width: 28)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Change symbol for \(board.name)"))
            .sheet(isPresented: $pickingSymbol) {
                NavigationStack {
                    SymbolPickerView(selection: $board.symbol, tint: .accentColor)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Cancel") { pickingSymbol = false }
                            }
                        }
                }
            }
            TextField("Board name", text: $board.name)
                .submitLabel(.done)
            Text("\(board.items.filter { !$0.isArchived }.count)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("\(board.items.filter { !$0.isArchived }.count) timers"))
        }
    }
}
