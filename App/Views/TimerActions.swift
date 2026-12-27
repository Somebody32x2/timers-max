import CoreTransferable
import SwiftUI
import TimerKit
import UniformTypeIdentifiers

/// A shareable timers definition file (`<name>.timers.json`).
struct SingleTimerExport: Transferable {
    let definitions: [TimerDefinition]
    let fileName: String

    init(_ definition: TimerDefinition) {
        definitions = [definition]
        fileName = "\(definition.name).timers.json"
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { file in
            try DefinitionCodec.encode(file.definitions)
        }
        .suggestedFileName { $0.fileName }
    }
}

/// Share button exporting one timer definition as JSON.
struct TimerExportLink: View {
    let definition: TimerDefinition

    var body: some View {
        ShareLink(
            item: SingleTimerExport(definition),
            preview: SharePreview(definition.name, image: Image(systemName: definition.symbol))
        ) {
            Label("Export JSON", systemImage: "square.and.arrow.up")
        }
    }
}

/// A board action that ends a timer's run, which cannot be undone.
struct RunEndingAction {
    enum Kind { case stop, reset, archive }

    let kind: Kind
    let item: TimerItem

    /// Whether to ask first: archiving a live run always; Stop and Reset once a run is
    /// past its first seconds and has not reached zero (in overtime, Stop dismisses it).
    var needsConfirmation: Bool {
        guard let run = item.run, !run.isEnded else { return false }
        if kind == .archive { return true }
        let snapshot = run.snapshot(at: .now)
        return !snapshot.isOvertime && snapshot.elapsed > 5
    }

    var title: Text {
        switch kind {
        case .stop: Text("Stop “\(item.name)”?")
        case .reset: Text("Reset “\(item.name)”?")
        case .archive: Text("Archive “\(item.name)”?")
        }
    }

    var confirmLabel: LocalizedStringKey {
        switch kind {
        case .stop: "Stop Timer"
        case .reset: "Reset Timer"
        case .archive: "Stop and Archive"
        }
    }

    var message: Text {
        switch kind {
        case .stop, .reset: Text("The current run ends and can’t be resumed.")
        case .archive: Text("It is still running. Archiving stops it.")
        }
    }

    @MainActor func perform(with service: TimerService) {
        switch kind {
        case .stop: service.stop(item)
        case .reset: service.reset(item)
        case .archive: service.setArchived(item, true)
        }
    }
}

/// Context-menu items for a timer on the board.
struct TimerMenuItems: View {
    let item: TimerItem
    let boards: [TimerBoard]
    var onEdit: () -> Void
    var onDelete: () -> Void
    var onEnd: (RunEndingAction.Kind) -> Void

    @Environment(TimerService.self) private var service

    var body: some View {
        let definition = item.definition
        let run = item.run
        Section {
            if let run, !run.isEnded {
                if run.isPaused {
                    Button("Resume", systemImage: "play.fill") { service.resume(item) }
                } else if run.canPause {
                    Button("Pause", systemImage: "pause.fill") { service.pause(item) }
                }
                Button("Stop", systemImage: "stop.fill") { onEnd(.stop) }
                if !run.timeline.isStopwatch {
                    Menu("Add Time", systemImage: "plus") {
                        ForEach(service.quickAddAmounts(for: item), id: \.self) { amount in
                            Button(QuickAdd.label(amount)) { service.addTime(item, seconds: amount) }
                                .accessibilityLabel(Text("Add \(TimeFormat.spoken(amount))"))
                        }
                    }
                }
            } else {
                Button("Start", systemImage: "play.fill") { service.start(item) }
                if service.canAdjustStartTime(item) {
                    Menu("Start Time", systemImage: "timer") {
                        StartTimeMenuItems(item: item)
                    }
                }
            }
            if run != nil {
                Button("Reset", systemImage: "arrow.counterclockwise") { onEnd(.reset) }
            }
        }
        Section {
            Button("Edit", systemImage: "pencil", action: onEdit)
            Button("Duplicate", systemImage: "plus.square.on.square") { service.duplicate(item) }
            if !boards.isEmpty {
                Menu("Move to Board", systemImage: "folder") {
                    ForEach(boards) { board in
                        Button {
                            move(to: board)
                        } label: {
                            if item.board?.id == board.id {
                                Label(board.name, systemImage: "checkmark")
                            } else {
                                Label(board.name, systemImage: board.symbol)
                            }
                        }
                    }
                }
            }
            TimerExportLink(definition: definition)
            Button("Archive", systemImage: "archivebox") { onEnd(.archive) }
        }
        Section {
            Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }

    private func move(to board: TimerBoard) {
        guard item.board?.id != board.id else { return }
        item.board = board
        service.save()
        service.reloadWidgets()
    }
}

/// Menu items changing a countdown's start time: each "+N" amount, then each "−N".
struct StartTimeMenuItems: View {
    let item: TimerItem

    @Environment(TimerService.self) private var service

    var body: some View {
        let amounts = service.startQuickAddAmounts(for: item)
        Section {
            ForEach(amounts, id: \.self) { amount in
                Button(QuickAdd.label(amount)) { service.adjustStartTime(item, by: amount) }
                    .accessibilityLabel(Text("Add \(TimeFormat.spoken(amount)) to start time"))
            }
        }
        Section {
            ForEach(amounts, id: \.self) { amount in
                Button(QuickAdd.minusLabel(amount)) { service.adjustStartTime(item, by: -amount) }
                    .accessibilityLabel(Text("Remove \(TimeFormat.spoken(amount)) from start time"))
            }
        }
    }
}
