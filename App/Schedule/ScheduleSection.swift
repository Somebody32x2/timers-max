import SwiftUI
import TimerKit

/// Editor section for a timer's scheduled start.
struct ScheduleSection: View {
    @Binding var schedule: StartSchedule?
    /// The stored schedule being edited, if any.
    let original: StartSchedule?

    var body: some View {
        Section {
            Toggle("Scheduled start", isOn: enabled)
            if let current = schedule {
                DatePicker("Start at", selection: time, displayedComponents: .hourAndMinute)
                weekdayRow(current)
                if current.repeats {
                    Toggle("Skip next start", isOn: skipNext)
                }
                Toggle("Pause until", isOn: paused)
                if current.pausedUntil != nil {
                    DatePicker("Resume", selection: pauseDate, in: Date.now...)
                }
            }
        } header: {
            Text("Schedule")
        } footer: {
            footer
        }
        .task(id: schedule != nil) {
            guard schedule != nil, !AppGroup.isUITesting else { return }
            _ = await AlertPermissions.request()
        }
    }

    @ViewBuilder private var footer: some View {
        if let schedule {
            if let next = schedule.replacing(original, at: .now).nextOccurrence(after: .now) {
                Text("Next start: \(next.formatted(date: .abbreviated, time: .shortened)). With no days selected it starts once.")
            } else {
                Text("No start ahead.")
            }
        }
    }

    private func weekdayRow(_ current: StartSchedule) -> some View {
        let calendar = Calendar.current
        let days = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        return HStack {
            ForEach(days, id: \.self) { (day: Int) in
                let selected = current.weekdays.contains(day)
                Button {
                    if selected { schedule?.weekdays.remove(day) } else { schedule?.weekdays.insert(day) }
                    schedule?.skipped = nil
                } label: {
                    Text(verbatim: calendar.veryShortStandaloneWeekdaySymbols[day - 1])
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .background(selected ? Color.accentColor.opacity(0.25) : Color.clear, in: Circle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(verbatim: calendar.standaloneWeekdaySymbols[day - 1]))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var enabled: Binding<Bool> {
        Binding {
            schedule != nil
        } set: { on in
            schedule = on ? original ?? StartSchedule(hour: 7, minute: 0, handledThrough: .now) : nil
        }
    }

    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: schedule?.hour ?? 7, minute: schedule?.minute ?? 0,
                                  second: 0, of: .now) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            schedule?.hour = parts.hour ?? 7
            schedule?.minute = parts.minute ?? 0
            schedule?.skipped = nil
        }
    }

    private var skipNext: Binding<Bool> {
        Binding {
            schedule?.skipped.map { $0 > .now } ?? false
        } set: { on in
            schedule?.skipped = nil
            guard on, let current = schedule else { return }
            schedule?.skipped = current.replacing(original, at: .now).nextOccurrence(after: .now)
        }
    }

    private var paused: Binding<Bool> {
        Binding {
            schedule?.pausedUntil != nil
        } set: { on in
            schedule?.pausedUntil = on ? Date.now.addingTimeInterval(7 * 86_400) : nil
        }
    }

    private var pauseDate: Binding<Date> {
        Binding {
            schedule?.pausedUntil ?? .now
        } set: { date in
            schedule?.pausedUntil = date
        }
    }
}
