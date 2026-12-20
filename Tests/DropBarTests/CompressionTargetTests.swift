import SwiftUI
import XCTest
@testable import DropBar

final class CompressionTargetTests: XCTestCase {
    func testPercentageMeasuresBytesRemoved() {
        XCTAssertEqual(CompressionTarget.reduction(30).limit(for: 138_300), 96_810)
        XCTAssertEqual(CompressionTarget.reduction(65).limit(for: 138_300), 48_405)
        XCTAssertEqual(CompressionTarget.reduction(50).limit(for: 1001), 500)
        XCTAssertEqual(CompressionTarget.reduction(1).limit(for: 99), 98)
    }

    func testSwitchModesRetainsExactLimitUntilSliderChanges() {
        var draft = TargetDraft()
        draft.setLimit(200_000)
        draft.showPercentage(original: 415_676)
        XCTAssertEqual(draft.target, .reduction(52))
        draft.mode = .size
        XCTAssertEqual(draft.target, .byteLimit(200_000))
        draft.showPercentage(original: 415_676)
        draft.setPercent(35)
        XCTAssertTrue(draft.amount.isEmpty)
        XCTAssertEqual(draft.target?.limit(for: 415_676), 270_189)
    }

    func testDecimalFileSizeInput() {
        var draft = TargetDraft(mode: .size, amount: "0.125", unit: .mb)
        XCTAssertEqual(draft.target, .byteLimit(125_000))
        draft.unit = .kb
        XCTAssertEqual(draft.target, .byteLimit(125))
        draft.amount = "96,81"
        XCTAssertEqual(draft.target, .byteLimit(96_810))
        for value in ["", "0", "0.0001", "-2", "1e2", "12.4.6", String(repeating: "9", count: 64)] {
            draft.amount = value
            XCTAssertNil(draft.target)
        }
        for value: Int64 in [1, 96_810, 1_241_737, 4_000_000] {
            draft.setLimit(value)
            XCTAssertEqual(draft.target, .byteLimit(value))
        }
    }

    @MainActor
    func testAlreadyFittingImagesAreSkippedAndChangedInputBlocked() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = folder.appendingPathComponent("Small.tiff")
        let b = folder.appendingPathComponent("Big.tiff")
        for (file, side) in [(a, 20.0), (b, 400.0)] {
            let mark = ImageRenderer(content: PaperMark().frame(width: side, height: side))
            try XCTUnwrap(mark.nsImage?.tiffRepresentation).write(to: file)
        }
        let estimator = SizeEstimator.shared
        let small = try await estimator.plan(.byteLimit(100_000), inputs: [a])
        XCTAssertTrue(small.entries.isEmpty)
        XCTAssertEqual(small.skipped, 1)
        let batch = try await estimator.plan(.byteLimit(100_000), inputs: [a,b])
        XCTAssertEqual(batch.entries.map(\.url), [b])
        XCTAssertEqual(batch.skipped, 1)
        var options = ToolOptions()
        options.compression.setLimit(100_000)
        let work = ProcessingJob(tool: .compress, options: options, inputs: [b], folder: folder, compression: batch)
        let smallBytes = try Data(contentsOf: a)
        try Data(repeating: 1, count: 200_000).write(to: a)
        do {
            _ = try await work.run { _ in }
            XCTFail("A skipped input grew beyond the limit")
        } catch ProcessingJob.Problem.changed {}
        try smallBytes.write(to: a)
        let fresh = try await estimator.plan(.byteLimit(100_000), inputs: [a,b])
        let retry = ProcessingJob(tool: .compress, options: options, inputs: [b], folder: folder, compression: fresh)
        try Data("new content".utf8).write(to: b)
        do {
            _ = try await retry.run { _ in }
            XCTFail("A stale preview cannot be saved")
        } catch ProcessingJob.Problem.changed {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
    }

    func testCancellationBeforeTrial() async throws {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await SizeEstimator.shared.plan(.reduction(30), inputs: [URL(fileURLWithPath: "/fixture.png")])
        }
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError {}
    }
}
