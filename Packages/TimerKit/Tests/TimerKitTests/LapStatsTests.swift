import Foundation
import Testing
@testable import TimerKit

private func laps(_ splits: [TimeInterval]) -> [Lap] {
    var elapsed: TimeInterval = 0
    return splits.enumerated().map { offset, split in
        elapsed += split
        return Lap(index: offset + 1, elapsed: elapsed, split: split, date: at(elapsed))
    }
}

private func stats(_ splits: [TimeInterval]) -> LapStats { LapStats(laps: laps(splits)) }

private func stopwatch(lapsAt times: [TimeInterval]) -> TimerRun {
    var run = TimerRun(definition: TimerDefinition(name: "SW", kind: .stopwatch, countIn: .off),
                       defaultCountIn: .off, startedAt: t0)
    for time in times { run.lap(at: at(time)) }
    return run
}

@Suite struct LapStatsTests {
    @Test func summaryOfKnownSplits() throws {
        let s = stats([10, 16, 12, 14])
        #expect(s.count == 4)
        #expect(s.best?.index == 1)
        #expect(s.slowest?.index == 2)
        #expect(s.mean == 13)
        #expect(s.median == 13)
        let deviation = try #require(s.standardDeviation)
        #expect(abs(deviation - 5.0.squareRoot()) < 1e-9)
        let consistency = try #require(s.consistency)
        #expect(abs(consistency - (1 - 5.0.squareRoot() / 13)) < 1e-9)
    }

    @Test func oddMedianAndTooFewForSpread() {
        #expect(stats([30, 10, 20]).median == 20)
        let one = stats([10])
        #expect(one.consistency == nil)
        #expect(one.standardDeviation == nil)
        #expect(stats([]).best == nil)
        #expect(stats([]).mean == nil)
    }

    @Test func tiedLapsShareRanks() {
        let s = stats([10, 12, 10.0002, 15, 15])
        #expect((1...5).map { s.rank(of: $0) } == [.best, LapStats.Rank.none, .best, .slowest, .slowest])
    }

    @Test func noRanksWithFewLapsOrEqualSplits() {
        #expect(stats([10, 20]).rank(of: 1) == LapStats.Rank.none)
        #expect(stats([10, 20]).rank(of: 2) == LapStats.Rank.none)
        #expect(stats([10, 10, 10]).rank(of: 1) == LapStats.Rank.none)
    }

    @Test func unfinishedLapIsExcludedUnlessRequested() {
        let finished = laps([10, 12, 14])
        let excluded = LapStats(laps: finished, currentElapsed: 37)
        #expect(excluded.entries.count == 4)
        #expect(excluded.count == 3)
        #expect(excluded.current?.split == 1)
        #expect(excluded.best?.index == 1)

        let included = LapStats(laps: finished, currentElapsed: 37, countUnfinished: true)
        #expect(included.count == 4)
        #expect(included.best?.index == 4)
        #expect(included.rank(of: 4) == LapStats.Rank.none)

        #expect(LapStats(laps: finished, currentElapsed: 36).current == nil)
    }

    @Test func trendComparesHalves() {
        #expect(stats([10, 12, 14, 16]).trend == .slower(4))
        #expect(stats([16, 14, 12, 10]).trend == .faster(4))
        #expect(stats([10, 10, 10.05, 10.05]).trend == .steady)
        #expect(stats([10, 10, 99, 12, 12]).trend == .slower(2))
        #expect(stats([10, 12, 14]).trend == nil)
    }

    @Test func differencesToReferences() {
        let s = stats([12, 10, 17])
        #expect(s.difference(of: 3, to: .best) == 7)
        #expect(s.difference(of: 3, to: .previous) == 7)
        #expect(s.difference(of: 2, to: .previous) == -2)
        #expect(s.difference(of: 1, to: .previous) == nil)
        #expect(s.difference(of: 3, to: .average) == 4)
        #expect(s.difference(of: 3, to: .lap(1)) == 5)
        #expect(s.difference(of: 3, to: .lap(9)) == nil)
        #expect(s.reference(.previous) == nil)
    }

    @Test func deletingALapMergesItIntoTheNext() {
        var run = stopwatch(lapsAt: [10, 22, 36])
        run.deleteLap(index: 1)
        #expect(run.laps.map(\.index) == [1, 2])
        #expect(run.laps.map(\.split) == [22, 14])
        #expect(run.laps.map(\.elapsed) == [22, 36])
    }

    @Test func deletingTheLastLapReturnsItsTimeToTheCurrentOne() {
        var run = stopwatch(lapsAt: [10, 22])
        run.deleteLap(index: 2)
        #expect(run.laps.map(\.split) == [10])
        #expect(LapStats(laps: run.laps, currentElapsed: 30).current?.split == 20)
    }

    @Test func undoRemovesTheLapAndItsEvent() {
        var run = stopwatch(lapsAt: [10, 22])
        #expect(run.undoLastLap()?.index == 2)
        #expect(run.laps.map(\.index) == [1])
        #expect(run.events.filter { $0.kind == .lap }.map(\.elapsed) == [10])
        run.removeLoggedEvents()
        #expect(run.undoLastLap()?.index == 1)
        #expect(run.laps.isEmpty)
        #expect(run.undoLastLap() == nil)
    }

    @Test func blankLabelsClear() {
        var run = stopwatch(lapsAt: [10])
        run.setLapLabel(index: 1, name: " Warm up ", note: "easy")
        #expect(run.laps[0].name == "Warm up")
        #expect(run.laps[0].note == "easy")
        run.setLapLabel(index: 1, name: "  \n", note: nil)
        #expect(run.laps[0].name == nil)
        #expect(run.laps[0].note == nil)
    }

    @Test func lapsRebuiltFromUnorderedDuplicatedEvents() {
        let events = stopwatch(lapsAt: [10, 22, 36]).events
        let rebuilt = LapStats.laps(from: (events + events).reversed())
        #expect(rebuilt.map(\.index) == [1, 2, 3])
        #expect(rebuilt.map(\.elapsed) == [10, 22, 36])
        #expect(rebuilt.map(\.split) == [10, 12, 14])
    }

    @Test func lapsSavedWithoutLabelsDecode() throws {
        let json = Data(#"{"index":1,"elapsed":5,"split":5,"date":0}"#.utf8)
        let lap = try JSONDecoder().decode(Lap.self, from: json)
        #expect(lap.split == 5)
        #expect(lap.name == nil)
        #expect(lap.note == nil)
    }

    @Test func csvHasHeaderAndNeutralisesFormulas() {
        var list = laps([10, 12])
        list[0].name = "=SUM(A1)"
        list[1].note = "a,b"
        let csv = LogExporter.lapsCSV(LapStats(laps: list), timerName: "@run")
        let lines = csv.components(separatedBy: "\r\n")
        #expect(lines[0] == "Lap,Name,Split,Total,Difference to best,Note")
        #expect(lines[1] == "1,'=SUM(A1),10.00,10.00,0.00,")
        #expect(lines[2] == "2,,12.00,22.00,2.00,\"a,b\"")
        #expect(lines.contains("Timer,'@run"))
        #expect(lines.contains("Mean,11.00"))
    }
}
