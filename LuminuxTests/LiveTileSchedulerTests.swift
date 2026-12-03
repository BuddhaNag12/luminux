import CoreGraphics
import Testing
@testable import Luminux

struct LiveTileSchedulerTests {
    @Test func countsEachTimeTheTilesComeBack() {
        let scheduler = LiveTileScheduler()
        scheduler.isPaused = true
        scheduler.isPaused = false
        scheduler.isPaused = false
        #expect(scheduler.returns == 1)
        scheduler.isPaused = true
        scheduler.isPaused = false
        #expect(scheduler.returns == 2)
    }

    @Test func zoomTransitionAnimatesBothCurrentAndNextImagesWithoutBlackDip() {
        let startLeaving = TileChange.zoomValues(progress: 0, isLeaving: true)
        let startIncoming = TileChange.zoomValues(progress: 0, isLeaving: false)
        #expect(startLeaving.scale == 1.0)
        #expect(startLeaving.opacity == 1.0)
        #expect(startIncoming.scale > 1.0)
        #expect(startIncoming.opacity == 0.0)

        let midLeaving = TileChange.zoomValues(progress: 0.5, isLeaving: true)
        let midIncoming = TileChange.zoomValues(progress: 0.5, isLeaving: false)
        #expect(midLeaving.scale < 1.0)
        #expect(midIncoming.scale > 1.0 && midIncoming.scale < startIncoming.scale)
        #expect(midIncoming.opacity == 1.0)

        let endLeaving = TileChange.zoomValues(progress: 1, isLeaving: true)
        let endIncoming = TileChange.zoomValues(progress: 1, isLeaving: false)
        #expect(endLeaving.scale < 1.0)
        #expect(endLeaving.opacity == 0.0)
        #expect(endIncoming.scale == 1.0)
        #expect(endIncoming.opacity == 1.0)
    }
}
