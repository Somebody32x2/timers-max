import Foundation
import TimerKit

extension TimerService {
    /// Starts the chained timer if `item`'s run has set it off. The follower is dated from the
    /// source run, not from `now`, so it is right even when the app was closed in between.
    func fireChain(_ item: TimerItem, at now: Date) {
        guard var run = item.run, run.chainFired != true, let chain = run.definition.chain,
              let start = chain.startDate(after: run, now: now) else { return }
        run.chainFired = true
        item.run = run
        save()
        let depth = (run.chainDepth ?? 0) + 1
        // A timer that is already running is left alone.
        guard depth <= TimerChain.maxHops, let next = self.item(id: chain.nextID),
              next.isReadable, !next.isArchived, !next.isActive else { return }
        var follower = TimerRun(id: run.chainedRunID, definition: next.definition, defaultCountIn: settings.defaultCountIn, startedAt: start)
        follower.chainDepth = depth
        follower.advance(to: now)
        next.run = follower
        next.persistedEventCount = 0
        // `commit` fires the follower's own chain if it is already due; `maxHops` bounds that.
        commit(next, follower.isEnded ? .finished : .started, at: now)
    }

    /// For restarts, resets, archiving and deletion: ending the run there must not start anything.
    func suppressChain(_ item: TimerItem) {
        guard var run = item.run else { return }
        run.chainFired = true
        item.run = run
    }
}
