import SwiftUI
import XCTest
@testable import DropBar

final class BatchIntegrationTests: XCTestCase {
    @MainActor
    func testSelectedBatchMovesAndExportsNewReferences() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let destination = root.appendingPathComponent("New folder")
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let files = ["Trip itinerary.txt", "Expenses.csv", "Notes.md"].map { root.appendingPathComponent($0) }
        for file in files { try Data(file.lastPathComponent.utf8).write(to: file) }

        let store = ShelfStore()
        XCTAssertTrue(store.accept(Array(files.prefix(2))))
        XCTAssertTrue(store.accept([files[2]]))
        let ids = store.items.map(\.id)
        store.toggle(ids[1])
        let selection = try XCTUnwrap(store.checkedURLs())
        let mover = try FileMover(sources: selection)
        // Cancelling the picker discards this plan without touching the originals.
        XCTAssertTrue(files.allSatisfy { fm.fileExists(atPath: $0.path) })
        if let output = ProcessInfo.processInfo.environment["DROPBAR_BATCH_PNG"] {
            try snapshot(store: store, to: output)
        }
        let result = await Task.detached { mover.move(to: destination) }.value
        XCTAssertNil(result.issue)
        store.applyMoves(result.moved)
        store.refresh()
        let expected = selection.map { destination.appendingPathComponent($0.lastPathComponent) }
        XCTAssertEqual(store.checkedURLs(), expected)
        XCTAssertEqual(store.dragFiles(from: ids[0])?.map(\.url), expected)
        XCTAssertEqual(store.items.map(\.id), ids)
        XCTAssertEqual(store.items[1].url, files[1])
        XCTAssertTrue(fm.fileExists(atPath: files[1].path))
        for file in expected {
            XCTAssertEqual(try Data(contentsOf: file), Data(file.lastPathComponent.utf8))
        }
        store.remove()
        XCTAssertTrue(expected.allSatisfy { fm.fileExists(atPath: $0.path) })
    }

    @MainActor
    func testReplacedDestinationCannotBeExportedAfterMove() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let destination = root.appendingPathComponent("Destination")
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("Plan.txt")
        try Data("original".utf8).write(to: file)
        let store = ShelfStore()
        XCTAssertTrue(store.accept([file]))
        let result = try FileMover(sources: [file]).move(to: destination)
        let target = try XCTUnwrap(result.moved[file])
        let saved = root.appendingPathComponent("Saved.txt")
        try fm.moveItem(at: target, to: saved)
        try Data("replacement".utf8).write(to: target)
        store.applyMoves(result.moved)
        XCTAssertNil(store.checkedURLs())
        XCTAssertTrue(store.items[0].unavailable)
        XCTAssertTrue(store.locate(store.items[0].id, at: saved))
        XCTAssertEqual(store.checkedURLs(), [saved])
    }

    @MainActor
    func testPanelGrowthIsBounded() async {
        let state = ShelfState()
        state.fileCount = 1
        XCTAssertEqual(state.size, ShelfState.fullSize)
        state.fileCount = 2
        XCTAssertGreaterThan(state.size.height, ShelfState.fullSize.height, "An open original sits below its copy")
        state.listed = true
        let pairHeight = state.size.height
        state.fileCount = 4
        XCTAssertEqual(state.size.height, 262)
        state.fileCount = 6
        let maxHeight = state.size.height
        XCTAssertGreaterThan(maxHeight, pairHeight)
        state.fileCount = 100
        XCTAssertEqual(state.size.height, maxHeight)
        state.compact = true
        XCTAssertEqual(state.size, ShelfState.peekSize)
    }

    @MainActor
    private func snapshot(store: ShelfStore, to path: String) throws {
        let state = ShelfState()
        state.expanded = true
        state.hasNotch = true
        state.fileCount = store.visible.count
        state.listed = store.rows.count > 1
        let actions = ShelfActions(expand: {}, choose: {}, hide: {}, copy: {}, share: {}, reveal: {},
                                   move: {}, locate: { _ in }, remove: { _ in }, clear: {})
        let view = ShelfView(store: store, state: state, actions: actions)
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: state.size)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: path))
    }
}
