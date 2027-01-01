import Foundation

/// Bounds for values read from a file. The app's editors stay far inside them; values
/// outside would trap or hang while being expanded and formatted. Checked on import
/// only, so existing stores still open.
enum ImportLimits {
    /// The editor's longest countdown is 9999 hours.
    static let duration: TimeInterval = 10_000 * 3600
    static let repeats = 1_000
    /// Steps a program expands to, repeats and rounds included.
    static let expandedSteps = 10_000
    static let countInSeconds = 3_600
    static let listLength = 100
    /// Longest fixed ringing time.
    static let ringSeconds: TimeInterval = 3_600
    /// Seconds between repeating alerts.
    static let interval: ClosedRange<TimeInterval> = 1...duration
    /// Largest distance from 1970 of an imported date, and size of a history number.
    static let history: Double = 1e11

    static func isDuration(_ value: TimeInterval) -> Bool { value >= 0 && value <= duration }
    static func isHistoryValue(_ value: Double) -> Bool { abs(value) <= history }
    static func isDate(_ date: Date) -> Bool { isHistoryValue(date.timeIntervalSince1970) }
}

extension TimerDefinition {
    /// Whether every number is safe to run and display. NaN and infinity fail the range checks.
    var hasImportableValues: Bool {
        guard kind.hasImportableValues, alerts.hasImportableValues, repeatMode.hasImportableCount else { return false }
        if let countIn, !(0...ImportLimits.countInSeconds).contains(countIn.seconds) { return false }
        for amounts in [quickAdd, startQuickAdd].compactMap({ $0 }) {
            guard amounts.count <= ImportLimits.listLength, amounts.allSatisfy(ImportLimits.isDuration) else { return false }
        }
        return chain.map { ImportLimits.isDuration($0.delay) } ?? true
    }
}

extension RepeatMode {
    /// `cycles` clamps a count below 1, so check the stored number.
    var hasImportableCount: Bool {
        if case .times(let n) = self { return (1...ImportLimits.repeats).contains(n) }
        return true
    }
}

extension TimerKind {
    var hasImportableValues: Bool {
        switch self {
        case .countdown(let duration): ImportLimits.isDuration(duration)
        case .stopwatch: true
        case .alarm(let time): (0...23).contains(time.hour) && (0...59).contains(time.minute)
        case .program(let program): program.hasImportableValues
        }
    }
}

extension AlertConfig {
    var hasImportableValues: Bool {
        for value in [every, overtimeRepeat].compactMap({ $0 }) where !ImportLimits.interval.contains(value) { return false }
        if let ring, !ring.hasImportableValues { return false }
        guard (0...ImportLimits.repeats).contains(overtimeMaxRepeats),
              remainingMarks.count <= ImportLimits.listLength,
              remainingMarks.allSatisfy(ImportLimits.isDuration) else { return false }
        guard let points = cues?.points else { return true }
        return points.count <= ImportLimits.listLength && points.allSatisfy { ImportLimits.isDuration($0.value) }
    }
}

extension RingSettings {
    var hasImportableValues: Bool {
        for case .seconds(let s)? in [ring, overtimeRing, segmentRing] {
            guard s > 0, s <= ImportLimits.ringSeconds else { return false }
        }
        if let interval = reminders.interval, !ImportLimits.interval.contains(interval) { return false }
        return reminders.maxCount.map { (0...ImportLimits.repeats).contains($0) } ?? true
    }
}

extension Program {
    var hasImportableValues: Bool {
        guard (1...ImportLimits.repeats).contains(rounds) else { return false }
        func isValid(_ segment: Segment) -> Bool {
            guard ImportLimits.isDuration(segment.duration) else { return false }
            guard let step = segment.roundStep else { return true }
            return abs(step) <= ImportLimits.duration
        }
        /// Loop iterations `flattened()` needs, or nil when a value or the total is out of bounds.
        func steps(_ nodes: [ProgramNode]) -> Int? {
            var total = 0
            for node in nodes {
                switch node {
                case .segment(let segment):
                    guard isValid(segment) else { return nil }
                    total += 1
                case .block(let block):
                    guard (1...ImportLimits.repeats).contains(block.repeats), let inner = steps(block.children) else { return nil }
                    total += block.repeats * max(1, inner)
                }
                guard total <= ImportLimits.expandedSteps else { return nil }
            }
            return total
        }
        guard [warmUp, coolDown].allSatisfy({ $0.map(isValid) ?? true }),
              let perRound = steps(nodes), rounds * max(1, perRound) <= ImportLimits.expandedSteps
        else { return false }
        // Per-repeat changes can push a sum of valid segments out of range.
        return ImportLimits.isDuration(totalDuration)
    }
}
