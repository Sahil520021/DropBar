import AppKit
import XCTest
@testable import DropBar

final class DragSourceTests: XCTestCase {
    @MainActor
    func testExportChecksReferenceAgain() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("example.txt")
        try Data("Example".utf8).write(to: url)
        let store = ShelfStore()
        XCTAssertTrue(store.accept([url]))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(store.copyReference(to: pasteboard))
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        XCTAssertEqual(files?.first?.standardizedFileURL, url.standardizedFileURL)
        try FileManager.default.removeItem(at: url)
        let previous = pasteboard.changeCount
        XCTAssertFalse(store.copyReference(to: pasteboard))
        XCTAssertEqual(previous, pasteboard.changeCount)
    }

    @MainActor
    func testDraggingASelectionPreservesOrderAndRechecksEveryFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let pasteboard = NSPasteboard.withUniqueName()
        defer {
            pasteboard.releaseGlobally()
            try? FileManager.default.removeItem(at: directory)
        }
        let urls = ["z.txt", "a.txt", "b.txt"].map { directory.appendingPathComponent($0) }
        for file in urls { try Data(file.lastPathComponent.utf8).write(to: file) }
        let store = ShelfStore()
        XCTAssertTrue(store.accept(urls))
        let ids = store.items.map(\.id)
        guard ids.count == 3 else { return XCTFail("Expected three files") }
        store.toggle(ids[1])
        let expected = [urls[0], urls[2]]
        XCTAssertEqual(store.dragFiles(from: ids[2])?.map(\.url), expected)
        XCTAssertTrue(store.copyReference(to: pasteboard))
        let copied = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        XCTAssertEqual(copied?.map(\.standardizedFileURL), expected.map(\.standardizedFileURL))

        XCTAssertEqual(store.dragFiles(from: ids[1])?.map(\.url), [urls[1]])
        XCTAssertEqual(store.selected, [ids[1]])
        XCTAssertNil(store.dragFiles(from: UUID()))
        XCTAssertEqual(store.selected, [ids[1]])

        store.selectAll()
        try FileManager.default.removeItem(at: urls[0])
        let previous = pasteboard.changeCount
        XCTAssertNil(store.dragFiles(from: ids[1]))
        XCTAssertFalse(store.copyReference(to: pasteboard))
        XCTAssertEqual(pasteboard.changeCount, previous)
        XCTAssertEqual(store.selected, Set(ids))
        store.selectOnly(ids[2])
        XCTAssertNil(store.dragFiles(from: ids[0]))
        XCTAssertEqual(store.selected, [ids[2]])
    }
}
