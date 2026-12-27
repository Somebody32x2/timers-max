import Foundation
import SwiftData
import TimerKit

extension TimerService {
    // MARK: Publishing

    /// Readable, non-archived timers in board order, and the defaults the watch follows.
    func syncLibrary() -> SyncLibrary {
        let timers = allItems()
            .sorted {
                ($0.board?.sortIndex ?? .max, $0.sortIndex, $0.createdAt)
                    < ($1.board?.sortIndex ?? .max, $1.sortIndex, $1.createdAt)
            }
            .compactMap { try? $0.decodedDefinition() }
        return SyncLibrary(timers: timers, defaultCountIn: settings.defaultCountIn, quickAdd: settings.quickAddAmounts,
                           hapticsEnabled: settings.hapticsEnabled, ringDefault: settings.ringDefault,
                           timerFont: settings.timerFont?.rawValue)
    }

    /// Everything this device owns now. Only the phone sends a library.
    func syncSnapshot(device: SyncDevice, store: SyncStore, now: Date = .now) -> SyncSnapshot {
        let owned = ((try? startedItems()) ?? []).compactMap(\.run)
        var refused: [SyncClaim] = []
        if let peer = store.mirror.snapshot {
            switch device {
            case .phone:
                refused = SyncRules.phoneRefusals(claims: peer.claimed, owned: owned, watchRuns: Set(peer.runs.map(\.id)),
                                                  ownFollowers: store.ownFollowers)
            case .watch:
                // Those that hold were released on arrival.
                let ids = Set(owned.map(\.id))
                refused = peer.endedByUser.filter { ids.contains($0.runID) }
            }
        }
        return SyncSnapshot(device: device, installID: store.installID, sequence: store.nextSequence(), sentAt: now,
                            runs: owned.filter { !$0.isEnded }, claimed: store.claims, endedByUser: store.stops,
                            refused: refused, library: device == .phone ? syncLibrary() : nil)
    }

    /// Ids of the runs `run`'s chain may still start on this device, in order. Known beforehand,
    /// as each derives from the run before it, and the same on both devices.
    func chainedRunIDs(of run: TimerRun) -> [UUID] {
        guard run.chainFired != true else { return [] }
        var ids: [UUID] = []
        var source = run
        while let nextID = source.definition.chain?.nextID {
            let depth = (source.chainDepth ?? 0) + 1
            // As `fireChain`, which leaves a running timer alone; `run`'s own is free again by then.
            guard depth <= TimerChain.maxHops, let next = self.item(id: nextID), next.isReadable, !next.isArchived,
                  !next.isActive || nextID == run.definition.id else { break }
            var follower = TimerRun(id: source.chainedRunID, definition: next.definition,
                                    defaultCountIn: settings.defaultCountIn, startedAt: source.clock.startedAt)
            follower.chainDepth = depth
            ids.append(follower.id)
            source = follower
        }
        return ids
    }

    // MARK: Changing owner

    /// Gives up the runs, active or ended (an ended one may still be ringing), without
    /// logging a stop or firing a chain: the other device carries them on. `forgettingAfter`:
    /// from when on that device's version of a run is the true one, so its history here goes.
    ///
    /// Waiting members of a finish-together group keep their planned start: the member they
    /// were planned with still ends when it did, only elsewhere. The group ends with it, or the
    /// next change to a member would plan the rest without it and start them early.
    func releaseRuns(_ ids: Set<UUID>, forgettingAfter dates: [UUID: Date] = [:]) {
        guard !ids.isEmpty else { return }
        var released: [TimerItem] = []
        var groups: Set<UUID> = []
        for item in (try? startedItems()) ?? [] {
            guard let run = item.run, ids.contains(run.id) else { continue }
            if let group = run.finishGroup { groups.insert(group) }
            if let date = dates[run.id] { deleteHistory(of: run.id, after: date) }
            // Cleared before the side effects run, or they would schedule the alarm again.
            item.run = nil
            item.persistedEventCount = 0
            released.append(item)
        }
        guard !released.isEmpty else { return }
        save()
        announce(released, .reset)
        reloadWidgets()
        for group in groups { dissolve(group) }
    }

    /// Lets every member go on by itself. While another paused member still holds some, the group
    /// stays: they would not be resumed with it otherwise.
    private func dissolve(_ group: UUID, at date: Date = .now) {
        let members = activeItems().filter { $0.run?.finishGroup == group }
        let before = members.compactMap(\.run)
        var runs = before
        FinishTogether.resumeHeld(&runs, at: date)
        if !runs.contains(where: { $0.isHeld == true }) { runs = runs.map { $0.detachedFromGroup() } }
        for (index, item) in members.enumerated() where runs[index] != before[index] { replan(runs[index], for: item) }
    }

    /// The caller saves.
    private func deleteHistory(of runID: UUID, after date: Date) {
        let entries = FetchDescriptor<LogEntry>(predicate: #Predicate { $0.runID == runID && $0.date > date })
        for entry in (try? context.fetch(entries)) ?? [] { context.delete(entry) }
        let records = FetchDescriptor<RunRecord>(predicate: #Predicate { $0.id == runID && $0.endedAt > date })
        for record in (try? context.fetch(records)) ?? [] { context.delete(record) }
    }

    /// Watch: continues a phone run here. False if the timer already runs here.
    @discardableResult
    func takeOver(_ run: TimerRun) -> Bool {
        let existing = self.item(id: run.definition.id)
        if existing?.isActive == true { return false }
        let item = existing ?? insertItem(run.definition, sortIndex: nextSortIndex())
        item.run = run.detachedFromGroup()
        item.persistedEventCount = 0
        save()
        // Not `.started`, which would replay the count-in.
        announce([item], .edited)
        reloadWidgets()
        return true
    }

    // MARK: Library

    /// Watch: makes the local library match the phone's. Runs are never touched: an active
    /// one keeps its own definition, and a timer removed on the phone stays until it ends.
    func applyLibrary(_ library: SyncLibrary, store: SyncStore) {
        var changed = applyDefaults(of: library)

        var items: [UUID: TimerItem] = [:]
        for item in allItems(includeArchived: true) { items[item.id] = item }
        var incoming: Set<UUID> = []
        for (index, definition) in library.timers.enumerated() {
            incoming.insert(definition.id)
            guard let item = items[definition.id] else {
                items[definition.id] = insertItem(definition, sortIndex: index)
                changed = true
                continue
            }
            // Data this build can't read is left as it is.
            if let current = try? item.decodedDefinition(), current != definition {
                item.definition = definition
                changed = true
            }
            if item.sortIndex != index {
                item.sortIndex = index
                changed = true
            }
            if item.isArchived {
                item.isArchived = false
                changed = true
            }
        }

        var kept = incoming
        for id in store.libraryIDs.subtracting(incoming) {
            guard let item = items[id] else { continue }
            if item.isActive {
                // Remembered, so that a later library deletes it.
                kept.insert(id)
            } else {
                announce([item], .deleted)
                context.delete(item)
                changed = true
            }
        }
        if store.libraryIDs != kept { store.libraryIDs = kept }

        guard changed else { return }
        save()
        reloadWidgets()
    }

    /// Deletes quick timers and preset copies made on this device once they hold no run.
    func removeIdleLocalTimers(libraryIDs: Set<UUID>) {
        let idle = allItems(includeArchived: true).filter { $0.runData == nil && !libraryIDs.contains($0.id) }
        guard !idle.isEmpty else { return }
        announce(idle, .deleted)
        for item in idle { context.delete(item) }
        save()
        reloadWidgets()
    }

    // MARK: History

    /// Phone: stores a chunk of a run that ended on the watch. Chunks arrive in any order,
    /// possibly more than once.
    func importEnded(_ ended: SyncEndedRun) {
        let run = ended.run
        let isLatest = replaceRecord(of: run)

        let runID = run.id
        let stored = (try? context.fetch(FetchDescriptor<LogEntry>(predicate: #Predicate { $0.runID == runID }))) ?? []
        var ids = Set(stored.map(\.id))
        var dates = Dictionary(grouping: stored, by: \.kindRaw).mapValues { $0.map(\.date) }
        if isLatest {
            // Laps taken back or deleted on the watch. Not by index: deleting one renumbers the rest.
            for entry in stored where entry.kind == .lap && !run.laps.contains(where: {
                abs($0.elapsed - entry.elapsed) < 0.001 && abs($0.date.timeIntervalSince(entry.date)) < 0.001
            }) {
                context.delete(entry)
            }
        }
        for event in ended.events {
            guard ids.insert(event.id).inserted else { continue }
            // Both devices log what the timeline does, each under its own event id.
            switch event.kind {
            case .start, .segmentChange, .finish, .overtime:
                if dates[event.kind.rawValue, default: []].contains(where: { abs($0.timeIntervalSince(event.date)) <= 0.5 }) {
                    continue
                }
            case .pause, .resume, .lap, .addTime, .stop, .cancel:
                break
            }
            context.insert(LogEntry(event))
            dates[event.kind.rawValue, default: []].append(event.date)
        }
        save()
    }

    /// The messages that bring an ended run and its log to the phone.
    func endedChunks(of run: TimerRun) -> [SyncEndedRun] {
        let runID = run.id
        let descriptor = FetchDescriptor<LogEntry>(predicate: #Predicate { $0.runID == runID },
                                                   sortBy: [SortDescriptor(\.date)])
        let events = ((try? context.fetch(descriptor)) ?? []).map(\.event)
        return SyncEndedRun.chunks(run: run, events: events)
    }

    /// Watch: drops history older than `date`, which the phone has. The log of a run still
    /// held by a timer stays: it is sent when the run is done with.
    func pruneHistory(before date: Date) {
        let held = Set(((try? startedItems()) ?? []).compactMap(\.run?.id))
        let entries = (try? context.fetch(FetchDescriptor<LogEntry>(predicate: #Predicate { $0.date < date }))) ?? []
        for entry in entries where !held.contains(entry.runID) { context.delete(entry) }
        let records = (try? context.fetch(FetchDescriptor<RunRecord>(predicate: #Predicate { $0.endedAt < date }))) ?? []
        for record in records { context.delete(record) }
        save()
    }

    // MARK: Commands

    /// Carries out the other device's request on a run or timer owned here.
    func apply(_ command: SyncCommand, store: SyncStore, now: Date = .now) -> SyncReply.Outcome {
        // A retry of something already done, like a second "+1m".
        guard !store.hasHandled(command.id) else { return .applied }
        // A zero passed while the app was suspended has rung already: once logged, a tap from
        // just before it can't undo it (see `SyncRules.actionDate`).
        refresh(at: now)
        let outcome = carryOut(command, now: now)
        if outcome == .applied { store.noteHandled(command.id) }
        return outcome
    }

    private func carryOut(_ command: SyncCommand, now: Date) -> SyncReply.Outcome {
        func date(after run: TimerRun?) -> Date {
            SyncRules.actionDate(issuedAt: command.issuedAt, run: run, now: now)
        }
        /// The tap's time, or `now` if the timer would then reach its new zero before anything
        /// could be scheduled for it: that zero would pass without an alert.
        func alertingDate(of run: TimerRun, _ change: (inout TimerRun, Date) -> Void) -> Date {
            let tapped = date(after: run)
            var changed = run
            change(&changed, tapped)
            guard let finish = changed.finishDate, finish.timeIntervalSince(now) < 1 else { return tapped }
            return now
        }
        /// `rung`: also one that ended at zero, which may still be ringing.
        func find(_ runID: UUID, rung: Bool = false) -> (item: TimerItem, run: TimerRun)? {
            for item in (try? startedItems()) ?? [] {
                guard let run = item.run, run.id == runID else { continue }
                guard !run.isEnded || (rung && run.endReason == .finished) else { return nil }
                return (item, run)
            }
            return nil
        }

        switch command.action {
        case .start(let timerID):
            guard let item = self.item(id: timerID), item.isReadable, !item.isArchived else { return .unknownTimer }
            if !item.isActive { start(item, at: date(after: item.run)) }
        case .pause(let runID):
            guard case let (item, run)? = find(runID) else { return .unknownRun }
            if run.isPaused { break }
            guard run.canPause else { return .notApplicable }
            pause(item, at: date(after: run))
        case .resume(let runID):
            guard case let (item, run)? = find(runID) else { return .unknownRun }
            if run.isPaused { resume(item, at: alertingDate(of: run) { $0.resume(at: $1) }) }
        case .addTime(let runID, let seconds):
            guard case let (item, run)? = find(runID, rung: true) else { return .unknownRun }
            guard seconds > 0, run.canAddTime else { return .notApplicable }
            addTime(item, seconds: seconds, at: alertingDate(of: run) { $0.addTime(seconds, at: $1) })
        case .lap(let runID):
            guard case let (item, run)? = find(runID) else { return .unknownRun }
            lap(item, at: date(after: run))
        case .stop(let runID):
            guard case let (item, run)? = find(runID, rung: true) else { return .unknownRun }
            if run.isEnded { reset(item, at: now) } else { stop(item, at: date(after: run)) }
        }
        return .applied
    }

    // MARK: Internals

    /// `TimerService.notify` without the widget reload, which callers do once.
    private func announce(_ items: [TimerItem], _ change: TimerChange) {
        for item in items {
            for effect in sideEffects { effect.timerDidChange(item, change: change, service: self) }
        }
    }

    private func nextSortIndex() -> Int {
        (allItems(includeArchived: true).map(\.sortIndex).max() ?? -1) + 1
    }

    /// Adds a timer without saving or announcing it.
    private func insertItem(_ definition: TimerDefinition, sortIndex: Int) -> TimerItem {
        let item = TimerItem(definition: definition, board: defaultBoard(), sortIndex: sortIndex)
        context.insert(item)
        return item
    }

    /// `applyLibrary`'s app-wide defaults; true if any differed. `settings` is assigned only
    /// then, as every assignment is written to disk.
    private func applyDefaults(of library: SyncLibrary) -> Bool {
        var next = settings
        next.defaultCountIn = library.defaultCountIn
        if next.quickAddAmounts != library.quickAdd { next.quickAddAmounts = library.quickAdd }
        next.hapticsEnabled = library.hapticsEnabled
        next.ringDefault = library.ringDefault
        next.timerFont = library.timerFont.flatMap(TimerFontStyle.init(rawValue:))
        guard next != settings else { return false }
        settings = next
        return true
    }

    /// One record per run: a run snoozed and ended again replaces its earlier ending, which
    /// in turn never replaces it when it arrives late: false then.
    private func replaceRecord(of run: TimerRun) -> Bool {
        guard let summary = RunSummary(run: run) else { return false }
        let id = summary.id
        let existing = (try? context.fetch(FetchDescriptor<RunRecord>(predicate: #Predicate { $0.id == id }))) ?? []
        guard !existing.contains(where: { $0.endedAt > summary.endedAt }) else { return false }
        for record in existing { context.delete(record) }
        let record = RunRecord(summary, colorHex: run.definition.colorHex, symbol: run.definition.symbol)
        if !run.laps.isEmpty { record.laps = run.laps }
        context.insert(record)
        return true
    }
}
