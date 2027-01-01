import SwiftUI
import TimerKit
import UniformTypeIdentifiers

/// Export everything, or preview and merge a backup file.
struct BackupView: View {
    @Environment(TimerService.self) private var service
    @State private var picking = false
    @State private var pending: BackupFile?
    @State private var plan: BackupPlan?
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                ShareLink(item: BackupExport(container: service.container),
                          preview: SharePreview("Timers backup")) {
                    Label("Export Backup", systemImage: "square.and.arrow.up")
                }
                ShareLink(item: ExportFile.historyCSV(service.container),
                          preview: SharePreview("Timers history")) {
                    Label("Export History as CSV", systemImage: "tablecells")
                }
            } footer: {
                Text("The backup holds all boards, timers and history in one JSON file.")
            }

            Section {
                Button { picking = true } label: {
                    Label("Import Backup", systemImage: "square.and.arrow.down")
                }
            } footer: {
                Text("You can review the changes before anything is imported. Importing never deletes anything.")
            }

            if let plan {
                Section("Import Preview") {
                    if plan.isEmpty {
                        Text("Everything in this file is already here.")
                    } else {
                        LabeledContent("Boards to add", value: "\(plan.newBoards.count)")
                        LabeledContent("Boards to replace", value: "\(plan.changedBoards.count)")
                        LabeledContent("Timers to add", value: "\(plan.newTimers.count)")
                        LabeledContent("Timers to replace", value: "\(plan.changedTimers.count)")
                        ForEach(plan.changedTimers, id: \.definition.id) { timer in
                            Text(timer.definition.name).foregroundStyle(.secondary)
                        }
                        LabeledContent("History events to add", value: "\(plan.newEvents.count)")
                        LabeledContent("Finished runs to add", value: "\(plan.newRuns.count)")
                        Button("Import") { apply() }
                    }
                    Button("Cancel", role: .cancel) { clear() }
                }
            }

            if let message {
                Section { Text(message) }
            }
        }
        .navigationTitle("Export and Import")
        .fileImporter(isPresented: $picking, allowedContentTypes: [.json]) { result in
            preview(result)
        }
    }

    private func preview(_ result: Result<URL, any Error>) {
        clear()
        message = nil
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let file = try BackupCodec.decode(Data(contentsOf: url))
            service.save()
            plan = BackupPlan(importing: file, into: try BackupStore.snapshot(of: service.context))
            pending = file
        } catch {
            message = error.localizedDescription
        }
    }

    private func apply() {
        guard let pending else { return }
        do {
            try BackupStore.apply(pending, service: service)
            message = String(localized: "Import finished.")
        } catch {
            message = error.localizedDescription
        }
        clear()
    }

    private func clear() {
        pending = nil
        plan = nil
    }
}
