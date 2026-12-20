import Foundation
import XCTest
@testable import DropBar

final class FileMoverTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!
    private var target: URL!

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        target = root.appendingPathComponent("Target", isDirectory: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try fm.removeItem(at: root)
    }

    private func write(_ path: String, _ value: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(value.utf8).write(to: url)
        return url
    }

    func testBatchFollowsNewURLsAndLeavesUnselectedFile() throws {
        let one = try write("First/Plan #1.txt", "a")
        let two = try write("Second/Résumé.txt", "b")
        let kept = try write("First/Keep", "c")
        let plan = try FileMover(sources: [one, two])
        // No mutation until the destination is confirmed.
        XCTAssertEqual(try Data(contentsOf: one), Data("a".utf8))
        XCTAssertEqual(try Data(contentsOf: two), Data("b".utf8))
        let result = plan.move(to: target)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.moved.count, 2)
        for (file, bytes) in [(one, "a"), (two, "b")] {
            XCTAssertFalse(fm.fileExists(atPath: file.path))
            let moved = try XCTUnwrap(result.moved[file])
            XCTAssertEqual(moved, target.appendingPathComponent(file.lastPathComponent))
            XCTAssertEqual(try Data(contentsOf: moved), Data(bytes.utf8))
        }
        XCTAssertEqual(try Data(contentsOf: kept), Data("c".utf8))
    }

    func testExistingAndDuplicateNamesDoNotMoveEarlierItems() throws {
        let one = try write("First/a", "one")
        let two = try write("Second/b", "two")
        let three = try write("Third/b", "three")
        let duplicate = try FileMover(sources: [one, two, three]).move(to: target)
        XCTAssertTrue(duplicate.moved.isEmpty)
        XCTAssertNotNil(duplicate.issue)
        let existing = try write("Target/b", "existing")
        let collision = try FileMover(sources: [one, two]).move(to: target)
        XCTAssertTrue(collision.moved.isEmpty)
        XCTAssertNotNil(collision.issue)
        XCTAssertEqual(try Data(contentsOf: existing), Data("existing".utf8))
        XCTAssertEqual(try Data(contentsOf: one), Data("one".utf8))
        XCTAssertEqual(try Data(contentsOf: two), Data("two".utf8))
    }

    func testRejectsSameFolderAndUnsafeTargets() throws {
        let one = try write("a", "one")
        let plan = try FileMover(sources: [one])
        let link = root.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: target)
        for destination in [root!, link, one, root.appendingPathComponent("absent")] {
            let result = plan.move(to: destination)
            XCTAssertTrue(result.moved.isEmpty)
            XCTAssertNotNil(result.issue)
        }
        XCTAssertEqual(try Data(contentsOf: one), Data("one".utf8))
    }

    func testRejectsDisappearedAndReplacedFiles() throws {
        let one = try write("a", "one")
        let two = try write("b", "two")
        let plan = try FileMover(sources: [one, two])
        let saved = root.appendingPathComponent("saved")
        try fm.moveItem(at: two, to: saved)
        XCTAssertTrue(plan.move(to: target).moved.isEmpty)
        _ = try write("b", "replacement")
        XCTAssertTrue(plan.move(to: target).moved.isEmpty)
        XCTAssertEqual(try Data(contentsOf: one), Data("one".utf8))
        XCTAssertEqual(try Data(contentsOf: saved), Data("two".utf8))
        XCTAssertEqual(try Data(contentsOf: two), Data("replacement".utf8))
    }

    func testRefusesLinksDirectoriesAndEmptySelection() throws {
        let one = try write("a", "one")
        let link = root.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: one)
        XCTAssertThrowsError(try FileMover(sources: []))
        XCTAssertThrowsError(try FileMover(sources: [link]))
        XCTAssertThrowsError(try FileMover(sources: [target]))
        let occupied = target.appendingPathComponent("a")
        try fm.createSymbolicLink(at: occupied, withDestinationURL: root.appendingPathComponent("missing"))
        let result = try FileMover(sources: [one]).move(to: target)
        XCTAssertTrue(result.moved.isEmpty)
        XCTAssertNotNil(result.issue)
        XCTAssertEqual(try Data(contentsOf: one), Data("one".utf8))
    }

    func testReportsPartialMoveIfSecondRenameFails() throws {
        guard getuid() != 0 else { throw XCTSkip("Requires regular file permissions") }
        let one = try write("First/a", "one")
        let two = try write("Second/b", "two")
        let parent = two.deletingLastPathComponent()
        let plan = try FileMover(sources: [one, two])
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: parent.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path) }
        let result = plan.move(to: target)
        XCTAssertEqual(result.moved.count, 1)
        XCTAssertTrue(result.issue?.contains("1 of 2") == true)
        let moved = try XCTUnwrap(result.moved[one])
        XCTAssertEqual(try Data(contentsOf: moved), Data("one".utf8))
        XCTAssertEqual(try Data(contentsOf: two), Data("two".utf8))
    }
}
