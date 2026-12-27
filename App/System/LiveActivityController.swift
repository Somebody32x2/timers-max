import ActivityKit
import Foundation
import TimerKit

/// One Live Activity per running timer. Content carries absolute dates, so it is
/// only pushed on actions and on phase / segment changes, never per second.
@MainActor
final class LiveActivityController: TimerSideEffects {
    /// What a pushed state looks like, to detect changes worth an update.
    private struct Signature {
        var phase: TimerDisplayState.Phase
        var title: String
        var roundText: String?
        var colorHex: String
        /// The dates alone tell a repeating single-segment program's cycles apart.
        var targetDate: Date?
        var countUpFrom: Date?

        init(_ state: TimerDisplayState) {
            phase = state.phase
            title = state.title
            roundText = state.roundText
            colorHex = state.colorHex
            targetDate = state.targetDate
            countUpFrom = state.countUpFrom
        }

        /// Dates are derived from "now" on every tick, so they only match approximately.
        func matches(_ other: Signature) -> Bool {
            func close(_ a: Date?, _ b: Date?) -> Bool {
                guard let a, let b else { return a == b }
                return abs(a.timeIntervalSince(b)) < 0.5
            }
            return phase == other.phase && title == other.title && roundText == other.roundText
                && colorHex == other.colorHex && close(targetDate, other.targetDate)
                && close(countUpFrom, other.countUpFrom)
        }
    }

    private enum Operation: Sendable {
        case start(TimerActivityAttributes, TimerDisplayState, request: Int)
        case update(UUID, TimerDisplayState)
        case end(UUID, TimerDisplayState?, ActivityUIDismissalPolicy)
        /// Updates the activities of these timers and ends all others.
        case reconcile([UUID: TimerDisplayState])
    }

    /// Timers with a live activity → last pushed signature.
    private var pushed: [UUID: Signature] = [:]
    /// Number of each timer's latest request, so that an older one failing says nothing about it.
    private var requests: [UUID: Int] = [:]
    /// Timers whose latest request the system refused. Others without an activity had theirs
    /// dismissed by the user, perhaps before a relaunch.
    private var refused: Set<UUID> = []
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

    /// Repeats refused requests: the system takes none while the app is in the background, say
    /// for a timer started from the watch.
    func appBecameActive(_ service: TimerService) {
        let now = Date.now
        guard !refused.isEmpty else { return }
        for item in service.activeItems() where refused.contains(item.id) {
            let state = TimerDisplayState.make(definition: item.definition, run: item.run, now: now)
            // At zero, only not marked ended yet.
            guard state.phase != .finished else { continue }
            start(item, state: state, service: service)
        }
    }

    // MARK: TimerSideEffects

    func timerDidChange(_ item: TimerItem, change: TimerChange, service: TimerService) {
        let id = item.id
        let now = Date.now
        let state = TimerDisplayState.make(definition: item.definition, run: item.run, now: now)
        if !item.isActive || change == .deleted { refused.remove(id) }
        switch change {
        case .started:
            start(item, state: state, service: service)
        case .paused, .resumed, .timeAdded, .lapped, .edited:
            // A snoozed timer lost its activity when it finished; others may have failed
            // or expired. One the user dismissed stays in `pushed` and is left alone.
            if item.isActive, pushed[id] == nil || hasExpiredActivity(id) {
                start(item, state: state, service: service)
            } else if pushed[id] != nil {
                pushed[id] = Signature(state)
                enqueue(.update(id, state))
            }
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
            guard !signature.matches(last) else { continue }
            pushed[item.id] = signature
            enqueue(.update(item.id, state))
        }
    }

    func settle() async { await queue?.value }

    /// The digits' typeface is read from the settings when an activity renders, so every
    /// activity is updated to redraw. "+N" amounts are fixed attributes: activities with
    /// outdated ones are replaced.
    func settingsDidChange(service: TimerService) {
        let now = Date.now
        for item in service.activeItems() where pushed[item.id] != nil {
            guard let run = item.run, !run.isEnded else { continue }
            let id = item.id
            let live = Self.activities(for: id, includingEnded: false)
            // One the user dismissed stays dismissed.
            guard !live.isEmpty else { continue }
            let state = TimerDisplayState.make(definition: item.definition, run: run, now: now)
            let quickAdd = service.quickAddAmounts(for: item)
            if live.contains(where: { $0.attributes.quickAdd != quickAdd }) {
                start(item, state: state, service: service)
            } else {
                pushed[id] = Signature(state)
                enqueue(.update(id, state))
            }
        }
    }

    /// Requests the activity of a running timer, replacing any older one.
    private func start(_ item: TimerItem, state: TimerDisplayState, service: TimerService) {
        guard isEnabled, let run = item.run, !run.isEnded else { return }
        let definition = item.definition
        let attributes = TimerActivityAttributes(
            timerID: item.id, name: definition.name, symbol: definition.symbol, colorHex: definition.colorHex,
            canPause: run.canPause, canAddTime: !run.timeline.isStopwatch,
            quickAdd: service.quickAddAmounts(for: item))
        pushed[item.id] = Signature(state)
        refused.remove(item.id)
        let request = (requests[item.id] ?? 0) + 1
        requests[item.id] = request
        enqueue(.start(attributes, state, request: request))
    }

    private func hasExpiredActivity(_ id: UUID) -> Bool {
        let states = Activity<TimerActivityAttributes>.activities
            .filter { $0.attributes.timerID == id }.map(\.activityState)
        return states.contains(.ended) && !states.contains(.active) && !states.contains(.stale)
    }

    // MARK: ActivityKit (serialized, off the main actor)

    private func hasActivity(_ id: UUID) -> Bool {
        Activity<TimerActivityAttributes>.activities.contains { $0.attributes.timerID == id }
    }

    private func enqueue(_ operation: Operation) {
        let previous = queue
        queue = Task {
            await previous?.value
            let succeeded = await Self.perform(operation)
            if !succeeded, case .start(let attributes, _, let request) = operation, requests[attributes.timerID] == request {
                pushed[attributes.timerID] = nil
                refused.insert(attributes.timerID)
            }
        }
    }

    /// False if the system refused a new activity.
    private nonisolated static func perform(_ operation: Operation) async -> Bool {
        switch operation {
        case .start(let attributes, let state, _):
            for activity in activities(for: attributes.timerID, includingEnded: true) {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            do {
                _ = try Activity<TimerActivityAttributes>.request(attributes: attributes, content: content(state), pushType: nil)
            } catch {
                return false
            }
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
        return true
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
