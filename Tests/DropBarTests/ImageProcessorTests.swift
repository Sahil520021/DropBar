import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import DropBar

final class ImageProcessorTests: XCTestCase {
    private func directory() throws -> URL {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: base) }
        return base
    }

    private func fixture(_ url: URL, type: UTType = .png, pages: Int = 1, rotated: Bool = false,
                         width: Int = 320, height: Int = 160) throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.4, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL, type.identifier as CFString, pages, nil))
        let options: [CFString: Any] = [kCGImagePropertyOrientation: rotated ? 6 : 1]
        for _ in 0..<pages { CGImageDestinationAddImage(destination, image, options as CFDictionary) }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    private func decoded(_ url: URL, type: UTType, width: Int, height: Int) throws -> CGImage {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, type.identifier)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, width)
        XCTAssertEqual(image.height, height)
        return image
    }

    func testCompressProducesSmallerJPEGWithoutChangingInput() throws {
        let folder = try directory()
        let source = folder.appendingPathComponent("source.tiff")
        let result = folder.appendingPathComponent("compressed.jpg")
        try fixture(source, type: .tiff)
        let original = try Data(contentsOf: source)
        try ImageProcessor.process(source, operation: .compress(quality: 0.72), to: result)
        let jpeg = try decoded(result, type: .jpeg, width: 320, height: 160)
        XCTAssertLessThan(try Data(contentsOf: result).count, original.count)
        XCTAssertEqual(try Data(contentsOf: source), original)

        // The right half was transparent. Its JPEG matte should be white.
        let probe = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
            bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        probe.draw(jpeg, in: CGRect(x: -240, y: -80, width: 320, height: 160))
        let pixel = try XCTUnwrap(probe.data).assumingMemoryBound(to: UInt8.self)
        for component in 0...2 { XCTAssertGreaterThan(pixel[component], 245) }
    }

    func testConversionFormatsAndResizePreserveOrientedDimensions() throws {
        let folder = try directory()
        let input = folder.appendingPathComponent("portrait.jpg")
        try fixture(input, type: .jpeg, rotated: true)
        for (format, type) in [("png", UTType.png), ("heic", .heic), ("jpg", .jpeg)] {
            let result = folder.appendingPathComponent("result." + format)
            try ImageProcessor.process(input, operation: .convert(format: format), to: result)
            _ = try decoded(result, type: type, width: 160, height: 320)
        }

        let resized = folder.appendingPathComponent("smaller.png")
        try ImageProcessor.process(input, operation: .resize(maxPixel: 120), to: resized)
        _ = try decoded(resized, type: .png, width: 60, height: 120)
    }

    func testResizePreservesTransparencyAndDoesNotUpscale() throws {
        let folder = try directory()
        let input = folder.appendingPathComponent("small.png")
        let result = folder.appendingPathComponent("resized.png")
        try fixture(input)
        try ImageProcessor.process(input, operation: .resize(maxPixel: 600), to: result)
        let image = try decoded(result, type: .png, width: 320, height: 160)
        XCTAssertTrue([.first, .last, .premultipliedFirst, .premultipliedLast].contains(image.alphaInfo))
    }

    func testRefusesLargerCompressionOverwriteAndInvalidSettings() throws {
        let folder = try directory()
        let input = folder.appendingPathComponent("icon.png")
        let output = folder.appendingPathComponent("output.jpg")
        try fixture(input, width: 2, height: 2)
        for operation in [ImageProcessor.Operation.compress(quality: 0.8), .compress(quality: .nan),
                          .resize(maxPixel: 0), .convert(format: "mp4")] {
            XCTAssertThrowsError(try ImageProcessor.process(input, operation: operation, to: output))
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        }

        let original = try Data(contentsOf: input)
        XCTAssertThrowsError(try ImageProcessor.process(input, operation: .convert(format: "jpg"), to: input))
        XCTAssertEqual(try Data(contentsOf: input), original)
    }

    func testResizeHEICInput() throws {
        let folder = try directory()
        let source = folder.appendingPathComponent("phone.heic")
        let resized = folder.appendingPathComponent("resized.png")
        try fixture(source, type: .heic)
        try ImageProcessor.process(source, operation: .resize(maxPixel: 128), to: resized)
        _ = try decoded(resized, type: .png, width: 128, height: 64)
    }

    func testCancellationLeavesNoOutput() async throws {
        let folder = try directory()
        let source = folder.appendingPathComponent("source.png")
        let output = folder.appendingPathComponent("output.jpg")
        try fixture(source)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try ImageProcessor.process(source, operation: .convert(format: "jpg"), to: output)
        }
        do {
            try await task.value
            XCTFail("Cancelled processing unexpectedly succeeded")
        } catch is CancellationError {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testInvalidInputAndMultiPageImageProduceNoOutput() throws {
        let folder = try directory()
        let source = folder.appendingPathComponent("source.tiff")
        let result = folder.appendingPathComponent("output.png")
        try Data("not an image".utf8).write(to: source)
        XCTAssertThrowsError(try ImageProcessor.process(source, operation: .resize(maxPixel: 10), to: result))
        try fixture(source, type: .tiff, pages: 2)
        XCTAssertThrowsError(try ImageProcessor.process(source, operation: .convert(format: "png"), to: result))
        XCTAssertFalse(FileManager.default.fileExists(atPath: result.path))
    }
}

extension ImageProcessorTests {
    func testByteTargetKeepsBestTestedLevelAndPreservesSource() throws {
        let folder = try directory()
        let image = folder.appendingPathComponent("texture.tiff")
        let context = try XCTUnwrap(CGContext(data: nil, width: 320, height: 160,
            bitsPerComponent: 8, bytesPerRow: 1_280, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        for index in 0..<(320 * 160) {
            pixels[index * 4] = UInt8(truncatingIfNeeded: index * 13)
            pixels[index * 4 + 1] = UInt8(truncatingIfNeeded: index * 71)
            pixels[index * 4 + 2] = UInt8(truncatingIfNeeded: index * 23)
        }
        let writer = try XCTUnwrap(CGImageDestinationCreateWithURL(image as CFURL, UTType.tiff.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(writer, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        let original = try Data(contentsOf: image)
        let cap = try ImageProcessor.jpegSize(image, quality: 0.65)
        let result = try ImageProcessor.fitJPEG(image, maxBytes: cap)
        XCTAssertLessThanOrEqual(Int64(result.data.count), cap)
        XCTAssertLessThan(result.data.count, original.count)
        XCTAssertTrue((10..<100).contains(result.quality))
        let actualLevel = Double(result.quality) / 100
        XCTAssertEqual(try ImageProcessor.jpegSize(image, quality: actualLevel), Int64(result.data.count))
        XCTAssertGreaterThan(try ImageProcessor.jpegSize(image, quality: Double(result.quality + 1) / 100), cap)
        let saved = folder.appendingPathComponent("copy.jpg")
        try result.data.write(to: saved)
        _ = try decoded(saved, type: .jpeg, width: 320, height: 160)
        XCTAssertEqual(try Data(contentsOf: image), original)
    }

    func testByteTargetRespectsExactFloorAndRejectsOneByteLess() throws {
        let folder = try directory()
        let image = folder.appendingPathComponent("portrait.tiff")
        try fixture(image, type: .tiff, rotated: true)
        let floor = try ImageProcessor.jpegSize(image, quality: 0.1)
        XCTAssertThrowsError(try ImageProcessor.fitJPEG(image, maxBytes: floor - 1)) { error in
            let failed = error as? ImageProcessor.CannotFit
            XCTAssertEqual(failed?.minimumBytes, floor)
            XCTAssertEqual(failed?.longestEdge, 320)
        }
        let fit = try ImageProcessor.fitJPEG(image, maxBytes: floor)
        XCTAssertLessThanOrEqual(Int64(fit.data.count), floor)
        XCTAssertEqual(fit.longestEdge, 320)
        let saved = folder.appendingPathComponent("portrait.jpg")
        try fit.data.write(to: saved)
        _ = try decoded(saved, type: .jpeg, width: 160, height: 320)
    }

    func testGenerousTargetUsesHighestQualityButNeverIncreasesBytes() throws {
        let folder = try directory()
        let image = folder.appendingPathComponent("large.tiff")
        try fixture(image, type: .tiff)
        let result = try ImageProcessor.fitJPEG(image, maxBytes: .max)
        XCTAssertEqual(result.quality, 100)
        XCTAssertLessThan(result.data.count, try Data(contentsOf: image).count)
        let tiny = folder.appendingPathComponent("tiny.png")
        try fixture(tiny, width: 2, height: 2)
        XCTAssertThrowsError(try ImageProcessor.fitJPEG(tiny, maxBytes: .max)) { error in
            XCTAssertTrue(error is ImageProcessor.CannotFit)
        }
        XCTAssertThrowsError(try ImageProcessor.fitJPEG(image, maxBytes: 0))
        XCTAssertThrowsError(try ImageProcessor.fitJPEG(image, maxBytes: -1))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
    }

    func testCancelledTargetSearchIsNotReportedAsAnImpossibleFit() async throws {
        let folder = try directory()
        let image = folder.appendingPathComponent("source.tiff")
        try fixture(image, type: .tiff)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try ImageProcessor.fitJPEG(image, maxBytes: 1)
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled search unexpectedly succeeded")
        } catch is CancellationError {}
    }
}
