// Writes a store with the released build's model: `MakeOldStore <store path>`.
// Prints what OpenNewStore must print for the same store.
import Foundation
import SwiftData
import TimerKit

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: MakeOldStore <store path>\n".utf8))
    exit(64)
}
let path = CommandLine.arguments[1]
for suffix in ["", "-wal", "-shm"] where FileManager.default.fileExists(atPath: path + suffix) {
    try FileManager.default.removeItem(atPath: path + suffix)
}

let schema = Schema(TimersSchema.models)
let configuration = ModelConfiguration(schema: schema, url: URL(filePath: path), allowsSave: true)
let container = try ModelContainer(for: schema, configurations: [configuration])
let context = ModelContext(container)

let kitchen = TimerBoard(name: "Kitchen", symbol: "fork.knife", sortIndex: 0)
let gym = TimerBoard(name: "Gym", symbol: "figure.run", sortIndex: 1)
context.insert(kitchen)
context.insert(gym)

let eggs = TimerDefinition(name: "Eggs", colorHex: "#F5B700", kind: .countdown(420),
                           alerts: AlertConfig(halfway: true, remainingMarks: [60]), quickAdd: [30, 60])
let run = TimerDefinition(name: "Run", symbol: "figure.run", kind: .stopwatch)
let wake = TimerDefinition(name: "Wake up", notes: "Weekdays", kind: .alarm(ClockTime(hour: 7, minute: 30)))
let intervals = TimerDefinition(name: "Intervals", sound: "bell", kind: .program(Program(nodes: [
    .segment(Segment(role: .prepare, duration: 10)),
    .block(ProgramBlock(repeats: 3, children: [
        .segment(Segment(role: .work, duration: 40)),
        .segment(Segment(role: .rest, duration: 20)),
    ])),
], rounds: 2)), countIn: CountIn(seconds: 5), overcount: false)
let tea = TimerDefinition(name: "Tea", kind: .countdown(180), repeatMode: .times(2))

let items = [
    TimerItem(definition: eggs, board: kitchen, sortIndex: 0),
    TimerItem(definition: run, board: gym, sortIndex: 0),
    TimerItem(definition: wake, board: nil, sortIndex: 0),
    TimerItem(definition: intervals, board: gym, sortIndex: 1),
    TimerItem(definition: tea, board: kitchen, sortIndex: 1),
]
items.forEach { context.insert($0) }
items[4].isArchived = true

let now = Date.now
let running = TimerRun(definition: eggs, defaultCountIn: .off, startedAt: now.addingTimeInterval(-90))
items[0].run = running
items[0].persistedEventCount = running.events.count

let history: [(kind: RunLogEvent.Kind, definition: TimerDefinition, age: TimeInterval, elapsed: TimeInterval)] = [
    (.start, tea, 7200, 0),
    (.finish, tea, 7020, 180),
    (.start, run, 5000, 0),
    (.lap, run, 4700, 300),
    (.stop, run, 4400, 600),
    (.start, intervals, 3000, 0),
]
var runID = UUID()
for entry in history {
    if entry.kind == .start { runID = UUID() }
    context.insert(LogEntry(RunLogEvent(
        runID: runID, timerID: entry.definition.id, timerName: entry.definition.name, kind: entry.kind,
        date: now.addingTimeInterval(-entry.age), elapsed: entry.elapsed)))
}

for (definition, duration, completed) in [(tea, 180.0, true), (run, 600.0, true), (intervals, 95.0, false)] {
    let summary = RunSummary(id: UUID(), timerID: definition.id, timerName: definition.name,
                             startedAt: now.addingTimeInterval(-duration - 1000), endedAt: now.addingTimeInterval(-1000),
                             activeDuration: duration, overtime: 0, completed: completed)
    context.insert(RunRecord(summary, colorHex: definition.colorHex, symbol: definition.symbol))
}
try context.save()

let boards = try context.fetchCount(FetchDescriptor<TimerBoard>())
let timers = try context.fetch(FetchDescriptor<TimerItem>()).sorted { $0.name < $1.name }
let logs = try context.fetchCount(FetchDescriptor<LogEntry>())
let runs = try context.fetchCount(FetchDescriptor<RunRecord>())
print("counts boards=\(boards) timers=\(timers.count) logs=\(logs) runs=\(runs)")
for item in timers {
    let readable = (try? JSONDecoder().decode(TimerDefinition.self, from: item.definitionData)) != nil
    print("timer \(item.name) readable=\(readable) run=\(item.run != nil)")
}
