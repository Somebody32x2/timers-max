import Foundation

/// A timer understood from a line of text.
public struct ParsedTimer: Hashable, Sendable {
    /// nil when the text names no timer.
    public var name: String?
    public var kind: TimerKind

    /// The given name, or one derived from what the timer does.
    public var displayName: String {
        if let name { return name }
        switch kind {
        case .countdown(let d): return String(localized: "\(TimeFormat.short(d)) timer")
        case .stopwatch: return String(localized: "Stopwatch")
        case .alarm(let t): return String(localized: "Alarm \(Self.clock(t))")
        case .program: return String(localized: "Intervals")
        }
    }

    /// One-line description for the preview and for Shortcuts.
    public var summary: String {
        switch kind {
        case .countdown(let d): return String(localized: "Countdown of \(TimeFormat.spoken(d))")
        case .stopwatch: return String(localized: "Stopwatch")
        case .alarm(let t): return String(localized: "Alarm at \(Self.clock(t))")
        case .program(let program):
            let parts = program.nodes.map(Self.describe).joined(separator: String(localized: ", then "))
            return String(localized: "\(parts) (\(TimeFormat.short(program.totalDuration)) in total)")
        }
    }

    public func definition() -> TimerDefinition {
        var definition = TimerDefinition(name: displayName, kind: kind)
        switch kind {
        case .countdown:
            break
        case .stopwatch:
            definition.symbol = "stopwatch"
            definition.countIn = .off
        case .alarm:
            definition.symbol = "alarm"
            definition.countIn = .off
        case .program:
            definition.symbol = "repeat"
            definition.overcount = false
        }
        return definition
    }

    private static func clock(_ t: ClockTime) -> String {
        "\(t.hour):\(t.minute < 10 ? "0" : "")\(t.minute)"
    }

    private static func describe(_ node: ProgramNode) -> String {
        switch node {
        case .segment(let s): "\(TimeFormat.short(s.duration)) \(s.name)"
        case .block(let b): "\(b.repeats) × (\(b.children.map(describe).joined(separator: ", ")))"
        }
    }
}

/// Why a line of text could not be turned into a timer.
public struct TimerTextError: Error, Equatable, Sendable {
    public var message: String
    /// Character offsets of the part that was not understood.
    public var range: Range<Int>

    /// The part of `text` the error points at.
    public func excerpt(of text: String) -> String {
        String(text.dropFirst(range.lowerBound).prefix(range.count))
    }
}

/// Turns "3x 45s work 15s rest", "pasta 9 min", "25/5 x4 then 15", "at 17:30" or
/// "1h20" into a timer. Local and deterministic.
///
/// A number without a unit means minutes, or the next smaller unit directly after
/// hours or minutes ("1h20"). "a/b" is a work and rest pair.
public enum TimerTextParser {
    public static let maxDuration: TimeInterval = 99 * 3600
    public static let maxRepeats = 999
    public static let maxSegments = 2000

    public static func parse(_ text: String) -> Result<ParsedTimer, TimerTextError> {
        var parser = Parser(text)
        do {
            return .success(try parser.run())
        } catch let error as TimerTextError {
            return .failure(error)
        } catch {
            return .failure(TimerTextError(message: String(localized: "Not understood"), range: 0..<text.count))
        }
    }
}

private struct Token {
    enum Kind: Equatable { case number, clock, word, slash, then }
    var kind: Kind
    /// Lowercased.
    var text: String
    var range: Range<Int>
}

private struct Item {
    var seconds: TimeInterval
    var role: SegmentRole?
    var name: String?
}

private struct Group {
    var items: [Item] = []
    var repeats: Int?
    var repeatRange: Range<Int> = 0..<0
}

private let units: [String: Int] = [
    "h": 3600, "hr": 3600, "hrs": 3600, "hour": 3600, "hours": 3600,
    "m": 60, "min": 60, "mins": 60, "minute": 60, "minutes": 60,
    "s": 1, "sec": 1, "secs": 1, "second": 1, "seconds": 1,
]

private let roles: [String: (SegmentRole, String)] = [
    "work": (.work, "Work"), "focus": (.work, "Focus"), "on": (.work, "Work"),
    "rest": (.rest, "Rest"), "break": (.rest, "Break"), "off": (.rest, "Rest"), "pause": (.rest, "Rest"),
    "prepare": (.prepare, "Prepare"), "prep": (.prepare, "Prepare"),
    "warmup": (.prepare, "Warm-up"), "warm-up": (.prepare, "Warm-up"),
    "cooldown": (.coolDown, "Cool-down"), "cool-down": (.coolDown, "Cool-down"),
]

private let repeatWords: Set<String> = ["round", "rounds", "set", "sets", "time", "times", "rep", "reps"]
private let fillers: Set<String> = ["a", "an", "the", "timer", "for", "in", "of", "set", "start", "and"]

private struct Parser {
    let characters: [Character]
    var tokens: [Token] = []
    var index = 0

    init(_ text: String) {
        characters = Array(text)
        tokenize()
    }

    private mutating func tokenize() {
        var i = 0
        let count = characters.count
        func isDigit(_ c: Character) -> Bool { c.isASCII && c.isNumber }
        while i < count {
            let c = characters[i]
            let start = i
            if c.isWhitespace || c == "," {
                i += 1
            } else if c == "/" {
                i += 1
                tokens.append(Token(kind: .slash, text: "/", range: start..<i))
            } else if c == "+" {
                i += 1
                tokens.append(Token(kind: .then, text: "+", range: start..<i))
            } else if c == "×" || c == "*" {
                i += 1
                tokens.append(Token(kind: .word, text: "x", range: start..<i))
            } else if isDigit(c) {
                var kind = Token.Kind.number
                while i < count {
                    if isDigit(characters[i]) {
                        i += 1
                    } else if characters[i] == ":" || characters[i] == ".", i + 1 < count, isDigit(characters[i + 1]) {
                        if characters[i] == ":" { kind = .clock }
                        i += 1
                    } else {
                        break
                    }
                }
                tokens.append(Token(kind: kind, text: String(characters[start..<i]), range: start..<i))
            } else {
                while i < count {
                    let d = characters[i]
                    if d.isWhitespace || isDigit(d) || ",/+×*".contains(d) { break }
                    i += 1
                }
                var word = String(characters[start..<i]).lowercased()
                while word.hasSuffix(".") || word.hasSuffix("!") { word.removeLast() }
                if word == "a.m" { word = "am" }
                if word == "p.m" { word = "pm" }
                if word.isEmpty { continue }
                let kind: Token.Kind = word == "then" ? .then : .word
                if (word == "up" && tokens.last?.text == "warm") || (word == "down" && tokens.last?.text == "cool") {
                    let first = tokens.removeLast()
                    tokens.append(Token(kind: .word, text: "\(first.text)-\(word)", range: first.range.lowerBound..<i))
                } else {
                    tokens.append(Token(kind: kind, text: word, range: start..<i))
                }
            }
        }
    }

    private func token(_ offset: Int = 0) -> Token? {
        let i = index + offset
        return tokens.indices.contains(i) ? tokens[i] : nil
    }

    private func fail(_ message: String.LocalizationValue, _ range: Range<Int>) -> TimerTextError {
        TimerTextError(message: String(localized: message), range: range)
    }

    private func startsTime(at i: Int) -> Bool {
        let t = tokens[i]
        let next = tokens.indices.contains(i + 1) ? tokens[i + 1] : nil
        let nextIsTime = next?.kind == .number || next?.kind == .clock
        switch t.kind {
        case .number, .clock, .slash, .then: return true
        case .word:
            if t.text == "stopwatch" || roles[t.text] != nil { return true }
            return (t.text == "at" || t.text == "alarm" || t.text == "x") && nextIsTime
        }
    }

    /// The original spelling of a run of words, without filler words at either end.
    private func name(_ words: ArraySlice<Token>) -> String? {
        var words = words
        while let first = words.first, fillers.contains(first.text) { words = words.dropFirst() }
        while let last = words.last, fillers.contains(last.text) { words = words.dropLast() }
        guard let first = words.first, let last = words.last else { return nil }
        let name = String(characters[first.range.lowerBound..<last.range.upperBound])
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    mutating func run() throws -> ParsedTimer {
        let all = 0..<characters.count
        guard !tokens.isEmpty else { throw fail("Type a time, like “9 min”", all) }
        var start = 0
        while start < tokens.count, !startsTime(at: start) { start += 1 }
        guard start < tokens.count else {
            throw fail("No time found", tokens[0].range.lowerBound..<tokens[tokens.count - 1].range.upperBound)
        }
        let leading = name(tokens[..<start])
        index = start

        if token()?.text == "stopwatch" {
            index += 1
            return ParsedTimer(name: try trailingName(after: leading), kind: .stopwatch)
        }
        if token()?.text == "at" || token()?.text == "alarm" {
            index += 1
            if token()?.text == "at" { index += 1 }
            let time = try clockTime()
            return ParsedTimer(name: try trailingName(after: leading), kind: .alarm(time))
        }

        var groups = [Group()]
        var pendingRole: Token?
        var trailing: String?

        func closeGroup() {
            if !groups[groups.count - 1].items.isEmpty { groups.append(Group()) }
        }

        while let t = token() {
            switch t.kind {
            case .number, .clock:
                if let count = try prefixCount() {
                    // "45s 4 rounds": a count with nothing after it repeats what came before.
                    let g = groups.count - 1
                    let suffix = !groups[g].items.isEmpty && groups[g].repeats == nil
                        && (token() == nil || token()?.kind == .then)
                    if !suffix { closeGroup() }
                    let target = groups.count - 1
                    if groups[target].repeats != nil { throw fail("Two repeat counts in a row", count.range) }
                    groups[target].repeats = count.value
                    groups[target].repeatRange = count.range
                    if suffix { groups.append(Group()) }
                    continue
                }
                var items = try durations()
                if let role = pendingRole, let named = roles[role.text] {
                    items[0].role = named.0
                    items[0].name = named.1
                    pendingRole = nil
                }
                groups[groups.count - 1].items += items
            case .then:
                if groups[groups.count - 1].items.isEmpty, groups.count == 1 {
                    throw fail("Nothing before “\(t.text)”", t.range)
                }
                if token(1) == nil { throw fail("Nothing after “\(t.text)”", t.range) }
                closeGroup()
                index += 1
            case .slash:
                throw fail("“/” goes between two times, like 25/5", t.range)
            case .word:
                if t.text == "x" {
                    guard let number = token(1), number.kind == .number else {
                        throw fail("Put a repeat count next to “x”", t.range)
                    }
                    let range = t.range.lowerBound..<number.range.upperBound
                    let value = try repeatCount(number.text, range)
                    if groups[groups.count - 1].repeats != nil {
                        throw fail("This part already has a repeat count", range)
                    }
                    let suffix = !groups[groups.count - 1].items.isEmpty
                    groups[groups.count - 1].repeats = value
                    groups[groups.count - 1].repeatRange = range
                    index += 2
                    if suffix { groups.append(Group()) }
                } else if let named = roles[t.text] {
                    let g = groups.count - 1
                    if pendingRole == nil, let last = groups[g].items.indices.last, groups[g].items[last].role == nil {
                        groups[g].items[last].role = named.0
                        groups[g].items[last].name = named.1
                    } else if pendingRole == nil {
                        pendingRole = t
                    } else {
                        throw fail("Expected a time after “\(pendingRole?.text ?? "")”", t.range)
                    }
                    index += 1
                } else if t.text == "and" {
                    index += 1
                } else {
                    trailing = try trailingName(after: leading)
                }
            }
        }

        if let role = pendingRole { throw fail("Expected a time for “\(role.text)”", role.range) }
        if groups.count > 1, let last = groups.last, last.items.isEmpty {
            if last.repeats != nil { throw fail("Nothing to repeat", last.repeatRange) }
            groups.removeLast()
        }
        for group in groups where group.items.isEmpty {
            throw fail(group.repeats == nil ? "No time found" : "Nothing to repeat",
                       group.repeats == nil ? all : group.repeatRange)
        }
        return try build(groups, name: leading ?? trailing, range: all)
    }

    /// Consumes everything left as the name; only allowed when no name came first.
    private mutating func trailingName(after leading: String?) throws -> String? {
        guard let first = token() else { return leading }
        let rest = tokens[index...]
        let range = first.range.lowerBound..<tokens[tokens.count - 1].range.upperBound
        guard leading == nil, rest.allSatisfy({ $0.kind == .word && roles[$0.text] == nil && $0.text != "x" }) else {
            throw fail("Didn’t understand “\(String(characters[first.range]))”", first.range.lowerBound..<range.upperBound)
        }
        index = tokens.count
        return name(rest)
    }

    private mutating func clockTime() throws -> ClockTime {
        guard let t = token(), t.kind == .number || t.kind == .clock else {
            throw fail("Expected a time of day, like 17:30", token()?.range ?? 0..<characters.count)
        }
        index += 1
        let parts = t.text.split(separator: ":").map { Int($0) }
        var range = t.range
        guard parts.count <= 2, var hour = parts[0] else { throw fail("Not a time of day", range) }
        let minute: Int? = parts.count == 2 ? parts[1] : 0
        if let suffix = token(), suffix.text == "am" || suffix.text == "pm" {
            index += 1
            range = range.lowerBound..<suffix.range.upperBound
            guard (1...12).contains(hour) else { throw fail("Use an hour from 1 to 12 with am or pm", range) }
            hour = hour % 12 + (suffix.text == "pm" ? 12 : 0)
        }
        guard let minute, (0..<24).contains(hour), (0..<60).contains(minute) else {
            throw fail("Not a time of day", range)
        }
        return ClockTime(hour: hour, minute: minute)
    }

    private func repeatCount(_ text: String, _ range: Range<Int>) throws -> Int {
        guard let value = Int(text), (1...TimerTextParser.maxRepeats).contains(value) else {
            throw fail("Repeat between 1 and \(TimerTextParser.maxRepeats) times", range)
        }
        return value
    }

    /// "3x", "3 rounds of". Returns nil when the number is not a count.
    private mutating func prefixCount() throws -> (value: Int, range: Range<Int>)? {
        guard let number = token(), number.kind == .number, let marker = token(1),
              marker.text == "x" || repeatWords.contains(marker.text) else { return nil }
        let range = number.range.lowerBound..<marker.range.upperBound
        let value = try repeatCount(number.text, range)
        index += 2
        if token()?.text == "of" { index += 1 }
        return (value, range)
    }

    private func isCount(at offset: Int) -> Bool {
        guard let marker = token(offset + 1) else { return false }
        return marker.text == "x" || repeatWords.contains(marker.text)
    }

    /// One duration, or the two of an "a/b" pair.
    private mutating func durations() throws -> [Item] {
        let first = try duration()
        guard token()?.kind == .slash else {
            let seconds = try checked(first.value * Double(first.unit ?? 60), first.range)
            // A bare number is only clear at the end or before a keyword.
            if first.unit == nil, let next = token(), next.kind != .then, next.text != "x", roles[next.text] == nil {
                if next.kind == .word {
                    throw fail("“\(next.text)” is not a unit; use h, min or s", next.range)
                }
                throw fail("Add a unit: h, min or s", first.range)
            }
            return [Item(seconds: seconds)]
        }
        let slash = tokens[index]
        index += 1
        guard let t = token(), t.kind == .number || t.kind == .clock else {
            throw fail("Expected a time after “/”", slash.range)
        }
        let second = try duration()
        let a = try checked(first.value * Double(first.unit ?? second.unit ?? 60), first.range)
        let b = try checked(second.value * Double(second.unit ?? first.unit ?? 60), second.range)
        return [Item(seconds: a, role: .work, name: "Work"), Item(seconds: b, role: .rest, name: "Rest")]
    }

    private func checked(_ seconds: TimeInterval, _ range: Range<Int>) throws -> TimeInterval {
        guard seconds >= 1 else { throw fail("A time must be at least 1 second", range) }
        guard seconds <= TimerTextParser.maxDuration else { throw fail("The longest time is 99 hours", range) }
        return seconds.rounded()
    }

    /// `value * unit`; a nil unit means the number had none ("9", "25/5").
    private mutating func duration() throws -> (value: Double, unit: Int?, range: Range<Int>) {
        let t = tokens[index]
        index += 1
        if t.kind == .clock {
            let parts = t.text.split(separator: ":").map { Int($0) }
            let numbers = parts.compactMap { $0 }
            guard numbers.count == parts.count, (2...3).contains(numbers.count),
                  numbers.dropFirst().allSatisfy({ $0 < 60 }) else {
                throw fail("Not a time; use m:ss or h:mm:ss", t.range)
            }
            let total = numbers.reduce(0.0) { $0 * 60 + Double($1) }
            return (total, 1, t.range)
        }
        guard let value = Double(t.text) else { throw fail("Not a number", t.range) }
        guard let word = token(), var unit = units[word.text] else { return (value, nil, t.range) }
        index += 1
        var total = value * Double(unit)
        var range = t.range.lowerBound..<word.range.upperBound
        // "1h 20m 30s", "1h20", "5m30", "1 min and 30 s".
        while unit > 1 {
            let skip = token()?.text == "and" ? 1 : 0
            guard let number = token(skip), number.kind == .number, let part = Double(number.text),
                  !isCount(at: skip), token(skip + 1)?.kind != .slash else { break }
            if let next = token(skip + 1), let smaller = units[next.text] {
                guard smaller < unit else { break }
                unit = smaller
                range = range.lowerBound..<next.range.upperBound
                index += skip + 2
            } else {
                let followed = token(skip + 1)
                guard skip == 0, part < 60,
                      followed == nil || followed?.kind == .then || followed?.text == "x" || roles[followed?.text ?? ""] != nil
                else { break }
                unit /= 60
                range = range.lowerBound..<number.range.upperBound
                index += 1
            }
            total += part * Double(unit)
        }
        return (total, 1, range)
    }

    private func build(_ groups: [Group], name: String?, range: Range<Int>) throws -> ParsedTimer {
        if groups.count == 1, groups[0].items.count == 1, groups[0].repeats == nil {
            let item = groups[0].items[0]
            return ParsedTimer(name: name ?? item.name, kind: .countdown(item.seconds))
        }
        var nodes: [ProgramNode] = []
        var total: TimeInterval = 0
        var segments = 0
        var hadRest = false
        for group in groups {
            // "25/5 x4 then 15": a lone unlabeled time after work and rest is a break.
            let fallback: SegmentRole = hadRest && group.items.count == 1 && group.repeats == nil ? .rest : .work
            let children = group.items.map { item in
                ProgramNode.segment(Segment(name: item.name, role: item.role ?? fallback, duration: item.seconds))
            }
            hadRest = hadRest || group.items.contains { $0.role == .rest }
            let repeats = group.repeats ?? 1
            segments += children.count * repeats
            total += group.items.reduce(0) { $0 + $1.seconds } * Double(repeats)
            if repeats > 1 {
                nodes.append(.block(ProgramBlock(name: "Rounds", repeats: repeats, children: children)))
            } else {
                nodes += children
            }
        }
        guard segments <= TimerTextParser.maxSegments else { throw fail("Too many intervals", range) }
        guard total <= TimerTextParser.maxDuration else { throw fail("The longest timer is 99 hours", range) }
        return ParsedTimer(name: name, kind: .program(Program(nodes: nodes)))
    }
}
