import SwiftUI
import TimerKit
import UniformTypeIdentifiers

/// Built-in presets (interval programs and simple timers) plus definition import/export.
struct PresetsLibraryView: View {
    @Environment(TimerService.self) private var service
    @State private var selection: TimerDefinition?
    @State private var importing = false
    @State private var importOutcome: PresetImportOutcome?

    private let programs: [LibraryPreset]
    private let timers: [LibraryPreset]

    init() {
        let all = Presets.all.map { LibraryPreset(key: $0.name, definition: PresetText.localized($0)) }
        programs = all.filter { PresetInfo.isProgram($0.definition) }
        timers = all.filter { !PresetInfo.isProgram($0.definition) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Interval programs") {
                    ForEach(programs) { row($0) }
                }
                Section("Timers") {
                    ForEach(timers) { row($0) }
                }
            }
            .navigationTitle("Presets")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Import", systemImage: "square.and.arrow.down") { importing = true }
                        .accessibilityIdentifier(AccessibilityID.presetImport)
                    ShareLink(item: ExportFile.definitions(service.container),
                              preview: SharePreview("Timer definitions (archived timers not included)")) {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier(AccessibilityID.presetExport)
                }
            }
            .sheet(item: $selection) { PresetDetailView(preset: $0).closesForOpenedTimer() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                importOutcome = importDefinitions(result)
            }
            .alert(
                importOutcome?.title ?? "",
                isPresented: Binding(get: { importOutcome != nil }, set: { if !$0 { importOutcome = nil } }),
                presenting: importOutcome
            ) { _ in
                Button("OK", role: .cancel) {}
            } message: { outcome in
                Text(outcome.message)
            }
        }
    }

    private func row(_ preset: LibraryPreset) -> some View {
        Button {
            selection = preset.definition
        } label: {
            PresetLibraryRow(preset: preset.definition)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("\(AccessibilityID.presetRow).\(preset.key)")
        .accessibilityHint(Text("Shows the segments and lets you add or start this preset"))
    }

    /// Reads a definitions file (security-scoped) and adds every timer to the default board.
    private func importDefinitions(_ result: Result<URL, any Error>) -> PresetImportOutcome {
        do {
            let url = try result.get()
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let definitions = try DefinitionCodec.decode(try Data(contentsOf: url))
            let board = service.defaultBoard()
            for definition in definitions { service.create(definition, on: board) }
            guard service.save() else { return .failure(String(localized: "The timers could not be saved.")) }
            return PresetImportOutcome(
                title: String(localized: "Import complete"),
                message: String(localized: "Added \(definitions.count) timers to “\(board.name)”.")
            )
        } catch DefinitionCodec.ImportError.wrongFormat {
            return .failure(String(localized: "This file is not a Timers definitions file."))
        } catch DefinitionCodec.ImportError.unsupportedVersion {
            return .failure(String(localized: "This file was made by a newer version of Timers."))
        } catch DefinitionCodec.ImportError.invalidTimer(let name) {
            return .failure(String(localized: "“\(name)” has values that are out of range. Nothing was imported."))
        } catch is DecodingError {
            return .failure(String(localized: "The file is damaged or not in the expected format."))
        } catch {
            return .failure(error.localizedDescription)
        }
    }
}

/// A library preset in the user's language, with its canonical (English) name as a stable key.
private struct LibraryPreset: Identifiable {
    let key: String
    let definition: TimerDefinition

    var id: String { key }
}

private struct PresetImportOutcome {
    let title: String
    let message: String

    static func failure(_ message: String) -> PresetImportOutcome {
        PresetImportOutcome(title: String(localized: "Import failed"), message: message)
    }
}

private struct PresetLibraryRow: View {
    let preset: TimerDefinition
    @ScaledMetric private var badgeSize: CGFloat = 40

    var body: some View {
        let color = Color(hex: preset.colorHex)
        HStack(spacing: 14) {
            Image(systemName: preset.symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: badgeSize, height: badgeSize)
                .background(color.opacity(0.18), in: .rect(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(preset.name)
                    .font(.headline)
                Text(PresetInfo.summary(preset))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if !preset.notes.isEmpty {
                    Text(preset.notes)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Display helpers for library rows.
enum PresetInfo {
    static func isProgram(_ definition: TimerDefinition) -> Bool {
        if case .program = definition.kind { return true }
        return false
    }

    /// "4m · 17 segments", "3m", "Stopwatch", "Alarm at 7:30 AM".
    static func summary(_ definition: TimerDefinition) -> String {
        switch definition.kind {
        case .countdown(let duration):
            return TimeFormat.short(duration)
        case .stopwatch:
            return String(localized: "Stopwatch")
        case .alarm(let time):
            let date = Calendar.current.date(from: DateComponents(hour: time.hour, minute: time.minute)) ?? .now
            return String(localized: "Alarm at \(date.formatted(date: .omitted, time: .shortened))")
        case .program(let program):
            let count = program.flattened().count
            return String(localized: "\(TimeFormat.short(program.totalDuration)) · \(count) segments")
        }
    }
}
