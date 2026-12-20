import AppKit
import SwiftUI
import XCTest
@testable import DropBar

@MainActor
private final class SampleDrag: NSObject, NSDraggingInfo {
    var draggingDestinationWindow: NSWindow?
    var draggingSourceOperationMask: NSDragOperation = .copy
    var draggingLocation = NSPoint.zero
    let draggedImageLocation = NSPoint.zero
    let draggedImage: NSImage? = nil
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingSource: Any?
    let draggingSequenceNumber = 1
    var draggingFormation = NSDraggingFormation.none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight = .none

    func slideDraggedImage(to screenPoint: NSPoint) {}
    nonisolated override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    func resetSpringLoading() {}
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [],
                                for view: NSView?, classes classArray: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

final class DropDestinationTests: XCTestCase {
    @MainActor
    func testDragChoosesToolThenChangesTargetBeforeDrop() async throws {
        let drag = SampleDrag()
        defer { drag.draggingPasteboard.releaseGlobally() }
        let host = EdgeHostingView(rootView: EmptyView())
        host.frame = NSRect(x: 0, y: 0, width: 452, height: 204)
        var target: DropChoice?
        host.onZone = { _, choice in target = choice }
        let url = URL(fileURLWithPath: "/synthetic/image.jpg")
        XCTAssertTrue(drag.draggingPasteboard.writeObjects([url as NSURL]))
        drag.draggingLocation = host.convert(NSPoint(x: 85, y: host.isFlipped ? 159 : 45), to: nil)
        XCTAssertEqual(host.draggingEntered(drag), .copy)
        XCTAssertEqual(target, .process(.compress))
        drag.draggingLocation = host.convert(NSPoint(x: 224, y: host.isFlipped ? 159 : 45), to: nil)
        XCTAssertEqual(host.draggingUpdated(drag), .copy)
        XCTAssertEqual(target, .share)
        host.canAccept = { false }
        XCTAssertFalse(host.performDragOperation(drag))
    }

    @MainActor
    func testExternalDropAndCancel() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let data = Data("sample".utf8)
        try data.write(to: url)
        let drag = SampleDrag()
        defer {
            drag.draggingPasteboard.releaseGlobally()
            try? FileManager.default.removeItem(at: url)
        }
        let store = ShelfStore()
        let host = EdgeHostingView(rootView: EmptyView())
        var targeted = false
        var unsupported = false
        host.onUnsupported = { unsupported = $0 }
        host.onTarget = { targeted = $0 }
        host.onDropFiles = { store.accept($0) }
        XCTAssertTrue(drag.draggingPasteboard.writeObjects([url as NSURL]))
        XCTAssertEqual(host.draggingEntered(drag), .copy)
        XCTAssertTrue(targeted)
        host.draggingExited(drag)
        XCTAssertFalse(targeted)
        XCTAssertTrue(store.items.isEmpty)

        drag.draggingSourceOperationMask = .move
        XCTAssertTrue(host.draggingEntered(drag).isEmpty)
        XCTAssertTrue(unsupported)
        XCTAssertFalse(host.performDragOperation(drag))
        XCTAssertFalse(unsupported)
        drag.draggingSourceOperationMask = .copy
        drag.draggingSource = host
        XCTAssertTrue(host.draggingEntered(drag).isEmpty)
        drag.draggingSource = nil
        XCTAssertEqual(host.draggingEntered(drag), .copy)
        XCTAssertTrue(host.performDragOperation(drag))
        XCTAssertFalse(targeted)
        XCTAssertEqual(store.checkedURLs()?.map(\.standardizedFileURL), [url.standardizedFileURL])
        XCTAssertEqual(try Data(contentsOf: url), data)
    }

    @MainActor
    func testMultipleFilesDropInOrderAndMixedDragIsRejectedAsAWhole() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let drag = SampleDrag()
        defer {
            drag.draggingPasteboard.releaseGlobally()
            try? FileManager.default.removeItem(at: directory)
        }
        let urls = ["z.txt", "a.txt", "b.txt"].map { directory.appendingPathComponent($0) }
        for url in urls { try Data(url.lastPathComponent.utf8).write(to: url) }
        let store = ShelfStore()
        XCTAssertTrue(store.accept([urls[0]]))
        let host = EdgeHostingView(rootView: EmptyView())
        host.onDropFiles = { store.accept($0) }
        let board = drag.draggingPasteboard

        XCTAssertTrue(board.writeObjects(Array(urls.dropFirst()) as [NSURL]))
        XCTAssertTrue(board.containsOnlyFileURLs)
        XCTAssertEqual(host.draggingEntered(drag), .copy)
        host.draggingExited(drag)
        XCTAssertEqual(store.checkedURLs(), [urls[0]])
        XCTAssertEqual(host.draggingEntered(drag), .copy)
        XCTAssertTrue(host.performDragOperation(drag))
        XCTAssertEqual(store.checkedURLs()?.map(\.standardizedFileURL), urls.map(\.standardizedFileURL))
        let selection = store.selected

        board.clearContents()
        XCTAssertTrue(board.writeObjects([urls[0] as NSURL, "Plain text" as NSString]))
        XCTAssertFalse(board.containsOnlyFileURLs)
        XCTAssertTrue(host.draggingEntered(drag).isEmpty)
        XCTAssertFalse(host.performDragOperation(drag))
        XCTAssertEqual(store.selected, selection)
        for url in urls {
            XCTAssertEqual(try Data(contentsOf: url), Data(url.lastPathComponent.utf8))
        }
    }
}
