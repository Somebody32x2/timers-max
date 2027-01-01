import Foundation
import Testing
@testable import TimerKit

@Suite struct ExportTests {
    func sampleEvents() -> [RunLogEvent] {
        var def = countdown(60)
        def.name = "Tea, \"green\""
        var run = TimerRun(definition: def, defaultCountIn: .off, startedAt: t0)
        run.pause(at: at(10))
        run.resume(at: at(20))
        run.stop(at: at(100))
        return run.events
    }

    @Test func csvFormat() {
        let csv = LogExporter.csv(sampleEvents())
        let lines = csv.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        #expect(lines.first == LogExporter.csvHeader)
        #expect(lines.count == 1 + 6)
        #expect(lines[1].hasPrefix("2026-"))
        #expect(lines[1].contains(",\"Tea, \"\"green\"\"\",start,0.0,,,"))
        #expect(lines.last?.contains(",stop,90.0,30.0,,") == true)
    }

    @Test func jsonRoundTrip() throws {
        let events = sampleEvents()
        let data = try LogExporter.json(events, exportedAt: t0)
        let file = try LogExporter.decodeJSON(data)
        #expect(file.format == "timers.history")
        #expect(file.version == 1)
        #expect(file.events == events)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"kind\" : \"pause\""))
    }

    @Test func definitionsImportExport() throws {
        let presets = Presets.all
        let data = try DefinitionCodec.encode(presets)
        let imported = try DefinitionCodec.decode(data)
        #expect(imported.count == presets.count)
        #expect(imported.map(\.name) == presets.map(\.name))
        #expect(Set(imported.map(\.id)).isDisjoint(with: Set(presets.map(\.id))))
        let same = try DefinitionCodec.decode(data, freshIDs: false)
        #expect(same == presets)
    }

    @Test func definitionsImportRejectsOtherFiles() throws {
        let history = try LogExporter.json([])
        #expect(throws: (any Error).self) { try DefinitionCodec.decode(history) }
        let future = Data(#"{"format":"timers.definitions","version":99,"timers":[]}"#.utf8)
        #expect(throws: DefinitionCodec.ImportError.unsupportedVersion(99)) { try DefinitionCodec.decode(future) }
    }
}

@Suite struct StatsTests {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    func summary(day: Int, active: TimeInterval, overtime: TimeInterval = 0, completed: Bool = true) -> RunSummary {
        let start = cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 9))!
        return RunSummary(id: UUID(), timerID: UUID(), timerName: "T", startedAt: start, endedAt: start.addingTimeInterval(active),
                          activeDuration: active, overtime: overtime, completed: completed)
    }

    @Test func totalsAveragesStreaks() {
        let runs = [
            summary(day: 1, active: 600), summary(day: 2, active: 300), summary(day: 3, active: 900, overtime: 45),
            summary(day: 5, active: 100), summary(day: 6, active: 200), summary(day: 6, active: 50, completed: false),
        ]
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 12))!
        let stats = TimerStats.compute(runs, now: now, calendar: cal)
        #expect(stats.runCount == 6)
        #expect(stats.completedCount == 5)
        #expect(stats.totalActive == 2150)
        #expect(abs(stats.averageActive - 2150.0 / 6) < 0.001)
        #expect(stats.longestOvertime == 45)
        #expect(stats.longestStreak == 3)
        #expect(stats.currentStreak == 2)
        #expect(stats.days.count == 5)
        #expect(stats.days.last?.runs == 2)
    }

    @Test func brokenStreakIsZero() {
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 20))!
        #expect(TimerStats.compute([summary(day: 1, active: 1)], now: now, calendar: cal).currentStreak == 0)
    }

    @Test func timeFormats() {
        #expect(TimeFormat.clock(0) == "00:00")
        #expect(TimeFormat.clock(3723) == "1:02:03")
        #expect(TimeFormat.overtime(133) == "+02:13")
        #expect(TimeFormat.spoken(90, locale: Locale(identifier: "en_US")) == "1 minute, 30 seconds")
        #expect(TimeFormat.short(5400, locale: Locale(identifier: "en_US")) == "1h 30m")
    }
}

@Suite struct QuickAddTests {
    @Test func normalizesAndLabels() {
        #expect(QuickAdd.normalized([60, 1, -5, 60, 300, 10, 3600]) == [1, 10, 60, 300])
        #expect(QuickAdd.label(1) == "+1s")
        #expect(QuickAdd.label(90) == "+1m 30s")
        #expect(QuickAdd.label(3600) == "+1h")
    }

    @Test func oldDefinitionsDecodeWithoutQuickAdd() throws {
        var def = countdown(60)
        def.quickAdd = [1, 5]
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(def)) as! [String: Any]
        #expect((json["quickAdd"] as? [Double]) == [1, 5])
        json.removeValue(forKey: "quickAdd")
        let old = try JSONDecoder().decode(TimerDefinition.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.quickAdd == nil)
    }

    @Test func addOneSecond() {
        var run = TimerRun(definition: countdown(10), defaultCountIn: .off, startedAt: t0)
        run.addTime(1, at: at(5))
        #expect(run.snapshot(at: at(5)).remaining == 6)
    }
}

@Suite struct StartTimeQuickAddTests {
    @Test func adjustsCountdownWithinRange() {
        var def = countdown(60)
        #expect(def.canAdjustStartTime)
        var changed = def.adjustStartTime(by: 300)
        #expect(changed)
        #expect(def.kind == .countdown(360))
        changed = def.adjustStartTime(by: -1000)
        #expect(changed)
        #expect(def.kind == .countdown(1))
        changed = def.adjustStartTime(by: -10)   // already at the 1 s floor
        #expect(!changed)
        changed = def.adjustStartTime(by: 10_000 * 3600)
        #expect(changed)
        #expect(def.kind == .countdown(9999 * 3600))
    }

    @Test func otherKindsAreUnchanged() {
        var watch = TimerDefinition(name: "W", kind: .stopwatch)
        #expect(!watch.canAdjustStartTime)
        let changed = watch.adjustStartTime(by: 60)
        #expect(!changed)
        #expect(watch.kind == .stopwatch)
    }

    @Test func startQuickAddRoundTripsAndOldDataDecodes() throws {
        var def = countdown(60)
        def.startQuickAdd = [30, 1]
        let decoded = try JSONDecoder().decode(TimerDefinition.self, from: JSONEncoder().encode(def))
        #expect(decoded.startQuickAdd == [30, 1])
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(def)) as! [String: Any]
        json.removeValue(forKey: "startQuickAdd")
        let old = try JSONDecoder().decode(TimerDefinition.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.startQuickAdd == nil)
        #expect(QuickAdd.minusLabel(60) == "\u{2212}1m")
    }
}
