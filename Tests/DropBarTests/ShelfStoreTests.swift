import AppKit
import XCTest
@testable import DropBar

final class ShelfStoreTests: XCTestCase {
    private func fixture() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Report – final.txt")
        try Data("original".utf8).write(to: file)
        return file
    }

    @MainActor
    func testAppendingAndRemovingPreserveOrderAndSources() async throws {
        let first = try fixture()
        let second = try fixture() // Same filename, different directory.
        let third = try fixture()
        let store = ShelfStore()
        XCTAssertTrue(store.accept([first, second, first]))
        XCTAssertEqual(store.items.first?.name, first.lastPathComponent)
        XCTAssertEqual(store.items.first?.details, ByteCountFormatter.string(fromByteCount: 8, countStyle: .file))
        XCTAssertEqual(store.checkedURLs(), [first, second])
        let originalIDs = store.items.map(\.id)
        store.toggle(originalIDs[0])
        XCTAssertTrue(store.accept([second, third]))
        XCTAssertEqual(store.items.map(\.url), [first, second, third])
        XCTAssertEqual(store.checkedURLs(), [second, third])
        XCTAssertEqual(Array(store.items.prefix(2).map(\.id)), originalIDs)

        store.deselectAll()
        XCTAssertNil(store.checkedURLs())
        store.selectOnly(originalIDs[0])
        XCTAssertEqual(store.checkedURLs(), [first])
        store.selectAll()
        XCTAssertEqual(store.checkedURLs(), [first, second, third])
        store.remove(originalIDs[1])
        XCTAssertEqual(store.checkedURLs(), [first, third])
        store.selectOnly(originalIDs[0])
        store.remove(originalIDs[0])
        XCTAssertEqual(store.checkedURLs(), [third])
        store.remove()
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(store.selected.isEmpty)
        XCTAssertNil(store.issue)
        for file in [first, second, third] {
            XCTAssertEqual(try Data(contentsOf: file), Data("original".utf8))
        }
    }

    @MainActor
    func testMixedInvalidBatchRejectedWithoutChangingSelection() async throws {
        let first = try fixture()
        let second = try fixture()
        let third = try fixture()
        let link = first.appendingPathExtension("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: first)
        let store = ShelfStore()
        XCTAssertTrue(store.accept([first, second]))
        let originalIDs = store.items.map(\.id)
        store.selectOnly(originalIDs[1])
        let invalid: [[URL]] = [
            [], [third, link], [first.deletingLastPathComponent()],
            [third, first.appendingPathExtension("missing")],
            [try XCTUnwrap(URL(string: "https://example.invalid/photo.jpg"))]
        ]
        for urls in invalid {
            XCTAssertFalse(store.accept(urls))
            XCTAssertNotNil(store.issue)
            XCTAssertEqual(store.items.map(\.id), originalIDs)
            XCTAssertEqual(store.selected, [originalIDs[1]])
            store.clearIssue()
            XCTAssertNil(store.issue)
        }
    }

    @MainActor
    func testMissingSelectedFileBlocksExportUntilLocatedOrDeselected() async throws {
        let first = try fixture()
        let second = try fixture()
        let moved = first.appendingPathExtension("moved")
        let store = ShelfStore()
        XCTAssertTrue(store.accept([first, second]))
        let id = try XCTUnwrap(store.items.first?.id)
        try FileManager.default.moveItem(at: first, to: moved)
        XCTAssertNil(store.checkedURLs())
        XCTAssertTrue(store.items[0].unavailable)
        XCTAssertFalse(store.locate(id, at: second))
        store.toggle(id)
        XCTAssertEqual(store.checkedURLs(), [second])
        store.toggle(id)
        XCTAssertTrue(store.locate(id, at: moved))
        XCTAssertEqual(store.checkedURLs(), [moved, second])
        XCTAssertEqual(store.items[0].id, id)
        XCTAssertFalse(store.items[0].unavailable)
    }

    @MainActor
    func testUnavailableFileCanReturnButDifferentFileRequiresReselection() async throws {
        let file = try fixture()
        let moved = file.appendingPathExtension("moved")
        let store = ShelfStore()
        XCTAssertTrue(store.accept([file]))
        try FileManager.default.moveItem(at: file, to: moved)
        XCTAssertNil(store.checkedURLs())
        XCTAssertTrue(store.items[0].unavailable)
        XCTAssertEqual(store.items[0].url, file)
        try FileManager.default.moveItem(at: moved, to: file)
        XCTAssertEqual(store.checkedURLs(), [file])
        XCTAssertFalse(store.items[0].unavailable)
        try FileManager.default.moveItem(at: file, to: moved)
        try Data("different".utf8).write(to: file)
        XCTAssertNil(store.checkedURLs())
        XCTAssertTrue(store.items[0].unavailable)
        XCTAssertTrue(store.accept([file]))
        XCTAssertEqual(store.checkedURLs(), [file])
        XCTAssertFalse(store.items[0].unavailable)
    }

    @MainActor
    func testPartialMoveRetainsStableIDsAndOnlyUpdatesSuccesses() async throws {
        let first = try fixture()
        let second = try fixture()
        let third = try fixture()
        let destination = first.appendingPathExtension("moved")
        let store = ShelfStore()
        XCTAssertTrue(store.accept([first, second, third]))
        let ids = store.items.map(\.id)
        store.toggle(ids[2])
        try FileManager.default.moveItem(at: first, to: destination)
        store.applyMoves([first: destination])
        XCTAssertEqual(store.items.map(\.id), ids)
        XCTAssertEqual(store.selected, [ids[1]])
        XCTAssertEqual(store.checkedURLs(), [second])
        XCTAssertEqual(store.items.map(\.url), [destination, second, third])
        XCTAssertEqual(try Data(contentsOf: destination), Data("original".utf8))
    }

    @MainActor
    func testMovingToStaleDestinationDoesNotDuplicateReferences() async throws {
        let first = try fixture()
        let stale = try fixture()
        let store = ShelfStore()
        XCTAssertTrue(store.accept([first, stale]))
        let id = try XCTUnwrap(store.items.first?.id)
        store.selectOnly(id)
        try FileManager.default.removeItem(at: stale)
        try FileManager.default.moveItem(at: first, to: stale)
        store.applyMoves([first: stale])
        XCTAssertEqual(store.items.map(\.id), [id])
        XCTAssertEqual(store.checkedURLs(), [stale])
        XCTAssertTrue(store.accept([stale]))
        XCTAssertEqual(store.items.count, 1)
    }

    @MainActor
    func testPreviewRespectsDimensionsAndThumbnailLimit() async throws {
        let image = try fixture().appendingPathExtension("png")
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 400, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: image)
        let store = ShelfStore()
        let ready = expectation(description: "Image preview with dimensions")
        let observation = store.$items.first { $0.first?.details.contains("800 × 400") == true }
            .sink { _ in ready.fulfill() }
        let discarded = image.appendingPathExtension("png")
        try data.write(to: discarded)
        XCTAssertTrue(store.accept([discarded, image]))
        store.remove(store.items[0].id)
        await fulfillment(of: [ready], timeout: 5)
        observation.cancel()
        XCTAssertEqual(store.items.map(\.url), [image])
        // AppKit backing representations can scale with the active display.
        XCTAssertEqual(store.items.first?.preview.size, NSSize(width: 256, height: 128))
        XCTAssertEqual(try Data(contentsOf: image), data)
    }
}
