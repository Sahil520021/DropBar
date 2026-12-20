import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import DropBar

final class SmartCompressionTests: XCTestCase {
    private func folder() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    // Deterministic fine detail keeps low- and high-quality JPEG lengths distinct.
    // Calibrate byte limits with the host encoder to avoid fixed platform-specific sizes.
    private func photo(_ url: URL, width: Int = 1152, height: Int = 768, rotated: Bool = false) throws {
        let canvas = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let pixels = try XCTUnwrap(canvas.data).assumingMemoryBound(to: UInt8.self)
        var seed: UInt32 = 101
        for i in 0..<(width * height) {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let grain = UInt8(seed >> 25)
            pixels[i * 4] = grain + UInt8((i % width) * 100 / width)
            pixels[i * 4 + 1] = grain + UInt8((i / width) * 100 / height)
            pixels[i * 4 + 2] = grain + 50
        }
        let writer = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.tiff.identifier as CFString, 1, nil))
        let properties = [kCGImagePropertyOrientation: rotated ? 6 : 1] as CFDictionary
        CGImageDestinationAddImage(writer, try XCTUnwrap(canvas.makeImage()), properties)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
    }

    private func verifyJPEG(_ data: Data, width: Int, height: Int, limit: Int64) throws {
        XCTAssertLessThanOrEqual(Int64(data.count), limit)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.jpeg.identifier)
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(decoded.width, width)
        XCTAssertEqual(decoded.height, height)
        XCTAssertEqual(CGImageSourceGetStatusAtIndex(source, 0), .statusComplete)
    }

    func testSmartCanAlwaysMeetTheLockedFloorForGrayscaleImages() throws {
        let directory = try folder()
        for edge in [128, 129, 144, 256, 512] {
            let input = directory.appendingPathComponent("gray-\(edge).tiff")
            let canvas = try XCTUnwrap(CGContext(data: nil, width: edge, height: edge,
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue))
            canvas.setFillColor(gray: 0.7, alpha: 1)
            canvas.fill(CGRect(x: 0, y: 0, width: edge, height: edge))
            let writer = try XCTUnwrap(CGImageDestinationCreateWithURL(
                input as CFURL, UTType.tiff.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(writer, try XCTUnwrap(canvas.makeImage()), nil)
            XCTAssertTrue(CGImageDestinationFinalize(writer))
            let cap = try ImageProcessor.jpegSize(input, quality: 0.1)
            let fixed = try ImageProcessor.fitJPEG(input, maxBytes: cap, keepOriginalDimensions: true)
            let smart = try ImageProcessor.fitJPEG(input, maxBytes: cap, keepOriginalDimensions: false)
            XCTAssertFalse(fixed.resized)
            try verifyJPEG(smart.data, width: smart.width, height: smart.height, limit: cap)
        }
    }

    func testSmartKeepsResolutionWhenThereIsEnoughRoom() throws {
        let file = try folder().appendingPathComponent("wide.tiff")
        try photo(file)
        let limit = try ImageProcessor.jpegSize(file, quality: 0.85)
        let result = try ImageProcessor.fitJPEG(file, maxBytes: limit, keepOriginalDimensions: false)
        XCTAssertFalse(result.resized)
        XCTAssertGreaterThanOrEqual(result.quality, 85)
        try verifyJPEG(result.data, width: 1152, height: 768, limit: limit)
    }

    func testTightLimitImprovesQualityByScalingProportionally() throws {
        let file = try folder().appendingPathComponent("texture.tiff")
        try photo(file)
        let original = try Data(contentsOf: file)
        let limit = try ImageProcessor.jpegSize(file, quality: 0.15)
        let locked = try ImageProcessor.fitJPEG(file, maxBytes: limit, keepOriginalDimensions: true)
        XCTAssertFalse(locked.resized)
        try verifyJPEG(locked.data, width: 1152, height: 768, limit: limit)

        let smart = try ImageProcessor.fitJPEG(file, maxBytes: limit, keepOriginalDimensions: false)
        XCTAssertTrue(smart.resized)
        XCTAssertGreaterThanOrEqual(smart.quality, locked.quality + 20)
        XCTAssertLessThan(smart.width, 1152)
        XCTAssertLessThan(smart.height, 768)
        XCTAssertEqual(Double(smart.height), Double(smart.width) * 2 / 3, accuracy: 1)
        try verifyJPEG(smart.data, width: smart.width, height: smart.height, limit: limit)
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testUnlockingFitsBelowTheFullResolutionFloor() async throws {
        let directory = try folder()
        let file = directory.appendingPathComponent("large.tiff")
        try photo(file)
        let limit = try ImageProcessor.jpegSize(file, quality: 0.10) - 1
        do {
            _ = try await SizeEstimator.shared.plan(.byteLimit(limit), inputs: [file], keepOriginalDimensions: true)
            XCTFail("Locked dimensions must never shrink to bypass a byte limit")
        } catch let error as CompressionPlan.Blocked {
            XCTAssertEqual(error.minimum, limit + 1)
        }
        let plan = try await SizeEstimator.shared.plan(.byteLimit(limit), inputs: [file])
        XCTAssertFalse(plan.keepOriginalDimensions)
        let result = try XCTUnwrap(plan.entries.first)
        XCTAssertTrue(result.resized)
        try verifyJPEG(try XCTUnwrap(result.previewData), width: result.width, height: result.height, limit: limit)
        XCTAssertNotNil(plan.comparison)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["large.tiff"])
    }

    func testPercentagePreviewMatchesSavedBytesAndImpossibleCapProducesNoFile() async throws {
        let directory = try folder()
        let file = directory.appendingPathComponent("image.tiff")
        try photo(file)
        let original = try Data(contentsOf: file)
        let estimator = SizeEstimator.shared
        do {
            _ = try await estimator.plan(.byteLimit(1), inputs: [file])
            XCTFail("An impossible target must not return a larger JPEG")
        } catch let blocked as CompressionPlan.Blocked {
            XCTAssertGreaterThan(blocked.minimum, 1)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["image.tiff"])

        let plan = try await estimator.plan(.reduction(98), inputs: [file])
        let entry = try XCTUnwrap(plan.entries.first)
        XCTAssertTrue(entry.resized)
        var options = ToolOptions()
        options.compression.setPercent(98)
        let job = ProcessingJob(tool: .compress, options: options, inputs: [file], folder: directory, compression: plan)
        let result = try await job.run { _ in }
        let data = try Data(contentsOf: XCTUnwrap(result.urls.first))
        XCTAssertEqual(data, entry.previewData)
        try verifyJPEG(data, width: entry.width, height: entry.height, limit: Int64(original.count) / 50)
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testBatchHonorsEachImageOrientationAndRejectsAStaleLock() async throws {
        let directory = try folder()
        let a = directory.appendingPathComponent("portrait.tiff")
        let b = directory.appendingPathComponent("small.tiff")
        try photo(a, rotated: true)
        try photo(b, width: 320, height: 192)
        let urls = [a, b]
        let originals = try urls.map { try Data(contentsOf: $0) }
        let limit = try ImageProcessor.jpegSize(a, quality: 0.15)
        let plan = try await SizeEstimator.shared.plan(.byteLimit(limit), inputs: urls)
        XCTAssertEqual(plan.entries.map(\.resized), [true, false])
        let portrait = try XCTUnwrap(plan.entries.first)
        XCTAssertEqual(portrait.originalWidth, 768)
        XCTAssertEqual(portrait.originalHeight, 1152)
        XCTAssertEqual(Double(portrait.width), Double(portrait.height) * 2 / 3, accuracy: 1)
        XCTAssertTrue(plan.entries.allSatisfy { $0.previewData == nil })
        var options = ToolOptions()
        options.compression.setLimit(limit)
        XCTAssertFalse(options.compression.keepOriginalDimensions)
        options.compression.keepOriginalDimensions = true
        let stale = ProcessingJob(tool: .compress, options: options, inputs: urls, folder: directory, compression: plan)
        do {
            _ = try await stale.run { _ in }
            XCTFail("A changed dimension lock invalidates the preview")
        } catch ProcessingJob.Problem.changed {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 2)

        options.compression.keepOriginalDimensions = false
        let job = ProcessingJob(tool: .compress, options: options, inputs: urls, folder: directory, compression: plan)
        let result = try await job.run { _ in }
        XCTAssertEqual(result.urls.count, 2)
        XCTAssertEqual(result.sizes, plan.sizes)
        for (url, entry) in zip(result.urls, plan.entries) {
            let data = try Data(contentsOf: url)
            XCTAssertEqual(Int64(data.count), entry.bytes)
            try verifyJPEG(data, width: entry.width, height: entry.height, limit: limit)
        }
        XCTAssertEqual(try urls.map { try Data(contentsOf: $0) }, originals)
    }

    func testCancelledBatchLeavesNoOutputsOrStagingDirectory() async throws {
        let directory = try folder()
        let first = directory.appendingPathComponent("a.tiff")
        let second = directory.appendingPathComponent("b.tiff")
        try photo(first)
        try FileManager.default.copyItem(at: first, to: second)
        let urls = [first, second]
        let limit = try ImageProcessor.jpegSize(first, quality: 0.15)
        let plan = try await SizeEstimator.shared.plan(.byteLimit(limit), inputs: urls)
        var options = ToolOptions()
        options.compression.setLimit(limit)
        let job = ProcessingJob(tool: .compress, options: options, inputs: urls, folder: directory, compression: plan)
        let task = Task {
            try await job.run { progress in
                if progress > 0 && progress < 1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            _ = try await task.value
            XCTFail("Cancellation should stop the batch before publishing")
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(), ["a.tiff", "b.tiff"])
    }
}
