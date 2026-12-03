import Testing
@testable import Luminux

struct TileShuffleTests {
    @Test func oneSlotChangesAtATime() {
        let steps = TileShuffle.steps(pool: Array(0..<12), slots: 4, count: 60)
        #expect(steps.count == 60)
        for (previous, next) in zip(steps, steps.dropFirst()) {
            let changed = zip(previous.slots, next.slots).filter { $0 != $1 }.count
            #expect(changed == 1)
            #expect(next.changed != previous.changed)
        }
    }

    @Test func aSlotNeverShowsAPhotoAlreadyOnScreen() {
        for step in TileShuffle.steps(pool: Array(0..<12), slots: 4, count: 60) {
            #expect(Set(step.slots).count == 4)
        }
    }

    @Test func aSmallTileChangesEveryStep() {
        let steps = TileShuffle.steps(pool: ["a", "b", "c"], slots: 1, count: 20)
        for (previous, next) in zip(steps, steps.dropFirst()) {
            #expect(previous.slots[0] != next.slots[0])
        }
    }

    @Test func peeksFollowEveryThirdStep() {
        let items = TileShuffle.withPeeks(Array(1...6), every: 3) { $0 = -$0 }
        #expect(items == [1, 2, 3, -3, 4, 5, 6, -6])
        #expect(TileShuffle.withPeeks([Int](), every: 3) { $0 = 0 }.isEmpty)
    }

    @Test func aDateComesNowAndThenAndStaysUntilItsSlotChanges() {
        // The date waits for a slot other than the title's (0), stays until slot 2 changes again, then waits again.
        let steps = Array(repeating: ["p", "p", "p"], count: 7)
        let changed: [Int?] = [nil, 0, 2, 1, 0, 1, 2]
        let dated = TileShuffle.withDates(steps, changed: changed, every: 2, avoiding: 0, date: "d")
        #expect(dated.map { $0.firstIndex(of: "d") } == [nil, nil, 2, 2, 2, 2, nil])
    }

    @Test func historyCountsChangesAndKeepsWhatLeft() {
        let history = TileShuffle.history(["a", "a", "b", "b", "c"])
        #expect(history.map(\.changes) == [0, 0, 1, 1, 2])
        #expect(history.map(\.before) == [nil, nil, "a", "a", "b"])
        #expect(history.map(\.changedAt) == [nil, nil, 2, 2, 4])
        #expect(TileShuffle.history([String]()).isEmpty)
    }

    @Test func fewerPhotosThanSlotsStillFillsTheTile() {
        let steps = TileShuffle.steps(pool: ["a", "b"], slots: 4, count: 10)
        #expect(steps.allSatisfy { $0.slots.count == 4 })
        #expect(TileShuffle.steps(pool: [Int](), slots: 4, count: 10).isEmpty)
        #expect(TileShuffle.steps(pool: ["only"], slots: 1, count: 5).count == 5)
    }
}
