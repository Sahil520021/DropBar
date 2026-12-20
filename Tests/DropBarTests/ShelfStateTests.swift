import XCTest
@testable import DropBar

final class ShelfStateTests: XCTestCase {
    @MainActor
    func testFeedbackCannotSurviveReplacement() async {
        let state = ShelfState()
        state.notify("Copied")
        XCTAssertEqual(state.feedback, "Copied")
        state.notify(nil)
        XCTAssertNil(state.feedback)
        XCTAssertFalse(state.pinned)
        XCTAssertFalse(state.targeted)
    }
}
