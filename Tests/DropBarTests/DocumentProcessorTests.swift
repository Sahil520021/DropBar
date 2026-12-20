import XCTest
import PDFKit
import ImageIO
import UniformTypeIdentifiers
@testable import DropBar

final class DocumentProcessorTests: XCTestCase {
    private let manager = FileManager.default
    private var root: URL!
    private var stage: URL!

    override func setUpWithError() throws {
        root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        stage = root.appendingPathComponent("Private stage", isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try manager.removeItem(at: root) }

    private func process(_ files: [URL], _ operation: DocumentProcessor.Operation) throws -> [URL] {
        try DocumentProcessor.process(files, operation: operation, in: stage) { _ in }
    }

    private func pdf(_ name: String, widths: [Int]) throws -> URL {
        let url = root.appendingPathComponent(name)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: nil, nil))
        for width in widths {
            var bounds = CGRect(x: 0, y: 0, width: width, height: 48)
            context.beginPage(mediaBox: &bounds)
            context.setFillColor(red: 0.9, green: 0.1, blue: 0.2, alpha: 1)
            context.fill(bounds)
            context.endPage()
        }
        context.closePDF()
        return url
    }

    private func jpeg(_ name: String, orientation: Int) throws -> URL {
        let url = root.appendingPathComponent(name)
        let context = try XCTUnwrap(CGContext(data: nil, width: 80, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 80, height: 40))
        let writer = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(writer, try XCTUnwrap(context.makeImage()),
                                   [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        return url
    }

    func testMergeKeepsPageOrderAndOriginals() throws {
        let a = try pdf("A.pdf", widths: [60, 75])
        let b = try pdf("B.pdf", widths: [32])
        let before = try [a, b].map { try Data(contentsOf: $0) }
        let output = try XCTUnwrap(process([b, a], .mergePDF).first)
        let merged = try XCTUnwrap(CGPDFDocument(output as CFURL))
        XCTAssertEqual(merged.numberOfPages, 3)
        XCTAssertEqual((1...3).compactMap { merged.page(at: $0)?.getBoxRect(.mediaBox).width }, [32, 60, 75])
        XCTAssertEqual(try [a, b].map { try Data(contentsOf: $0) }, before)
    }

    func testImagesBecomeOrderedUprightPages() throws {
        let portrait = try jpeg("Portrait.jpg", orientation: 6)
        let landscape = try jpeg("Landscape.jpg", orientation: 1)
        let output = try XCTUnwrap(process([portrait, landscape], .imagesToPDF).first)
        let result = try XCTUnwrap(CGPDFDocument(output as CFURL))
        XCTAssertEqual(result.numberOfPages, 2)
        XCTAssertEqual(result.page(at: 1)?.getBoxRect(.mediaBox).size, CGSize(width: 40, height: 80))
        XCTAssertEqual(result.page(at: 2)?.getBoxRect(.mediaBox).size, CGSize(width: 80, height: 40))
    }

    func testPDFExportDecodesColorsAndPageRotation() throws {
        let pdf = try pdf("A.pdf", widths: [60, 72])
        let source = try XCTUnwrap(PDFDocument(url: pdf))
        source.page(at: 1)?.rotation = 90
        let rotated = root.appendingPathComponent("Rotated.pdf")
        XCTAssertTrue(source.write(to: rotated))
        let urls = try process([rotated], .pdfToImages)
        XCTAssertEqual(urls.map(\.lastPathComponent), ["Page 001.png", "Page 002.png"])
        for (index, url) in urls.enumerated() {
            let raster = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            XCTAssertEqual(CGImageSourceGetType(raster) as String?, "public.png")
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(raster, 0, nil))
            XCTAssertEqual(image.width, index == 0 ? 120 : 96)
            XCTAssertEqual(image.height, index == 0 ? 96 : 144)
            let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let pixel = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            XCTAssertGreaterThan(pixel[0], 185)
            XCTAssertLessThan(pixel[1], 60)
        }
    }

    func testCompressedScanPreservesDisplayedDimensionsOrderAndOrientation() throws {
        let url = root.appendingPathComponent("Scans.pdf")
        let pdf = try XCTUnwrap(CGContext(url as CFURL, mediaBox: nil, nil))
        let raster = try XCTUnwrap(CGContext(data: nil, width: 1_200, height: 750, bitsPerComponent: 8,
            bytesPerRow: 4_800, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        // A deterministic high-resolution pattern with a red top and blue bottom.
        let bytes = try XCTUnwrap(raster.data).assumingMemoryBound(to: UInt8.self)
        for y in 0..<750 {
            for x in 0..<1_200 {
                let offset = (y * 1_200 + x) * 4
                bytes[offset] = y < 375 ? 230 : 20
                bytes[offset + 1] = UInt8((x * y) % 91)
                bytes[offset + 2] = y < 375 ? 20 : 230
            }
        }
        let image = try XCTUnwrap(raster.makeImage())
        for _ in 0..<2 {
            var rect = CGRect(x: 0, y: 0, width: 240, height: 150)
            pdf.beginPage(mediaBox: &rect)
            pdf.draw(image, in: rect)
            pdf.endPage()
        }
        pdf.closePDF()
        let source = try XCTUnwrap(PDFDocument(url: url))
        source.page(at: 1)?.rotation = 90
        let input = root.appendingPathComponent("Rotated.pdf")
        XCTAssertTrue(source.write(to: input))
        let original = try Data(contentsOf: input)
        let estimate = try DocumentProcessor.estimatedScanSize(input)
        let result = try XCTUnwrap(process([input], .compressPDF).first)
        XCTAssertEqual(Double(estimate), Double(try Data(contentsOf: result).count), accuracy: 1024)
        XCTAssertEqual(try Data(contentsOf: input), original)
        XCTAssertLessThan(try Data(contentsOf: result).count, original.count)
        let compressed = try XCTUnwrap(PDFDocument(url: result))
        XCTAssertEqual(compressed.pageCount, 2)
        for index in 0..<2 {
            let page = try XCTUnwrap(compressed.page(at: index))
            let size = index == 0 ? CGSize(width: 240, height: 150) : CGSize(width: 150, height: 240)
            XCTAssertEqual(page.bounds(for: .mediaBox).size, size)
            XCTAssertEqual(page.rotation, 0)
            let reference = try XCTUnwrap(source.page(at: index))
            // Compare opposite corners, avoiding interpolation at the midline.
            let sample: (PDFPage) throws -> [Bool] = { page in
                let bitmap = try XCTUnwrap(CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                    bitsPerComponent: 8, bytesPerRow: Int(size.width) * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
                page.draw(with: .cropBox, to: bitmap)
                let pixel = try XCTUnwrap(bitmap.data).assumingMemoryBound(to: UInt8.self)
                return [20, Int(size.width * size.height) - 21].map { pixel[$0 * 4] > pixel[$0 * 4 + 2] }
            }
            let expected = try sample(reference)
            XCTAssertNotEqual(expected.first, expected.last)
            XCTAssertEqual(try sample(page), expected)
        }
    }

    func testCompactPDFDoesNotReportLargerCopyAsSuccess() throws {
        let tiny = try pdf("Tiny.pdf", widths: [50])
        let before = try Data(contentsOf: tiny)
        XCTAssertThrowsError(try process([tiny, tiny], .compressPDF))
        XCTAssertThrowsError(try process([tiny], .compressPDF)) { error in
            XCTAssertTrue(error.localizedDescription.contains("smaller"))
        }
        XCTAssertEqual(try Data(contentsOf: tiny), before)
    }

    func testZIPPreservesBytesAndUsesUniqueFlatNames() throws {
        let nested = root.appendingPathComponent("Sensitive folder", isDirectory: true)
        try manager.createDirectory(at: nested, withIntermediateDirectories: false)
        let a = root.appendingPathComponent("Notes.txt")
        let b = nested.appendingPathComponent("Notes.txt")
        let c = root.appendingPathComponent("-option [3].txt")
        let inputs = [a, b, c]
        for (index, file) in inputs.enumerated() { try Data("value \(index)".utf8).write(to: file) }
        let archive = try XCTUnwrap(process(inputs, .zip).first)
        let destination = root.appendingPathComponent("Expanded")
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        task.arguments = ["-q", archive.path, "-d", destination.path]
        try task.run()
        task.waitUntilExit()
        XCTAssertEqual(task.terminationStatus, 0)
        let names = ["Notes.txt", "Notes (2).txt", "-option [3].txt"]
        XCTAssertEqual(Set(try manager.contentsOfDirectory(atPath: destination.path)), Set(names))
        for (index, name) in names.enumerated() {
            XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent(name)), try Data(contentsOf: inputs[index]))
        }
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: stage.path), [archive.lastPathComponent])
    }

    func testEncryptedPDFAndInvalidImageAreRejected() throws {
        let source = try pdf("source.pdf", widths: [42])
        let encrypted = root.appendingPathComponent("protected.pdf")
        let document = try XCTUnwrap(PDFDocument(url: source))
        XCTAssertTrue(document.write(to: encrypted, withOptions: [
            .ownerPasswordOption: UUID().uuidString, .userPasswordOption: UUID().uuidString
        ]))
        XCTAssertTrue(try XCTUnwrap(PDFDocument(url: encrypted)).isEncrypted)
        XCTAssertThrowsError(try process([encrypted], .pdfToImages))
        XCTAssertThrowsError(try process([encrypted], .compressPDF))
        XCTAssertThrowsError(try process([source, encrypted], .mergePDF))
        XCTAssertThrowsError(try process([source], .imagesToPDF))
    }

    func testInvalidInputAndOccupiedStageFailWithoutOverwrite() throws {
        let broken = root.appendingPathComponent("bad.pdf")
        let bytes = Data("not a document".utf8)
        try bytes.write(to: broken)
        XCTAssertThrowsError(try process([broken], .pdfToImages))
        XCTAssertThrowsError(try process([broken], .mergePDF))
        XCTAssertThrowsError(try process([root], .zip))
        XCTAssertThrowsError(try process([], .zip))
        let occupied = stage.appendingPathComponent("Archive.zip")
        try bytes.write(to: occupied)
        XCTAssertThrowsError(try process([broken], .zip))
        XCTAssertEqual(try Data(contentsOf: occupied), bytes)
        XCTAssertEqual(try Data(contentsOf: broken), bytes)
    }

    func testCancelledArchiveDoesNotLeaveStagedCopies() async throws {
        let file = root.appendingPathComponent("Large file.bin")
        try Data(repeating: 0xaa, count: 2_000_000).write(to: file)
        let directory = try XCTUnwrap(stage)
        let task = Task.detached {
            try DocumentProcessor.process([file], operation: .zip, in: directory) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            XCTAssertTrue(try manager.contentsOfDirectory(atPath: directory.path).isEmpty)
            XCTAssertEqual(try Data(contentsOf: file).count, 2_000_000)
        }
    }

    func testCancelledCompressionStopsBeforeSecondPage() async throws {
        let input = try pdf("Cancel.pdf", widths: [50, 70])
        let original = try Data(contentsOf: input)
        let directory = try XCTUnwrap(stage)
        let task = Task.detached {
            try DocumentProcessor.process([input], operation: .compressPDF, in: directory) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            XCTAssertEqual(try Data(contentsOf: input), original)
        }
    }

    func testCancellationStopsMultiPageExport() async throws {
        let input = try pdf("Source.pdf", widths: [50, 70, 90])
        let directory = try XCTUnwrap(stage)
        let task = Task.detached {
            try DocumentProcessor.process([input], operation: .pdfToImages, in: directory) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: directory.path), ["Page 001.png"])
        }
    }
}
