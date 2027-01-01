// Opens a store with the current model: `OpenNewStore <store path> readonly|writable`.
// Exit status: 0 read everything, 1 the store did not open, 2 opened but a fetch failed.
import Foundation
import SwiftData
import TimerKit

func fail(_ message: String, status: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(status)
}

let arguments = CommandLine.arguments
guard arguments.count == 3, ["readonly", "writable"].contains(arguments[2]) else {
    fail("usage: OpenNewStore <store path> readonly|writable", status: 64)
}

let schema = Schema(TimersSchema.models)
let configuration = ModelConfiguration(schema: schema, url: URL(filePath: arguments[1]),
                                       allowsSave: arguments[2] == "writable")
let container: ModelContainer
do {
    container = try ModelContainer(for: schema, configurations: [configuration])
} catch {
    fail("open failed: \(error)", status: 1)
}

do {
    let context = ModelContext(container)
    let boards = try context.fetch(FetchDescriptor<TimerBoard>())
    let timers = try context.fetch(FetchDescriptor<TimerItem>()).sorted { $0.name < $1.name }
    let logs = try context.fetch(FetchDescriptor<LogEntry>())
    let runs = try context.fetch(FetchDescriptor<RunRecord>())
    print("counts boards=\(boards.count) timers=\(timers.count) logs=\(logs.count) runs=\(runs.count)")
    for item in timers {
        print("timer \(item.name) readable=\(item.isReadable) run=\(item.run != nil)")
    }
} catch {
    fail("fetch failed: \(error)", status: 2)
}
