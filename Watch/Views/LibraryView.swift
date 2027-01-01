import SwiftUI
import TimerKit

/// Every timer the watch can start: the iPhone's library and the built-in presets.
struct LibraryView: View {
    /// Clock-time presets are left out: their alarm needs the iPhone, which does not
    /// know the watch's presets.
    private let presets = Presets.all
        .filter { if case .alarm = $0.kind { false } else { true } }
        .map { (key: $0.name, definition: PresetText.localized($0)) }

    @Environment(WatchModel.self) private var model

    var body: some View {
        List {
            Section("My Timers") {
                if model.libraryTimers.isEmpty {
                    Text("Timers you create on your iPhone appear here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(model.libraryTimers) { item in
                    WatchTimerRow(definition: item.definition, live: live { $0.timerID == item.id },
                                  isPending: model.link?.pending.contains(item.id) ?? false) {
                        model.start(item)
                    }
                    .accessibilityIdentifier("watch.timer.\(item.name)")
                }
            }
            Section("Presets") {
                ForEach(presets, id: \.key) { key, preset in
                    WatchTimerRow(definition: preset, live: live { !$0.isRemote && $0.run.definition.runs(like: preset) }) {
                        if case .stopwatch = preset.kind {
                            model.startStopwatch()
                        } else {
                            model.startPreset(preset)
                        }
                    }
                    .accessibilityIdentifier("watch.preset.\(key)")
                }
            }
        }
        .navigationTitle("Library")
    }

    private func live(where matches: (WatchRun) -> Bool) -> WatchRun? {
        model.runs.first { !$0.run.isEnded && matches($0) }
    }
}

extension TimerDefinition {
    /// Whether this timer has `preset`'s name and takes the same course. Presets and their
    /// segments get new ids on every call, so those say nothing.
    func runs(like preset: TimerDefinition) -> Bool {
        guard name == preset.name, countIn == preset.countIn, overcount == preset.overcount,
              repeatMode == preset.repeatMode else { return false }
        guard case .program(let own) = kind, case .program(let other) = preset.kind else { return kind == preset.kind }
        return own.flattened().elementsEqual(other.flattened()) { own, other in
            var own = own
            own.segment.id = other.segment.id
            return own == other
        }
    }
}
