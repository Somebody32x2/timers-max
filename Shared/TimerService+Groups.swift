import Foundation
import TimerKit

/// Actions on all timers of a board at once.
enum GroupAction: String, CaseIterable, Sendable {
    case start, finishTogether, pause, resume, addMinute, reset
}

extension TimerService {
    func perform(_ action: GroupAction, on items: [TimerItem], at date: Date = .now) {
        switch action {
        case .start:
            for item in items where !item.isActive { start(item, at: date) }
        case .finishTogether:
            startFinishingTogether(items, at: date)
        case .pause:
            for item in items { pause(item, at: date) }
        case .resume:
            // Timers the group holds are released by the alignment, not here.
            for item in items where item.run?.isHeld != true { resume(item, at: date) }
        case .addMinute:
            for item in items where item.isActive { addTime(item, seconds: 60, at: date) }
        case .reset:
            for item in items where item.run != nil { reset(item, at: date) }
        }
    }

    /// (Re)starts every member that has an end, delaying the shorter ones.
    private func startFinishingTogether(_ items: [TimerItem], at date: Date) {
        let members = items.filter { $0.isReadable && FinishTogether.canJoin($0.definition) }
        // End old runs first, so stopping one can't re-plan the new group.
        for item in members where item.isActive { suppressChain(item); stop(item, at: date) }
        let runs = FinishTogether.start(members.map(\.definition), defaultCountIn: settings.defaultCountIn, at: date)
        for (item, run) in zip(members, runs) { adopt(run, for: item, at: date) }
    }

    /// Re-plans the waiting members of `group` and stores what moved.
    func realign(_ group: UUID, at date: Date = .now) {
        var items: [TimerItem] = []
        var runs: [TimerRun] = []
        for item in activeItems() {
            guard var run = item.run, run.finishGroup == group else { continue }
            run.advance(to: date)
            run.updateWaitingDefinition(item.definition, at: date)
            items.append(item)
            runs.append(run)
        }
        let before = items.map(\.run)
        FinishTogether.align(&runs, at: date)
        for (index, item) in items.enumerated() where before[index] != runs[index] {
            replan(runs[index], for: item)
        }
    }
}
