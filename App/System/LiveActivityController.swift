import ActivityKit
import Foundation
import TimerKit

/// One Live Activity per running timer. Content carries absolute dates, so it is
/// only pushed on actions and on phase / segment changes, never per second.
@MainActor
final class LiveActivityController: TimerSideEffects {
    /// What a pushed state looks like, to detect changes worth an update.
    private struct Signature: Equatable {
        var phase: TimerDisplayState.Phase
        var title: String
        var roundText: String?
        var colorHex: String

        init(_ state: TimerDisplayState) {
            phase = state.phase
            title = state.title
            roundText = state.roundText
            colorHex = state.colorHex
        }
    }

    private enum Operation: Sendable {
        case start(TimerActivityAttributes, TimerDisplayState)
        case update(UUID, TimerDisplayState)
        case end(UUID, TimerDisplayState?, ActivityUIDismissalPolicy)
        /// Updates the activities of these timers and ends all others.
        case reconcile([UUID: TimerDisplayState])
    }

    /// Timers with a live activity → last pushed signature.
    private var pushed: [UUID: Signature] = [:]
    private var queue: Task<Void, Never>?

    private var isEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    /// Re-attaches to activities that survived a relaunch and ends those whose timer no longer runs.
    func reattach(service: TimerService) {
        let now = Date.now
        var keep: [UUID: TimerDisplayState] = [:]
        for activity in Activity<TimerActivityAttributes>.activities {
            let id = activity.attributes.timerID
            guard let item = service.item(id: id), let run = item.run, !run.isEnded else { continue }
            let state = TimerDisplayState.make(definition: item.definition, run: run, now: now)
            keep[id] = state
            pushed[id] = Signature(state)
        }
        enqueue(.reconcile(keep))
    }

    // MARK: TimerSideEffects

    func timerDidChange(_ item: TimerItem, change: TimerChange, service: TimerService) {
        let id = item.id
        let now = Date.now
        let state = TimerDisplayState.make(definition: item.definition, run: item.run, now: now)
        switch change {
        case .started:
            guard isEnabled, let run = item.run, !run.isEnded else { return }
            let definition = item.definition
            let attributes = TimerActivityAttributes(
                timerID: id, name: definition.name, symbol: definition.symbol, colorHex: definition.colorHex,
                canPause: run.canPause, canAddTime: !run.timeline.isStopwatch,
                quickAdd: service.quickAddAmounts(for: item))
            pushed[id] = Signature(state)
            enqueue(.start(attributes, state))
        case .paused, .resumed, .timeAdded, .lapped, .edited:
            guard pushed[id] != nil else { return }
            pushed[id] = Signature(state)
            enqueue(.update(id, state))
        case .stopped:
            guard pushed.removeValue(forKey: id) != nil || hasActivity(id) else { return }
            enqueue(.end(id, state, .after(now.addingTimeInterval(5 * 60))))
        case .finished:
            guard pushed.removeValue(forKey: id) != nil || hasActivity(id) else { return }
            enqueue(.end(id, state, .after(now.addingTimeInterval(60))))
        case .reset, .deleted:
            pushed[id] = nil
            guard hasActivity(id) else { return }
            enqueue(.end(id, state, .immediate))
        }
    }

    func tick(_ items: [TimerItem], from: Date?, to: Date, service: TimerService) {
        for item in items {
            guard let last = pushed[item.id], let run = item.run, !run.isEnded else { continue }
            let state = TimerDisplayState.make(definition: item.definition, run: run, now: to)
            let signature = Signature(state)
            guard signature != last else { continue }
            pushed[item.id] = signature
            enqueue(.update(item.id, state))
        }
    }

    // MARK: ActivityKit (serialized, off the main actor)

    private func hasActivity(_ id: UUID) -> Bool {
        Activity<TimerActivityAttributes>.activities.contains { $0.attributes.timerID == id }
    }

    private func enqueue(_ operation: Operation) {
        let previous = queue
        queue = Task {
            await previous?.value
            await Self.perform(operation)
        }
    }

    private nonisolated static func perform(_ operation: Operation) async {
        switch operation {
        case .start(let attributes, let state):
            for activity in activities(for: attributes.timerID, includingEnded: true) {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            _ = try? Activity<TimerActivityAttributes>.request(attributes: attributes, content: content(state), pushType: nil)
        case .update(let id, let state):
            for activity in activities(for: id, includingEnded: false) {
                await activity.update(content(state))
            }
        case .end(let id, let state, let policy):
            for activity in activities(for: id, includingEnded: true) {
                await activity.end(state.map { content($0) }, dismissalPolicy: policy)
            }
        case .reconcile(let keep):
            for activity in Activity<TimerActivityAttributes>.activities where activity.activityState != .dismissed {
                if let state = keep[activity.attributes.timerID] {
                    await activity.update(content(state))
                } else {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
            }
        }
    }

    private nonisolated static func activities(for id: UUID, includingEnded: Bool) -> [Activity<TimerActivityAttributes>] {
        Activity<TimerActivityAttributes>.activities.filter { activity in
            guard activity.attributes.timerID == id else { return false }
            switch activity.activityState {
            case .active, .stale: return true
            case .ended: return includingEnded
            default: return false
            }
        }
    }

    /// Content goes stale when the countdown on screen reaches zero (segment end / finish)
    /// without the app having pushed the next phase.
    private nonisolated static func content(_ state: TimerDisplayState) -> ActivityContent<TimerDisplayState> {
        let live = state.phase == .running || state.phase == .countIn
        return ActivityContent(state: state, staleDate: live ? state.targetDate : nil)
    }
}
