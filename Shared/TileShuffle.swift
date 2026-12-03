import Foundation

/// The order a photo tile changes in: one slot at a time, never the slot that just changed, with the next photo that
/// isn't already showing, sliding in from a random side.
nonisolated enum TileShuffle {
    enum Side: CaseIterable, Sendable { case top, bottom, leading, trailing }

    struct Step<Photo: Equatable>: Equatable {
        /// What each slot shows.
        var slots: [Photo]
        /// The slot that just changed, nil for the first step.
        var changed: Int?
        var side: Side
        /// How many times each slot has changed, so the newest photo can sit on top while it slides in.
        var generations: [Int]
    }

    static func steps<Photo: Equatable>(pool: [Photo], slots slotCount: Int, count: Int) -> [Step<Photo>] {
        guard !pool.isEmpty, slotCount > 0, count > 0 else { return [] }
        let shuffled = pool.shuffled()
        // With fewer photos than slots, they fill in again in a new order, so a mosaic doesn't repeat itself.
        var fill = shuffled
        while fill.count < slotCount { fill += pool.shuffled() }
        var slots = Array(fill.prefix(slotCount))
        var queue = Array(shuffled.dropFirst(min(slotCount, shuffled.count)))
        var generations = Array(repeating: 0, count: slotCount)
        var steps = [Step(slots: slots, changed: nil, side: .bottom, generations: generations)]
        var last: Int?

        while steps.count < count {
            let choices = (0..<slotCount).filter { $0 != last || slotCount == 1 }
            let slot = choices.randomElement()!
            if queue.isEmpty { queue = pool.shuffled() }
            // Skip photos already on screen when there are others to show.
            let index = queue.firstIndex { !slots.contains($0) } ?? 0
            let photo = queue.remove(at: index)
            guard photo != slots[slot] || pool.count == 1 else { continue }
            queue.append(slots[slot])
            slots[slot] = photo
            generations[slot] += 1
            last = slot
            steps.append(Step(slots: slots, changed: slot, side: Side.allCases.randomElement()!, generations: generations))
        }
        return steps
    }

    /// Puts `date` in place of a photo now and then: in the slot that has just changed (never `avoiding`), `interval`
    /// steps after the last one left, and keeps it there until that slot changes again.
    static func withDates<Piece>(_ steps: [[Piece]], changed: [Int?], every interval: Int, avoiding: Int?, date: Piece) -> [[Piece]] {
        var result = steps
        var dateSlot: Int?
        var wait = interval
        for index in steps.indices.dropFirst() {
            if let slot = dateSlot, changed[index] == slot {
                dateSlot = nil
                wait = interval
            }
            wait -= 1
            if dateSlot == nil, wait <= 0, let slot = changed[index], slot != avoiding { dateSlot = slot }
            if let dateSlot { result[index][dateSlot] = date }
        }
        return result
    }

    struct History<Piece>: Equatable where Piece: Equatable {
        var changes = 0
        /// What showed before the last change.
        var before: Piece?
        /// The step of the last change.
        var changedAt: Int?
    }

    /// For one slot over time: how many times it has changed by each step, and what it showed before.
    static func history<Piece: Equatable>(_ pieces: [Piece]) -> [History<Piece>] {
        var result: [History<Piece>] = []
        for (index, piece) in pieces.enumerated() {
            guard index > 0, pieces[index - 1] != piece else {
                result.append(result.last ?? History())
                continue
            }
            result.append(History(changes: result[index - 1].changes + 1, before: pieces[index - 1], changedAt: index))
        }
        return result
    }

    /// Repeats every `interval`th item with `peek` applied after it, so a tile holds still for a step to show
    /// something else.
    static func withPeeks<Item>(_ items: [Item], every interval: Int, _ peek: (inout Item) -> Void) -> [Item] {
        items.enumerated().flatMap { index, item -> [Item] in
            guard (index + 1) % interval == 0 else { return [item] }
            var peeking = item
            peek(&peeking)
            return [item, peeking]
        }
    }
}
