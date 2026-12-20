import SwiftUI
import XCTest
@testable import DropBar

final class ContextToolTests: XCTestCase {
    private func tools(_ names: String...) -> [ContextTool] {
        ContextTool.available(for: names.map { URL(fileURLWithPath: "/sample/" + $0) })
    }

    func testSavingsInMBAndSmallAmounts() {
        XCTAssertEqual(SizeChange.format(2_000_000), "2 MB")
        XCTAssertEqual(SizeChange(input: 8_000_000, output: 2_000_000).summary, "6 MB smaller (75%)")
        XCTAssertEqual(SizeChange(input: 100, output: 105).summary, "5 B larger (5%)")
        XCTAssertEqual(SizeChange(input: 100, output: 100).summary, "No savings")
        XCTAssertEqual(SizeChange(input: 10_000, output: 9_999).summary, "1 B smaller (<1%)")
    }

    func testCancelledJobNeverCommitsOutputs() async throws {
        let folder = try fixture()
        let file = folder.appendingPathComponent("Note.txt")
        try Data("Original".utf8).write(to: file)
        let zip = ProcessingJob(tool: .zip, options: ToolOptions(), inputs: [file], folder: folder)
        let task = Task {
            try await zip.run { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do { _ = try await task.value; XCTFail("Unexpected ZIP") } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["Note.txt"])
    }

    @MainActor
    func testReplacingOneResultRejectsTheWholeGroupBeforeSelection() async throws {
        let folder = try fixture()
        let mark = ImageRenderer(content: PaperMark().frame(width: 320, height: 320))
        let files = ["One.tiff", "Two.tiff"].map { folder.appendingPathComponent($0) }
        let data = try XCTUnwrap(mark.nsImage?.tiffRepresentation)
        for url in files { try data.write(to: url) }
        let store = ShelfStore()
        XCTAssertTrue(store.accept(files))
        let job = ProcessingJob(tool: .resize, options: ToolOptions(), inputs: files, folder: folder)
        let output = try await job.run { _ in }
        let second = try XCTUnwrap(output.urls.last)
        try FileManager.default.moveItem(at: second, to: folder.appendingPathComponent("original.png"))
        try Data("replacement".utf8).write(to: second)
        XCTAssertFalse(store.acceptOutput(output))
        XCTAssertEqual(store.items.map(\.url), files)
        XCTAssertEqual(store.checkedURLs(), files)
        let retry = try await job.run { _ in }
        XCTAssertTrue(store.acceptOutput(retry))
        XCTAssertEqual(store.checkedURLs(), retry.urls)
    }

    @MainActor
    func testBatchEstimateFlagsImageThatWillGrow() async throws {
        let folder = try fixture()
        let a = folder.appendingPathComponent("Large.tiff")
        let b = folder.appendingPathComponent("Tiny.png")
        let mark = ImageRenderer(content: PaperMark().frame(width: 512, height: 512))
        try XCTUnwrap(mark.nsImage?.tiffRepresentation).write(to: a)
        let swatch = ImageRenderer(content: Color.red.frame(width: 3, height: 3))
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(swatch.cgImage))
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: b)
        do {
            _ = try await SizeEstimator.shared.plan(.reduction(30), inputs: [a,b])
            XCTFail("The estimate must flag a growing batch member")
        } catch let error as CompressionPlan.Blocked {
            XCTAssertEqual(error.name, "Tiny.png")
            XCTAssertGreaterThan(error.minimum, error.original)
            XCTAssertEqual(error.achievableReduction, 0)
        }
    }

    @MainActor
    func testSuggestedQualityActuallyReducesSizeAndLeavesTheInputAlone() async throws {
        let directory = try fixture()
        let file = directory.appendingPathComponent("Photo.png")
        let width = 320
        let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: width,
            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: width * 3, bitsPerPixel: 24))
        let pixels = try XCTUnwrap(image.bitmapData)
        for y in 0..<width {
            for x in 0..<width {
                let stripe = (x / 6 + y / 6).isMultiple(of: 2)
                let offset = (y * width + x) * 3
                pixels[offset] = stripe ? 80 : 165
                pixels[offset + 1] = stripe ? 30 : 145
                pixels[offset + 2] = stripe ? 220 : 255
            }
        }
        var original = try XCTUnwrap(image.representation(using: .png, properties: [:]))
        try original.write(to: file)
        let low = try ImageProcessor.jpegSize(file, quality: 0.65)
        let high = try ImageProcessor.jpegSize(file, quality: 0.75)
        // Pad this synthetic PNG to put its byte count between the two encodes.
        let target = Int((low + high) / 2)
        XCTAssertGreaterThan(target, original.count)
        original.append(Data(repeating: 0, count: max(0, target - original.count)))
        try original.write(to: file)
        let estimator = SizeEstimator.shared
        let requested = CompressionTarget.byteLimit(low)
        let suggestion = try await estimator.plan(requested, inputs: [file])
        let entry = try XCTUnwrap(suggestion.entries.first)
        XCTAssertGreaterThanOrEqual(entry.quality, 65)
        XCTAssertLessThan(entry.quality, 75)
        XCTAssertLessThanOrEqual(entry.bytes, low)
        XCTAssertLessThan(entry.bytes, suggestion.sizes.input)
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["Photo.png"])
    }

    func testCompletionIsReportedOnlyAfterPublish() async throws {
        let folder = try fixture()
        let file = folder.appendingPathComponent("Note.txt")
        try Data("test".utf8).write(to: file)
        let job = ProcessingJob(tool: .zip, options: ToolOptions(), inputs: [file], folder: folder)
        let output = folder.appendingPathComponent("Archive.zip")
        let complete = expectation(description: "Published")
        _ = try await job.run { value in
            if value == 1 {
                XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
                complete.fulfill()
            }
        }
        await fulfillment(of: [complete], timeout: 1)
    }

    func testSelectionDrivesTools() {
        XCTAssertEqual(tools(), [])
        XCTAssertEqual(tools("IMG.JPG", "small.heic"), [.compress, .convert, .resize, .imagesToPDF, .zip])
        XCTAssertEqual(tools("one.pdf"), [.compressPDF, .pdfToImages, .zip])
        XCTAssertEqual(tools("one.pdf", "two.PDF"), [.mergePDF, .zip])
        XCTAssertEqual(tools("clip.MOV"), [.compressVideo, .mp4, .audio, .zip])
        XCTAssertEqual(tools("intro.aiff", "outro.mp3"), [.m4a, .zip])
        XCTAssertEqual(tools("image.png", "text.txt"), [.zip])
        XCTAssertEqual(tools("no extension"), [.zip])
    }

    func testOnlyVisibleZonesInvokeActions() {
        for height in [204, 272, 332] {
            let size = CGSize(width: 452, height: height)
            func resolve(_ x: Int, _ fromBottom: Int) -> DropChoice {
                DropChoice.resolve(point: CGPoint(x: x, y: height - fromBottom), size: size, primary: .compress)
            }
            XCTAssertEqual(resolve(90, 42), .process(.compress))
            XCTAssertEqual(resolve(225, 42), .share)
            XCTAssertEqual(resolve(365, 42), .move)
            XCTAssertEqual(resolve(225, 82), .collect)
            XCTAssertEqual(resolve(365, 10), .collect)
            XCTAssertEqual(resolve(155, 45), .collect)
        }
    }

    private func fixture() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    @MainActor
    func testDirectDropDoesNotIncludePreviousSelection() async throws {
        let folder = try fixture()
        let a = folder.appendingPathComponent("a.txt")
        let b = folder.appendingPathComponent("b.txt")
        try Data("a".utf8).write(to: a)
        try Data("b".utf8).write(to: b)
        let store = ShelfStore()
        XCTAssertTrue(store.accept([a]))
        XCTAssertTrue(store.accept([b], selectingOnlyIncoming: true))
        XCTAssertEqual(store.checkedURLs(), [b])
        XCTAssertEqual(store.items.map(\.url), [a, b])
        XCTAssertFalse(store.accept([folder], selectingOnlyIncoming: true))
        XCTAssertEqual(store.checkedURLs(), [b])
    }

    func testArchiveCollisionAndCorruptBatchPreserveUserFiles() async throws {
        let folder = try fixture()
        let a = folder.appendingPathComponent("a.txt")
        let b = folder.appendingPathComponent("Archive.zip")
        let bytes = Data("untouched".utf8)
        try bytes.write(to: a)
        try bytes.write(to: b)
        let zip = ProcessingJob(tool: .zip, options: ToolOptions(), inputs: [a], folder: folder)
        let estimate = try await SizeEstimator.shared.estimate(.zip, inputs: [a])
        XCTAssertEqual(estimate.input, Int64(bytes.count))
        XCTAssertGreaterThan(estimate.output, estimate.input)
        let result = try await zip.run { _ in }
        XCTAssertEqual(result.urls.first?.lastPathComponent, "Archive 2.zip")
        XCTAssertEqual(try Data(contentsOf: b), bytes)
        XCTAssertEqual(try Data(contentsOf: a), bytes)

        let bad = folder.appendingPathComponent("broken.jpg")
        try bytes.write(to: bad)
        do {
            _ = try await ProcessingJob(tool: .resize, options: ToolOptions(), inputs: [bad], folder: folder).run { _ in }
            XCTFail("Invalid image accepted")
        } catch { XCTAssertFalse(error is CancellationError) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 4)
    }

    @MainActor
    func testBatchAndComparison() async throws {
        let folder = try fixture()
        let file = folder.appendingPathComponent("Sunset.tiff")
        let other = folder.appendingPathComponent("Second.tiff")
        let mark = ImageRenderer(content: PaperMark().frame(width: 420, height: 420))
        let data = try XCTUnwrap(mark.nsImage?.tiffRepresentation)
        try data.write(to: file)
        try data.write(to: other)
        let preview = try await SizeEstimator.shared.plan(.reduction(30), inputs: [file])
        let result = try await ProcessingJob(tool: .compress, options: ToolOptions(), inputs: [file],
                                             folder: folder, compression: preview).run { _ in }
        XCTAssertEqual(preview.sizes, result.sizes)
        XCTAssertEqual(try Data(contentsOf: result.urls[0]), preview.entries.first?.previewData)
        let combined = try await SizeEstimator.shared.plan(.reduction(30), inputs: [file, other])
        XCTAssertEqual(combined.sizes.input, result.sizes.input * 2)
        XCTAssertEqual(combined.sizes.output, result.sizes.output * 2)
        let group = try await ProcessingJob(tool: .compress, options: ToolOptions(), inputs: [file, other],
                                            folder: folder, compression: combined).run { _ in }
        XCTAssertEqual(group.sizes, combined.sizes)
        for (file, entry) in zip(group.urls, combined.entries) {
            XCTAssertLessThanOrEqual(try ProcessingJob.Stamp(file).bytes, entry.limit)
        }
        let comparison = try XCTUnwrap(preview.comparison)
        XCTAssertGreaterThan(preview.sizes.input, preview.sizes.output)
        XCTAssertEqual(comparison.before.width, comparison.after.width)
        XCTAssertEqual(try Data(contentsOf: file), data)
        let batch = try await ProcessingJob(tool: .resize, options: ToolOptions(maxPixel: 120),
                                            inputs: [file, other], folder: folder).run { _ in }
        XCTAssertEqual(batch.urls.count, 2)
        XCTAssertEqual(batch.urls[0].deletingLastPathComponent(), batch.urls[1].deletingLastPathComponent())
        XCTAssertEqual(NSImage(contentsOf: batch.urls[0])?.representations.first?.pixelsWide, 120)

        if let path = ProcessInfo.processInfo.environment["DROPBAR_ACTION_PREVIEWS"] {
            try snapshots(file: file, path: path)
        }
    }

    @MainActor
    private func snapshots(file: URL, path: String) throws {
        let store = ShelfStore()
        XCTAssertTrue(store.accept([file]))
        let state = ShelfState()
        state.hasNotch = true
        state.expanded = true
        state.fileCount = 1
        state.sourceLabel = file.lastPathComponent
        state.folder = URL(fileURLWithPath: "/Pictures/")
        let actions = ShelfActions(expand: {}, choose: {}, hide: {}, copy: {}, share: {},
                                   reveal: {}, move: {}, locate: { _ in }, remove: { _ in }, clear: {})
        func capture(_ name: String) throws {
            let host = NSHostingView(rootView: ShelfView(store: store, state: state, actions: actions))
            host.frame = NSRect(origin: .zero, size: state.size)
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
        }
        try capture("image")
        state.targeted = true
        state.dropTool = .compress
        state.dropChoice = .process(.compress)
        try capture("drop")
        state.targeted = false
        for tool in [ContextTool.compress, .resize, .convert, .zip] {
            state.stage = .configure(tool)
            try capture(tool.rawValue)
        }
        state.stage = .running(.compress)
        state.fraction = 0.53
        try capture("progress")
    }
}
