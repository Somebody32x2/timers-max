import Foundation

/// How countdown numbers are given.
public enum CountdownVoice: String, Codable, Sendable, CaseIterable { case beep, voice, both }

/// A sound to play at an absolute date.
public struct PlannedSound: Hashable, Sendable {
    public enum Sound: Hashable, Sendable { case tick, lastTick, go, cue, finish, reminder, segment }

    public var date: Date
    public var sound: Sound
    /// Text to speak at `date`; nil = nothing.
    public var speech: String?
    public var timerID: UUID
    public var alert: ScheduledAlert
    /// False when only `speech` is wanted: check it before playing `sound`.
    public var playsSound: Bool

    public init(date: Date, sound: Sound, speech: String?, timerID: UUID, alert: ScheduledAlert, playsSound: Bool = true) {
        self.date = date
        self.sound = sound
        self.speech = speech
        self.timerID = timerID
        self.alert = alert
        self.playsSound = playsSound
    }
}

public enum SoundCuePlan {
    /// Sounds closer together than this are played once.
    static let mergeWindow: TimeInterval = 0.05

    /// Sounds of `run` due in (now, now + horizon]. Empty while paused or ended.
    ///
    /// `voice` decides how the count-in and final countdown are given: with `.beep`
    /// they are not spoken; with `.voice` a spoken tick has no sound (`playsSound`),
    /// while "Go" keeps it. Other announcements are spoken whenever the timer speaks.
    public static func plan(
        for run: TimerRun,
        from now: Date,
        horizon: TimeInterval = 12,
        voice: CountdownVoice,
        ring: RingSettings? = nil
    ) -> [PlannedSound] {
        guard horizon > 0 else { return [] }
        let end = now.addingTimeInterval(horizon)
        let upcoming = AlertScheduler.upcoming(for: run, after: now, horizon: horizon, ring: ring, finalCount: true)
        let countIn = run.countIn
        let speaks = run.definition.alerts.speak
        let speaksNumbers = voice != .beep
        return upcoming.compactMap { entry -> PlannedSound? in
            guard entry.date > now, entry.date <= end else { return nil }
            let alert = entry.alert
            let sound: PlannedSound.Sound
            var speech: String?
            var playsSound = true
            switch alert.kind {
            case .countIn(let n):
                sound = n == 1 ? .lastTick : .tick
                if speaksNumbers, countIn.spoken { speech = alert.message }
                playsSound = countIn.sound && !(voice == .voice && speech != nil)
            case .start:
                sound = .go
                if speaksNumbers, countIn.spoken { speech = alert.message }
                playsSound = countIn.sound
            case .finalCount(let n):
                sound = n == 1 ? .lastTick : .tick
                if speaksNumbers, speaks { speech = alert.message }
                playsSound = !(voice == .voice && speech != nil)
            case .cuePoint, .remaining, .halfway, .interval:
                sound = .cue
                if speaks { speech = alert.message }
            case .segment:
                sound = .segment
                if speaks { speech = alert.message }
            case .finish:
                sound = .finish
                if speaks { speech = alert.message }
            case .overtime:
                sound = .reminder
                if speaks { speech = alert.message }
            }
            guard playsSound || speech != nil else { return nil }
            return PlannedSound(date: entry.date, sound: sound, speech: speech, timerID: run.definition.id,
                                alert: alert, playsSound: playsSound)
        }
    }

    /// Merges plans of several timers, sorted by date. Sounds of the same kind within
    /// 50 ms of each other become one entry; differing speech is joined so none is lost.
    public static func merge(_ plans: [[PlannedSound]]) -> [PlannedSound] {
        var out: [PlannedSound] = []
        for next in plans.flatMap({ $0 }).sorted(by: { $0.date < $1.date }) {
            var match: Int?
            for i in out.indices.reversed() {
                if next.date.timeIntervalSince(out[i].date) > mergeWindow { break }
                if out[i].sound == next.sound {
                    match = i
                    break
                }
            }
            guard let match else {
                out.append(next)
                continue
            }
            out[match].playsSound = out[match].playsSound || next.playsSound
            if let speech = next.speech {
                if let kept = out[match].speech {
                    if !kept.components(separatedBy: ", ").contains(speech) { out[match].speech = "\(kept), \(speech)" }
                } else {
                    out[match].speech = speech
                }
            }
        }
        return out
    }
}
