import XCTest
@testable import DropBar

final class EdgeTests: XCTestCase {
    private let size = NSSize(width: 452, height: 204)
    private let main = NSRect(x: 0, y: 0, width: 1440, height: 900)
    private let secondary = NSRect(x: -1920, y: -1080, width: 1920, height: 1080)

    func testNotchCutoutFitsInsideHeader() {
        let visible = NSRect(x: 60, y: 0, width: 1380, height: 865)
        let panel = EdgePlacement.frame(display: main, visible: visible, safeTop: 35, size: size)
        XCTAssertEqual(panel, NSRect(x: 494, y: 696, width: 452, height: 204))
    }

    func testUnusuallyTallCutoutStaysAbovePanel() {
        let panel = EdgePlacement.frame(display: main, visible: main, safeTop: 50, size: size)
        XCTAssertEqual(panel.maxY, main.maxY - 50)
    }

    func testExternalDisplayUsesItsOwnMenuBarAndOrigin() {
        let visible = NSRect(x: -1920, y: -1080, width: 1920, height: 1056)
        let panel = EdgePlacement.frame(display: secondary, visible: visible, safeTop: 0, size: size)
        XCTAssertEqual(panel, NSRect(x: -1186, y: -228, width: 452, height: 204))
        XCTAssertTrue(EdgePlacement.nearEdge(NSPoint(x: -961, y: -34), display: secondary))
        XCTAssertFalse(EdgePlacement.nearEdge(NSPoint(x: -961, y: 20), display: secondary))
    }

    func testOnlyTopCenterArmsShelfThenWholePanelRemainsAvailable() {
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 875)
        let panel = EdgePlacement.frame(display: main, visible: visible, safeTop: 0, size: size)
        let topCenter = NSPoint(x: 720, y: 899)
        let corner = NSPoint(x: panel.minX + 2, y: panel.minY + 2)
        XCTAssertTrue(EdgePlacement.nearEdge(topCenter, display: main))
        XCTAssertFalse(EdgePlacement.nearEdge(corner, display: main))
        XCTAssertFalse(EdgePlacement.nearEdge(NSPoint(x: 1200, y: 899), display: main))
        XCTAssertTrue(EdgePlacement.withinShelf(topCenter, display: main, panel: panel))
        XCTAssertTrue(EdgePlacement.withinShelf(corner, display: main, panel: panel))
        XCTAssertFalse(EdgePlacement.withinShelf(NSPoint(x: 720, y: 610), display: main, panel: panel))
        XCTAssertFalse(EdgePlacement.withinShelf(NSPoint(x: 400, y: 825), display: main, panel: panel))
    }
}

extension EdgeTests {
    func testHoverMatchesCutoutAndLipOnlyOnNotchedDisplays() throws {
        XCTAssertNil(NotchHover.zone(display: secondary, left: nil, right: nil))
        let left = NSRect(x: 0, y: 867, width: 630, height: 33)
        let right = NSRect(x: 810, y: 867, width: 630, height: 33)
        let region = try XCTUnwrap(NotchHover.zone(display: main, left: left, right: right))
        XCTAssertTrue(region.contains(NSPoint(x: 720, y: 900)))
        XCTAssertTrue(region.contains(NSPoint(x: 720, y: 865)))
        XCTAssertFalse(region.contains(NSPoint(x: 720, y: 850)))
        XCTAssertFalse(region.contains(NSPoint(x: 600, y: 885)))
    }
}
