import Foundation

/// One notification to schedule on a device that has no AlarmKit (the watch).
public struct LocalAlert: Hashable, Sendable {
    public var timerID: UUID
    public var runID: UUID
    public var date: Date
    public var alert: ScheduledAlert
    /// 0 = the alert itself; n = nth repeat of the finish while nobody reacts.
    public var repeatIndex: Int

    public init(timerID: UUID, runID: UUID, date: Date, alert: ScheduledAlert, repeatIndex: Int = 0) {
        self.timerID = timerID
        self.runID = runID
        self.date = date
        self.alert = alert
        self.repeatIndex = repeatIndex
    }
}

/// The notifications that should be pending, and when to compute them again.
public struct LocalAlertPlan: Hashable, Sendable {
    /// By date.
    public var alerts: [LocalAlert]
    /// Set when the plan does not reach the end of every run: plan again then, once part of
    /// it has been delivered.
    public var refillDate: Date?

    public init(alerts: [LocalAlert], refillDate: Date? = nil) {
        self.alerts = alerts
        self.refillDate = refillDate
    }
}

/// Shares the notification budget between runs. The total is the only limit: a single
/// long program may use all of it, but every finish gets a slot first, so none is crowded out.
///
/// The plan follows from the runs and the time alone. An alert is in it until the moment it
/// is due, so planning again shortly before never takes back what is pending. An ended run's
/// finish repeats are too: whatever the user does about a finished timer removes the run or
/// gives it a new end, so a finished run still there is one nobody has reacted to.
public enum LocalAlertPlanner {
    public static let totalLimit = 60

    /// Alerts asked from the scheduler per run: `totalLimit` plus room for those
    /// dropped here (count-in ticks, alerts sharing a moment).
    private static let lookahead = 200

    /// Seconds after zero at which an unanswered finish alerts again.
    public static func finishRepeats(for ring: RingDuration) -> [TimeInterval] {
        switch ring {
        case .once: []
        case .seconds(let seconds): Array(stride(from: 5, through: min(seconds, 15), by: 5))
        case .untilStopped: [5, 10, 20, 30, 60]
        }
    }

    /// Paused runs and those ended by the user give nothing. Over the total, finishes win, then
    /// their repeats (every run's first before any second), then the rest, earliest first.
    ///
    /// `runs` may hold runs that chains will start, several of one timer included. A finish
    /// stops repeating once its timer starts again, as it does when the app is there to start
    /// it. Repeats of runs yet to start count among the rest, or the later rounds of a loop
    /// would crowd out what the running timers have to say.
    public static func plan(_ runs: [(run: TimerRun, ring: RingSettings)], now: Date) -> LocalAlertPlan {
        var chosen: [LocalAlert] = []
        var isPartial = false
        /// By timer.
        var starts: [UUID: [Date]] = [:]
        var waiting: Set<UUID> = []
        for (run, _) in runs {
            starts[run.definition.id, default: []].append(run.clock.startedAt)
            if run.clock.startedAt > now { waiting.insert(run.id) }
        }
        for entry in runs {
            let start = entry.run.clock.startedAt
            let restart = starts[entry.run.definition.id]?.filter { $0 > start }.min() ?? .distantFuture
            let own = candidates(for: entry.run, ring: entry.ring, now: now)
                .filter { $0.repeatIndex == 0 || $0.date < restart }
            // An endless run always has more to come than the scheduler looks ahead.
            if !own.isEmpty, entry.run.timeline.finishOffset == nil { isPartial = true }
            chosen += own
        }
        if chosen.count > totalLimit {
            isPartial = true
            chosen.sort { priority($0, waiting: waiting) < priority($1, waiting: waiting) }
            chosen.removeSubrange(totalLimit...)
        }
        chosen.sort { $0.date < $1.date }
        return LocalAlertPlan(alerts: chosen, refillDate: isPartial ? chosen[chosen.count / 2].date : nil)
    }

    /// `waiting`: runs yet to start.
    private static func priority(_ alert: LocalAlert, waiting: Set<UUID>) -> (Int, Int, Date) {
        if alert.repeatIndex > 0 {
            return waiting.contains(alert.runID) ? (2, 0, alert.date) : (1, alert.repeatIndex, alert.date)
        }
        return (alert.alert.kind == .finish ? 0 : 2, 0, alert.date)
    }

    /// Everything `run` still has to say, most important first: the finish, its
    /// repeats, then the others by date.
    private static func candidates(for run: TimerRun, ring: RingSettings, now: Date) -> [LocalAlert] {
        guard !run.isPaused, !run.isEnded || run.endReason == .finished else { return [] }
        let upcoming = AlertScheduler.upcoming(for: run, after: now, limit: lookahead, ring: ring)
        let timeline = run.timeline
        func local(_ date: Date, _ alert: ScheduledAlert, repeatIndex: Int = 0) -> LocalAlert {
            LocalAlert(timerID: run.definition.id, runID: run.id, date: date, alert: alert, repeatIndex: repeatIndex)
        }

        var out: [LocalAlert] = []
        var finishDate: Date?
        // Not taken from `upcoming`: a finish that passed still has repeats to come, and
        // one far down a long program could fall beyond the lookahead.
        if let offset = timeline.finishOffset, let zero = run.clock.date(forElapsed: offset) {
            // An ended run whose zero lies ahead: the device clock was set back since.
            if run.isEnded, zero > now { return [] }
            finishDate = zero
            let finish = ScheduledAlert(offset: offset, kind: .finish)
            if zero > now { out.append(local(zero, finish)) }
            let reminders: [Date] = upcoming.compactMap {
                if case .overtime = $0.alert.kind { $0.date } else { nil }
            }
            let repeats = finishRepeats(for: timeline.overcount ? ring.overtimeRing : ring.ring)
            for (index, delay) in repeats.enumerated() {
                let date = zero.addingTimeInterval(delay)
                // A reminder at the same moment already taps the wrist.
                guard date > now, !reminders.contains(where: { abs($0.timeIntervalSince(date)) <= 1 }) else { continue }
                out.append(local(date, finish, repeatIndex: index + 1))
            }
        }

        // One tap per moment: the more important alert of those sharing it.
        var others: [LocalAlert] = []
        for (date, alert) in upcoming where date > now {
            switch alert.kind {
            case .countIn, .start, .finalCount, .finish: continue
            default: break
            }
            if let finishDate, isSameMoment(date, finishDate) { continue }
            if let last = others.last, isSameMoment(date, last.date) {
                if rank(alert.kind) < rank(last.alert.kind) { others[others.count - 1] = local(date, alert) }
            } else {
                others.append(local(date, alert))
            }
        }
        out += others
        return out
    }

    /// Offsets reached by different sums can differ by a rounding error.
    private static func isSameMoment(_ a: Date, _ b: Date) -> Bool {
        abs(a.timeIntervalSince(b)) < 0.1
    }

    /// Lower is more important; the finish is handled apart.
    private static func rank(_ kind: ScheduledAlert.Kind) -> Int {
        switch kind {
        case .overtime: 0
        case .segment: 1
        default: 2
        }
    }
}

/// The notification slots of one timer and the request each holds. The system knows pending
/// notifications by identifier, one per slot; a request that stays in the plan stays in its
/// slot untouched, so planning again can't delay or lose it.
public struct LocalAlertSlots<Request: Hashable & Sendable>: Hashable, Sendable {
    /// What brings the system's pending notifications in line. Adding to a slot replaces what it held.
    public struct Change: Sendable {
        public var removed: [Int]
        /// In the order planned.
        public var added: [(slot: Int, request: Request)]

        public var isEmpty: Bool { removed.isEmpty && added.isEmpty }
    }

    /// Requests by slot; those just due stay for a moment.
    public private(set) var requests: [Int: Request] = [:]

    public init() {}

    /// `planned`: at most `LocalAlertPlanner.totalLimit` requests, all due after `now`.
    public mutating func update(to planned: [Request], now: Date, date: (Request) -> Date) -> Change {
        var slots = Dictionary(requests.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
        var next: [Int: Request] = [:]
        var new: [Request] = []
        for request in planned {
            if let slot = slots.removeValue(forKey: request) {
                next[slot] = request
            } else {
                new.append(request)
            }
        }
        let dropped = requests.filter { next[$0.key] == nil }
        // Possibly not delivered yet: these slots are only reused when no other is left.
        let settling = dropped.filter { date($0.value) <= now && date($0.value) > now.addingTimeInterval(-settleTime) }
        next.merge(settling) { planned, _ in planned }
        let free = (0..<LocalAlertPlanner.totalLimit).filter { next[$0] == nil }
            + settling.sorted { date($0.value) < date($1.value) }.map(\.key)
        let added = Array(zip(free, new)).map { (slot: $0.0, request: $0.1) }
        for entry in added { next[entry.slot] = entry.request }
        let removed = dropped.filter { date($0.value) > now && next[$0.key] == nil }.keys.sorted()
        requests = next
        return Change(removed: removed, added: added)
    }
}

/// How long after its date a notification may still be on its way.
private let settleTime: TimeInterval = 5

/// How long a finish keeps tapping the wrist while the app is active: the in-app
/// counterpart of the finish repeats.
public enum FinishRing {
    private static let longest: TimeInterval = 60

    /// When the ring for `run`'s finish is over; nil if it is not ringing at `now`: zero not
    /// reached, the user reacted (stopped, paused, added time), or the ring has ended.
    public static func end(for run: TimerRun, ring: RingSettings, now: Date) -> Date? {
        guard let zero = run.endReason == .finished ? run.endedAt : run.finishDate, zero <= now else { return nil }
        let length: TimeInterval = switch run.timeline.overcount ? ring.overtimeRing : ring.ring {
        case .once: 0
        case .seconds(let seconds): seconds
        case .untilStopped: longest
        }
        let end = zero.addingTimeInterval(length)
        return end > now ? end : nil
    }
}
