import XCTest
@testable import DropBar

final class ShakeTests: XCTestCase {
    private func triggers(_ xs: [CGFloat], step: TimeInterval = 0.09, drift: CGFloat = 0) -> [Int] {
        var detector = DragShake()
        return xs.indices.filter { i in
            let point = NSPoint(x: xs[i], y: 250 + CGFloat(i) * drift)
            return detector.sample(point, at: Double(i) * step)
        }
    }

    func testHorizontalSweepsAndReversals() {
        XCTAssertEqual(triggers([0, 55, -15, 49, 0, 0, 0]), [4])
        XCTAssertEqual(triggers([0, -55, 15, -49, 0]), [4])
        XCTAssertEqual(triggers([0, 20, 50, 52, 41, 0, 13, 49, 20, -3]), [9])
    }

    func testRejectsJitterSlowAndDiagonalTravel() {
        XCTAssertEqual(triggers([0, 250, 320, 420, 700, 920, 830]), [])
        XCTAssertEqual(triggers([0, 10, -7, 11, -11, 0]), [])
        XCTAssertEqual(triggers([0, 70, 0, 70, 0], step: 0.24), [])
        XCTAssertEqual(triggers([0, 70, 0, 70, 0], drift: 32), [])
    }

    func testCanBeginDuringLongDrag() {
        var detector = DragShake()
        for n in 0...30 {
            XCTAssertFalse(detector.sample(NSPoint(x: n * 20, y: 12), at: 0.2 * Double(n)))
        }
        for (i, x) in [540, 630, 530, 618].enumerated() {
            XCTAssertEqual(detector.sample(NSPoint(x: x, y: 10), at: 6.1 + Double(i) * 0.10), i == 3)
        }
    }

    func testSummonedFrameUsesVisibleBoundsAndStaysReachable() {
        let visible = NSRect(x: -1920, y: -1080, width: 1920, height: 1030)
        let size = NSSize(width: 452, height: 204)
        for point in [NSPoint(x: -1919, y: -51), NSPoint(x: -1, y: -1079), NSPoint(x: -910, y: -950)] {
            let frame = EdgePlacement.shakenFrame(at: point, visible: visible, size: size)
            XCTAssertTrue(visible.contains(frame))
            XCTAssertTrue(frame.insetBy(dx: -16, dy: -16).contains(point))
            XCTAssertFalse((19...71).contains(point.y - frame.minY))
        }
    }
}
