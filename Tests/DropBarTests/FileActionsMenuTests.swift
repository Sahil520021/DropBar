import SwiftUI
import XCTest
@testable import DropBar

final class FileActionsMenuTests: XCTestCase {
    @MainActor
    func testMoreMenuCoversTheVisibleButtonAndRoutesActions() async throws {
        _ = NSApplication.shared
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: ShelfState.fullSize),
                            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        let store = ShelfStore()
        let state = ShelfState()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try Data("fixture".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(store.accept([file]))
        state.expanded = true
        state.fileCount = 1
        var chosen: ContextTool?
        var copied = false
        let actions = ShelfActions(expand: {}, choose: {}, hide: {}, copy: { copied = true },
                                   share: {}, reveal: {}, move: {}, locate: { _ in }, remove: { _ in },
                                   clear: {}, configure: { chosen = $0 })
        let host = EdgeHostingView(rootView: ShelfView(store: store, state: state, actions: actions))
        host.sizingOptions = []
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        var control: FileActionsMenu.PullDown?
        // Include points outside the tiny central label, two points inside each edge.
        for x in [391, 410, 429] {
            for y in [149, 166, 182] {
                let point = host.convert(NSPoint(x: x, y: y), to: host.superview)
                let hit = try XCTUnwrap(host.hitTest(point) as? FileActionsMenu.PullDown)
                XCTAssertTrue(hit.isEnabled)
                if let control { XCTAssertTrue(control === hit) }
                control = hit
            }
        }
        let menu = try XCTUnwrap(control?.menu)
        XCTAssertEqual(menu.items.dropFirst().filter { !$0.isSeparatorItem }.map(\.title),
                       ["Make PDF", "ZIP", "Copy", "Move…", "Share…", "Reveal in Finder"])
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Make PDF"))
        XCTAssertEqual(chosen, .imagesToPDF)
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Copy"))
        XCTAssertTrue(copied)
    }
}
