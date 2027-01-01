import SwiftData
import SwiftUI
import TimerKit

/// What the timer editor sheet edits.
enum EditorTarget: Identifiable {
    case new(TimerBoard?)
    case edit(TimerItem)

    var id: String {
        switch self {
        case .new: "new"
        case .edit(let item): item.id.uuidString
        }
    }
}

/// The Timers tab: the board of timers as a grid or list, filtered by board and search.
struct BoardView: View {
    var onBrowsePresets: () -> Void

    @Environment(TimerService.self) private var service
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Query(BoardView.itemsDescriptor) private var items: [TimerItem]

    private static var itemsDescriptor: FetchDescriptor<TimerItem> {
        let notArchived = #Predicate<TimerItem> { item in !item.isArchived }
        let order: [SortDescriptor<TimerItem>] = [SortDescriptor(\.sortIndex), SortDescriptor(\.createdAt)]
        return FetchDescriptor(predicate: notArchived, sortBy: order)
    }
    @Query(sort: \TimerBoard.sortIndex) private var boards: [TimerBoard]

    @State private var selectedBoardID: UUID?
    @State private var searchText = ""
    @State private var path = NavigationPath()
    @State private var sheetItem: TimerItem?
    @State private var editorTarget: EditorTarget?
    @State private var pendingDelete: TimerItem?
    @State private var pendingEnd: RunEndingAction?
    @State private var showingBoards = false
    @State private var showingArchived = false
    @State private var showingTextTimer = false
    @ScaledMetric(relativeTo: .body) private var tileMinWidth: CGFloat = 160

    private var currentBoard: TimerBoard? {
        guard let selectedBoardID else { return nil }
        return boards.first { $0.id == selectedBoardID }
    }

    private var visibleItems: [TimerItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let boardID = currentBoard?.id
        return items.filter { item in
            if let boardID, item.board?.id != boardID { return false }
            guard !query.isEmpty else { return true }
            return item.name.localizedStandardContains(query)
                || item.definition.notes.localizedStandardContains(query)
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            navigationContent
        }
        .onChange(of: service.openTimerID, initial: true) { openRequestedTimer() }
        .onChange(of: service.sheetHoldsEdits) { openRequestedTimer() }
    }

    /// Shows the timer a notification, widget or Live Activity asked for; the board if it was deleted.
    private func openRequestedTimer() {
        guard let id = service.openTimerID, !service.sheetHoldsEdits else { return }
        service.openTimerID = nil
        service.openedTimers += 1
        pendingDelete = nil
        pendingEnd = nil
        path = NavigationPath()
        sheetItem = nil
        if let item = service.item(id: id) { open(item) }
    }

    private var navigationContent: some View {
        Group {
            content
                .safeAreaInset(edge: .top, spacing: 0) {
                    if let currentBoard, items.contains(where: { $0.board?.id == currentBoard.id }) {
                        GroupControls(items: items.filter { $0.board?.id == currentBoard.id })
                    }
                }
                .navigationTitle(currentBoard?.name ?? String(localized: "Timers"))
                .searchable(text: $searchText, prompt: Text("Search timers"))
                .toolbar { toolbar }
                .historyDestinations()
                .navigationDestination(for: UUID.self) { id in
                    if let item = service.item(id: id) {
                        TimerDetailView(item: item)
                    } else {
                        ContentUnavailableView("Timer Not Found", systemImage: "timer")
                    }
                }
        }
        .sheet(item: $editorTarget) { target in
            switch target {
            case .new(let board): TimerEditorView(item: nil, board: board)
            case .edit(let item): TimerEditorView(item: item)
            }
        }
        .sheet(item: $sheetItem) { item in
            NavigationStack {
                TimerDetailView(item: item)
                    .historyDestinations()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { sheetItem = nil }
                        }
                    }
            }
        }
        .sheet(isPresented: $showingTextTimer) { TextTimerView(board: currentBoard) }
        .sheet(isPresented: $showingBoards) { BoardsManagerView().closesForOpenedTimer() }
        .sheet(isPresented: $showingArchived) { ArchivedTimersView().closesForOpenedTimer() }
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
        } message: { _ in
            Text("Its history stays available.")
        }
        .confirmationDialog(
            pendingEnd?.title ?? Text(verbatim: ""),
            isPresented: Binding(get: { pendingEnd != nil }, set: { if !$0 { pendingEnd = nil } }),
            titleVisibility: .visible,
            presenting: pendingEnd
        ) { action in
            Button(action.confirmLabel, role: .destructive) {
                action.perform(with: service)
                pendingEnd = nil
            }
        } message: { action in
            action.message
        }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if items.isEmpty {
            ContentUnavailableView {
                Label("No Timers Yet", systemImage: "timer")
            } description: {
                Text("Create your own timer or start from a ready-made preset.")
            } actions: {
                Button("New Timer") { editorTarget = .new(currentBoard) }
                    .buttonStyle(.borderedProminent)
                Button("Browse Presets", action: onBrowsePresets)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                WatchRunsSection(style: .tile, columns: gridColumns, isShown: isUnfiltered)
            }
        } else if visibleItems.isEmpty {
            if searchText.isEmpty {
                ContentUnavailableView {
                    Label("This Board Is Empty", systemImage: "square.grid.2x2")
                } description: {
                    Text("Add a timer or move one here from another board.")
                } actions: {
                    Button("New Timer") { editorTarget = .new(currentBoard) }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                ContentUnavailableView.search(text: searchText)
            }
        } else if service.settings.boardLayout == .list {
            list
        } else {
            grid
        }
    }

    private var gridColumns: [GridItem] {
        let minWidth = min(tileMinWidth * (sizeClass == .regular ? 1.4 : 1), 320)
        return [GridItem(.adaptive(minimum: minWidth), spacing: 12)]
    }

    /// No board selected and no search: the only view that also lists the watch's runs.
    private var isUnfiltered: Bool {
        currentBoard == nil && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var grid: some View {
        ScrollView {
            WatchRunsSection(style: .tile, columns: gridColumns, isShown: isUnfiltered)
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(visibleItems) { item in
                    TimerCardView(item: item, style: .tile, onOpen: { open(item) }, onEnd: { end(item, $0) })
                        .contextMenu { menu(for: item) }
                        .draggable(item.id.uuidString)
                        .dropDestination(for: String.self) { ids, _ in
                            drop(ids, onto: item)
                        }
                }
            }
            .padding()
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var list: some View {
        List {
            WatchRunsSection(style: .row, isShown: isUnfiltered)
            ForEach(visibleItems) { item in
                TimerCardView(item: item, style: .row, onOpen: { open(item) }, onEnd: { end(item, $0) })
                    .contextMenu { menu(for: item) }
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        leadingSwipe(for: item)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash") { pendingDelete = item }
                            .tint(.red)
                        Button("Archive", systemImage: "archivebox") { end(item, .archive) }
                            .tint(.indigo)
                        Button("Edit", systemImage: "pencil") { editorTarget = .edit(item) }
                            .tint(.gray)
                    }
            }
            .onMove { source, destination in
                var reordered = visibleItems
                reordered.move(fromOffsets: source, toOffset: destination)
                applyOrder(reordered)
            }
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder private func leadingSwipe(for item: TimerItem) -> some View {
        if let run = item.run, !run.isEnded {
            if run.isPaused {
                Button("Resume", systemImage: "play.fill") { service.resume(item) }
                    .tint(.green)
            } else if run.canPause {
                Button("Pause", systemImage: "pause.fill") { service.pause(item) }
                    .tint(.orange)
            } else {
                Button("Stop", systemImage: "stop.fill") { end(item, .stop) }
                    .tint(.red)
            }
        } else {
            Button("Start", systemImage: "play.fill") { service.start(item) }
                .tint(.green)
            if item.run != nil {
                Button("Reset", systemImage: "arrow.counterclockwise") { end(item, .reset) }
                    .tint(.gray)
            }
        }
    }

    private func menu(for item: TimerItem) -> some View {
        TimerMenuItems(item: item, boards: boards, onEdit: { editorTarget = .edit(item) },
                       onDelete: { pendingDelete = item }, onEnd: { end(item, $0) })
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Picker(selection: $selectedBoardID) {
                    Label("All Timers", systemImage: "square.grid.2x2").tag(UUID?.none)
                    ForEach(boards) { board in
                        Label(board.name, systemImage: board.symbol).tag(Optional(board.id))
                    }
                } label: {
                    Text("Board")
                }
                Divider()
                Button("Manage Boards…", systemImage: "folder.badge.gearshape") { showingBoards = true }
                Button("Archived Timers…", systemImage: "archivebox") { showingArchived = true }
            } label: {
                Label("Boards", systemImage: currentBoard?.symbol ?? "square.grid.2x2")
            }
            .accessibilityIdentifier(AccessibilityID.boardPicker)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if service.settings.boardLayout == .list, !visibleItems.isEmpty {
                EditButton()
            }
            Button {
                service.settings.boardLayout = service.settings.boardLayout == .grid ? .list : .grid
            } label: {
                if service.settings.boardLayout == .grid {
                    Label("Show as List", systemImage: "list.bullet")
                } else {
                    Label("Show as Grid", systemImage: "square.grid.2x2")
                }
            }
            .accessibilityIdentifier(AccessibilityID.layoutToggle)
            Button("Type a Timer", systemImage: "keyboard") { showingTextTimer = true }
                .accessibilityIdentifier(AccessibilityID.textTimerButton)
            Button {
                editorTarget = .new(currentBoard)
            } label: {
                Label("New Timer", systemImage: "plus")
            }
            .accessibilityIdentifier(AccessibilityID.addTimerButton)
        }
    }

    // MARK: Actions

    private func open(_ item: TimerItem) {
        if sizeClass == .regular {
            sheetItem = item
        } else {
            path.append(item.id)
        }
    }

    private func end(_ item: TimerItem, _ kind: RunEndingAction.Kind) {
        let action = RunEndingAction(kind: kind, item: item)
        if action.needsConfirmation {
            pendingEnd = action
        } else {
            action.perform(with: service)
        }
    }

    /// Moves the dragged timer to the drop target's position.
    private func drop(_ ids: [String], onto target: TimerItem) {
        guard let idString = ids.first, let id = UUID(uuidString: idString), id != target.id else { return }
        var ordered = visibleItems
        guard let from = ordered.firstIndex(where: { $0.id == id }),
              let to = ordered.firstIndex(where: { $0.id == target.id }) else { return }
        let moved = ordered.remove(at: from)
        ordered.insert(moved, at: to)
        applyOrder(ordered)
    }

    /// Applies a new order of the visible subset to the full board order.
    private func applyOrder(_ reorderedSubset: [TimerItem]) {
        let subsetIDs = Set(reorderedSubset.map(\.id))
        var iterator = reorderedSubset.makeIterator()
        let full = items.map { subsetIDs.contains($0.id) ? (iterator.next() ?? $0) : $0 }
        service.reorder(full)
    }
}
