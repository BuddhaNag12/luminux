import CoreGraphics
import SwiftUI
import Testing
@testable import Luminux

struct TiltTests {
    private let size = CGSize(width: 100, height: 100)

    @Test func pressingTheCentrePushesInWithoutTipping() {
        let tilt = Tilt.pressed(at: CGPoint(x: 50, y: 50), in: size)
        #expect(tilt.angle == 0)
        #expect(tilt.scale < 1)
    }

    @Test func pressingAnEdgeTipsAroundTheOtherAxis() {
        let right = Tilt.pressed(at: CGPoint(x: 100, y: 50), in: size)
        #expect(right.angle > 0)
        #expect(right.axisX == 0)
        #expect(right.axisY > 0)

        let top = Tilt.pressed(at: CGPoint(x: 50, y: 0), in: size)
        #expect(top.axisY == 0)
        #expect(top.axisX > 0)
    }

    @Test func touchesOutsideTheTileAreClamped() {
        let inside = Tilt.pressed(at: CGPoint(x: 100, y: 50), in: size)
        let outside = Tilt.pressed(at: CGPoint(x: 400, y: 50), in: size)
        #expect(inside == outside)
    }

    @Test func largeTilesTipLess() {
        let small = Tilt.pressed(at: CGPoint(x: 100, y: 50), in: size)
        let large = Tilt.pressed(at: CGPoint(x: 360, y: 180), in: CGSize(width: 360, height: 360))
        #expect(large.angle < small.angle)
    }

    @Test func unknownTouchStillPressesIn() {
        let tilt = Tilt.pressed(at: nil, in: size)
        #expect(tilt.angle == 0)
        #expect(tilt.scale < 1)
    }
}

struct JumpListTests {
    @Test func groupsMonthsByYearNewestFirst() {
        let sections = [
            MonthSection(year: 2026, month: 10, range: 0..<3),
            MonthSection(year: 2026, month: 9, range: 3..<4),
            MonthSection(year: 2025, month: 12, range: 4..<6),
        ]
        let years = JumpListYear.years(from: sections)

        #expect(years.map(\.year) == [2026, 2025])
        #expect(years[0].sectionIDs.keys.sorted() == [9, 10])
        #expect(years[1].sectionIDs[12] == sections[2].id)
    }

    @Test func repeatedMonthJumpsToItsFirstSection() {
        let first = MonthSection(year: 2026, month: 3, range: 0..<1)
        let sections = [first, MonthSection(year: 2026, month: 2, range: 1..<2), MonthSection(year: 2026, month: 3, range: 2..<3)]

        #expect(JumpListYear.years(from: sections)[0].sectionIDs[3] == first.id)
    }

    @Test func undatedSectionsAreLeftOut() {
        let sections = [MonthSection(year: 0, month: 0, range: 0..<2)]
        #expect(JumpListYear.years(from: sections).isEmpty)
    }
}

struct WrapAroundTests {
    @Test func pivotMapsSlotsAndClonesToRealPages() {
        #expect(Pivot<EmptyView>.slot(for: 0, count: 4) == 1)
        #expect(Pivot<EmptyView>.slot(for: 3, count: 4) == 4)
        #expect(Pivot<EmptyView>.realPage(for: 0, count: 4) == 3)
        #expect(Pivot<EmptyView>.realPage(for: 1, count: 4) == 0)
        #expect(Pivot<EmptyView>.realPage(for: 4, count: 4) == 3)
        #expect(Pivot<EmptyView>.realPage(for: 5, count: 4) == 0)
        #expect(Pivot<EmptyView>.slot(for: 0, count: 1) == 0)
        #expect(Pivot<EmptyView>.realPage(for: 0, count: 1) == 0)
    }

    @Test func panoramaMapsSlotsAndClonesToRealPanels() {
        #expect(Panorama<EmptyView, EmptyView>.realPanel(for: 0, count: 5) == 4)
        #expect(Panorama<EmptyView, EmptyView>.realPanel(for: 1, count: 5) == 0)
        #expect(Panorama<EmptyView, EmptyView>.realPanel(for: 5, count: 5) == 4)
        #expect(Panorama<EmptyView, EmptyView>.realPanel(for: 6, count: 5) == 0)
        #expect(Panorama<EmptyView, EmptyView>.realPanel(for: 7, count: 5) == 1)
    }

    @Test func panoramaParallaxMatchesAcrossWrapBoundary() {
        let width: CGFloat = 350
        let count = 5
        let atLast = Panorama<EmptyView, EmptyView>.wrappedParallax(offset: 4 * width, panelCount: count, startPanel: 0, panelWidth: width)
        let atLeadingClone = Panorama<EmptyView, EmptyView>.wrappedParallax(offset: -width, panelCount: count, startPanel: 0, panelWidth: width)
        #expect(atLeadingClone.titleOffset == atLast.titleOffset)
        #expect(atLeadingClone.backgroundOffset == atLast.backgroundOffset)

        let atFirst = Panorama<EmptyView, EmptyView>.wrappedParallax(offset: 0, panelCount: count, startPanel: 0, panelWidth: width)
        let atTrailingClone = Panorama<EmptyView, EmptyView>.wrappedParallax(offset: 5 * width, panelCount: count, startPanel: 0, panelWidth: width)
        #expect(atTrailingClone.titleOffset == atFirst.titleOffset)
        #expect(atTrailingClone.backgroundOffset == atFirst.backgroundOffset)
    }

    @Test func panoramaLeadingPanelParallaxMatchesAcrossWrapBoundary() {
        let width: CGFloat = 350
        let count = 6
        let atNews = Panorama<EmptyView, EmptyView>.wrappedParallax(offset: -width, panelCount: count, startPanel: 1, panelWidth: width)
        let atTrailingClone = Panorama<EmptyView, EmptyView>.wrappedParallax(offset: 5 * width, panelCount: count, startPanel: 1, panelWidth: width)
        #expect(atNews.leadingProgress == 1)
        #expect(atTrailingClone.leadingProgress == 1)
        #expect(atTrailingClone.backgroundOffset == atNews.backgroundOffset)
    }
}

struct FeatherScrollTests {
    @Test func tracksFirstVisibleRowWhenScrolledToEndOfList() {
        let origin = FeatherRowOrigin(tracksPositions: true)
        origin.updateViewport(offsetY: 0, height: 400)
        for index in 0..<30 {
            let minY = CGFloat(index) * 84
            origin.record(row: 1 + index, minY: minY, maxY: minY + 72)
        }
        let top = origin.visibleBounds()
        #expect(top.row == 1)
        #expect(top.rows == 5)

        // Scroll to the bottom of the list: rows 26...30 sit inside the 400 pt viewport.
        origin.updateViewport(offsetY: 2100, height: 400)
        let bottom = origin.visibleBounds()
        #expect(bottom.row == 26)
        #expect(bottom.rows == 5)
    }
}
