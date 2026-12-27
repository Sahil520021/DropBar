import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DropBar

/// Uses a folder inside the fixture as the Trash, so tests never touch the user's.
final class ReplaceOriginalTests: XCTestCase {
    private struct Refused: Error {}
    private var root: URL!
    private var bin: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        bin = root.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Fails for any name in `refusing`.
    private func replacer(refusing: Set<String> = []) -> OriginalReplacer {
        let bin = bin!
        return OriginalReplacer { url in
            if refusing.contains(url.lastPathComponent) { throw Refused() }
            try FileManager.default.moveItem(at: url, to: bin.appendingPathComponent(url.lastPathComponent))
        }
    }

    @discardableResult
    private func image(_ url: URL, _ type: UTType, side: Int = 300) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for y in stride(from: 0, to: side, by: 5) {
            for x in stride(from: 0, to: side, by: 5) {
                context.setFillColor(red: Double((x * 7 + y * 3) % 255) / 255, green: Double((x * y) % 255) / 255,
                                     blue: Double((x + y * 11) % 255) / 255, alpha: 1)
                context.fill(CGRect(x: x, y: y, width: 5, height: 5))
            }
        }
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()),
                                   [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return try Data(contentsOf: url)
    }

    private func job(_ tool: ContextTool, _ files: [URL], format: String = "png", pixels: Int = 100,
                     refusing: Set<String> = [], plan: CompressionPlan? = nil) -> ProcessingJob {
        var options = ToolOptions()
        options.format = format
        options.maxPixel = pixels
        options.replacing = true
        // Replacing ignores the Save to folder. A missing one proves it.
        return ProcessingJob(tool: tool, options: options, inputs: files,
                             folder: root.appendingPathComponent("missing"), compression: plan,
                             replacer: replacer(refusing: refusing))
    }

    private func names(_ url: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
    }

    private func decoded(_ url: URL) throws -> (type: String, width: Int) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let picture = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return (try XCTUnwrap(CGImageSourceGetType(source)) as String, picture.width)
    }

    func testReplacingIsOffUntilChosen() {
        XCTAssertFalse(ToolOptions().replacing)
        for tool in [ContextTool.compress, .convert, .resize] { XCTAssertTrue(tool.canReplace) }
        for tool in [ContextTool.imagesToPDF, .compressPDF, .mergePDF, .pdfToImages, .zip, .compressVideo, .mp4, .audio, .m4a] {
            XCTAssertFalse(tool.canReplace)
        }
    }

    func testCompressKeepsTheNameAndOriginalIsRecoverable() async throws {
        let here = try folder("Photos")
        let file = here.appendingPathComponent("Beach.JPEG")
        let bytes = try image(file, .jpeg)
        let plan = try await SizeEstimator.shared.plan(.reduction(30), inputs: [file])
        let result = try await job(.compress, [file], plan: plan).run { _ in }
        XCTAssertEqual(result.urls, [file])
        XCTAssertEqual(result.replaced, [file])
        XCTAssertEqual(try names(here), ["Beach.JPEG"])
        XCTAssertEqual(try Data(contentsOf: file), plan.entries[0].previewData)
        XCTAssertLessThanOrEqual(try ProcessingJob.Stamp(file).bytes, plan.entries[0].limit)
        XCTAssertEqual(try Data(contentsOf: bin.appendingPathComponent("Beach.JPEG")), bytes)
        XCTAssertEqual(result.stamps, [try ProcessingJob.Stamp(file)])
    }

    func testEveryToolAndFormat() async throws {
        let cases: [(ContextTool, String, UTType, String, String, String)] = [
            (.convert, "png", .jpeg, "a.jpg", "a.png", "public.png"),
            (.convert, "heic", .jpeg, "b.jpg", "b.heic", "public.heic"),
            (.convert, "jpg", .png, "c.png", "c.jpg", "public.jpeg"),
            (.resize, "png", .png, "e.png", "e.png", "public.png"),
            (.resize, "png", .jpeg, "f.JPG", "f.JPG", "public.jpeg"),
            (.resize, "png", .heic, "h.heic", "h.heic", "public.heic"),
            (.resize, "png", .heic, "i.heif", "i.heif", "public.heif"),
            (.resize, "png", .tiff, "j.tif", "j.tif", "public.tiff"),
            (.resize, "png", .bmp, "k.bmp", "k.bmp", "com.microsoft.bmp"),
            (.compress, "png", .png, "g.png", "g.jpg", "public.jpeg")
        ]
        for (tool, format, type, before, after, expected) in cases {
            let here = try folder("case " + before)
            let file = here.appendingPathComponent(before)
            let bytes = try image(file, type)
            let plan = tool == .compress ? try await SizeEstimator.shared.plan(.reduction(30), inputs: [file]) : nil
            let result = try await job(tool, [file], format: format, plan: plan).run { _ in }
            XCTAssertEqual(try names(here), [after], before)
            XCTAssertEqual(try decoded(result.urls[0]).type, expected)
            if tool == .resize { XCTAssertEqual(try decoded(result.urls[0]).width, 100) }
            XCTAssertEqual(try Data(contentsOf: bin.appendingPathComponent(before)), bytes)
        }
    }

    func testNameTakenByAnotherFileIsNumbered() async throws {
        let here = try folder("Photos")
        let file = here.appendingPathComponent("Beach.jpg")
        try image(file, .jpeg)
        let neighbour = here.appendingPathComponent("Beach.png")
        try Data("someone else’s".utf8).write(to: neighbour)
        let result = try await job(.convert, [file]).run { _ in }
        XCTAssertEqual(result.urls[0].lastPathComponent, "Beach 2.png")
        XCTAssertEqual(try Data(contentsOf: neighbour), Data("someone else’s".utf8))
        XCTAssertEqual(try names(here), ["Beach 2.png", "Beach.png"])
    }

    @MainActor
    func testBatchAcrossFoldersKeepsRowsInPlace() async throws {
        let one = try folder("One"), two = try folder("Two")
        let files = [one.appendingPathComponent("a.jpg"), two.appendingPathComponent("a.jpg"),
                     one.appendingPathComponent("a.png")]
        let bystander = one.appendingPathComponent("note.txt")
        try Data("note".utf8).write(to: bystander)
        for (file, type) in zip(files, [UTType.jpeg, .jpeg, .png]) { try image(file, type) }
        let store = ShelfStore()
        XCTAssertTrue(store.accept([bystander] + files))
        store.toggle(store.items[0].id)
        let ids = store.items.map(\.id)
        // The stand-in Trash would reject a second file called a.jpg.
        let bin = bin!
        var work = job(.convert, files)
        work.replacer = OriginalReplacer {
            try FileManager.default.moveItem(at: $0, to: bin.appendingPathComponent(UUID().uuidString))
        }
        let result = try await work.run { _ in }
        XCTAssertNil(result.issue)
        XCTAssertEqual(try names(one), ["a 2.png", "a.png", "note.txt"])
        XCTAssertEqual(try names(two), ["a.png"])
        XCTAssertEqual(try names(bin).count, 3)
        XCTAssertTrue(store.applyReplacements(result))
        XCTAssertEqual(store.items.map(\.id), ids)
        XCTAssertEqual(store.items.map(\.name), ["note.txt", "a 2.png", "a.png", "a.png"])
        XCTAssertEqual(store.checkedURLs(), result.urls)
    }

    func testRefusedTrashLeavesTheFolderAsItWas() async throws {
        for (tool, name, type) in [(ContextTool.resize, "same.png", UTType.png), (.convert, "other.jpg", .jpeg)] {
            let here = try folder(name)
            let file = here.appendingPathComponent(name)
            let bytes = try image(file, type)
            do {
                _ = try await job(tool, [file], refusing: [name]).run { _ in }
                XCTFail("Replaced without a recoverable original")
            } catch { XCTAssertEqual(error as? OriginalReplacer.Problem, .trash(name)) }
            XCTAssertEqual(try names(here), [name])
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            // The same request works once the Trash does.
            _ = try await job(tool, [file]).run { _ in }
            XCTAssertEqual(try names(here).count, 1)
        }
    }

    @MainActor
    func testPartialBatchReportsAndSelectsWhatIsLeft() async throws {
        let here = try folder("Photos")
        let files = ["1.png", "2.png", "3.png"].map { here.appendingPathComponent($0) }
        let bytes = try files.map { try image($0, .png) }
        let store = ShelfStore()
        XCTAssertTrue(store.accept(files))
        let result = try await job(.resize, files, refusing: ["2.png"]).run { _ in }
        XCTAssertEqual(result.urls, [files[0]])
        XCTAssertTrue(try XCTUnwrap(result.issue).hasPrefix("Replaced 1 of 3."))
        XCTAssertEqual(try decoded(files[0]).width, 100)
        XCTAssertEqual(try Data(contentsOf: files[1]), bytes[1])
        XCTAssertEqual(try Data(contentsOf: files[2]), bytes[2])
        XCTAssertEqual(try names(here), ["1.png", "2.png", "3.png"])
        XCTAssertTrue(store.applyReplacements(result))
        XCTAssertEqual(store.checkedURLs(), Array(files.dropFirst()))
    }

    func testOneBadImageStopsTheBatchBeforeAnyReplacement() async throws {
        let here = try folder("Photos")
        let good = here.appendingPathComponent("good.png"), bad = here.appendingPathComponent("bad.png")
        let bytes = try image(good, .png)
        try Data("not an image".utf8).write(to: bad)
        do { _ = try await job(.resize, [good, bad]).run { _ in }; XCTFail("Accepted a broken image") } catch {}
        XCTAssertEqual(try Data(contentsOf: good), bytes)
        XCTAssertEqual(try names(here), ["bad.png", "good.png"])
        XCTAssertTrue(try names(bin).isEmpty)
    }

    func testCancelAndChangedSourceTouchNothing() async throws {
        let here = try folder("Photos")
        let files = ["1.png", "2.png"].map { here.appendingPathComponent($0) }
        let bytes = try files.map { try image($0, .png) }
        let work = job(.resize, files)
        let task = Task { try await work.run { _ in withUnsafeCurrentTask { $0?.cancel() } } }
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch is CancellationError {}
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, bytes)

        let edited = Data("edited meanwhile".utf8)
        do {
            _ = try await work.run { _ in try? edited.write(to: files[0]) }
            XCTFail("Replaced a file that changed")
        } catch { XCTAssertEqual(error as? ProcessingJob.Problem, .changed) }
        XCTAssertEqual(try Data(contentsOf: files[0]), edited)
        XCTAssertEqual(try names(here), ["1.png", "2.png"])
        XCTAssertTrue(try names(bin).isEmpty)
    }

    func testNameTakenWhileSwappingNeverOverwrites() async throws {
        let here = try folder("Photos")
        let file = here.appendingPathComponent("a.png")
        let bytes = try image(file, .png)
        let intruder = Data("intruder".utf8)
        let bin = bin!
        var work = job(.resize, [file])
        work.replacer = OriginalReplacer { url in
            try FileManager.default.moveItem(at: url, to: bin.appendingPathComponent("a.png"))
            try intruder.write(to: url)
        }
        do { _ = try await work.run { _ in }; XCTFail("Overwrote another file") }
        catch { XCTAssertEqual(error as? OriginalReplacer.Problem, .interrupted("a.png")) }
        XCTAssertEqual(try Data(contentsOf: file), intruder)
        XCTAssertEqual(try Data(contentsOf: bin.appendingPathComponent("a.png")), bytes)
    }

    @MainActor
    func testReplacementSwappedBeforeBindingIsNotAdopted() async throws {
        let here = try folder("Photos")
        let file = here.appendingPathComponent("a.png")
        try image(file, .png)
        let store = ShelfStore()
        XCTAssertTrue(store.accept([file]))
        let result = try await job(.resize, [file]).run { _ in }
        try FileManager.default.removeItem(at: file)
        try Data("different".utf8).write(to: file)
        XCTAssertFalse(store.applyReplacements(result))
        XCTAssertTrue(store.items[0].unavailable)
        XCTAssertNil(store.checkedURLs())
    }

    func testConvertLeavesFilesAlreadyInTheFormat() {
        let files = ["a.jpg", "b.JPEG", "c.png", "d.heif"].map { root.appendingPathComponent($0) }
        var options = ToolOptions()
        XCTAssertEqual(ContextTool.convert.replaceable(files, options: options), Array(files.suffix(2)))
        options.format = "png"
        XCTAssertEqual(ContextTool.convert.replaceable([files[2]], options: options), [])
        // Files that cannot be read stay in the job, which reports them.
        XCTAssertEqual(ContextTool.resize.replaceable(files, options: options), files)
    }

    func testResizeCopiesStayPNGAndSmallImagesAreLeftAlone() async throws {
        let here = try folder("Photos")
        let big = here.appendingPathComponent("big.jpg"), small = here.appendingPathComponent("small.jpg")
        try image(big, .jpeg)
        try image(small, .jpeg, side: 100)
        var options = ToolOptions(maxPixel: 100)
        let copy = try await ProcessingJob(tool: .resize, options: options, inputs: [big], folder: here).run { _ in }
        XCTAssertEqual(copy.urls[0].lastPathComponent, "big-resized.png")
        XCTAssertEqual(ContextTool.resize.replaceable([big, small], options: options), [big])
        options.maxPixel = 99
        XCTAssertEqual(ContextTool.resize.replaceable([big, small], options: options), [big, small])
        XCTAssertNil(ImageProcessor.writableType("webp"))
    }

    func testRollbackNeverRemovesAnotherAppsFile() async throws {
        let here = try folder("Photos")
        let file = here.appendingPathComponent("a.jpg"), target = here.appendingPathComponent("a.png")
        let bytes = try image(file, .jpeg)
        let theirs = Data("saved by another app".utf8)
        var work = job(.convert, [file])
        work.replacer = OriginalReplacer { _ in
            try theirs.write(to: target, options: .atomic)
            throw Refused()
        }
        do { _ = try await work.run { _ in }; XCTFail("Trash refused") }
        catch { XCTAssertEqual(error as? OriginalReplacer.Problem, .trash("a.jpg")) }
        XCTAssertEqual(try Data(contentsOf: target), theirs)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try names(here), ["a.jpg", "a.png"])
    }

    func testOriginalReturnsWhenALaterStepFails() async throws {
        // The Trash takes the file, then either reports an error or the new file goes missing.
        for (index, name) in ["same.png", "other.jpg", "lost.png"].enumerated() {
            let here = try folder("case \(index)")
            let file = here.appendingPathComponent(name)
            let bytes = try image(file, name.hasSuffix("png") ? .png : .jpeg)
            let bin = bin!
            var work = name == "other.jpg" ? job(.convert, [file]) : job(.resize, [file])
            work.replacer = OriginalReplacer { url in
                try FileManager.default.moveItem(at: url, to: bin.appendingPathComponent(name))
                guard name == "lost.png" else { throw Refused() }
                let stage = try FileManager.default.contentsOfDirectory(atPath: here.path).first { $0.hasPrefix(".dropbar-") }
                let inside = here.appendingPathComponent(stage!)
                for entry in try FileManager.default.contentsOfDirectory(atPath: inside.path) where entry.hasSuffix(".png") {
                    try FileManager.default.removeItem(at: inside.appendingPathComponent(entry))
                }
            }
            do { _ = try await work.run { _ in }; XCTFail("Expected a failure") }
            catch { XCTAssertEqual(error as? OriginalReplacer.Problem, name == "lost.png" ? .blocked(name) : .trash(name)) }
            XCTAssertEqual(try names(here), [name])
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
    }

    func testSourceEditedDuringTheBatchIsLeftAlone() async throws {
        let here = try folder("Photos")
        let files = ["1.jpg", "2.jpg"].map { here.appendingPathComponent($0) }
        for file in files { try image(file, .jpeg) }
        let edited = Data("edited meanwhile".utf8)
        let bin = bin!
        var work = job(.convert, files)
        work.replacer = OriginalReplacer { url in
            try FileManager.default.moveItem(at: url, to: bin.appendingPathComponent(url.lastPathComponent))
            try edited.write(to: files[1])
        }
        let result = try await work.run { _ in }
        XCTAssertEqual(result.replaced, [files[0]])
        XCTAssertNotNil(result.issue)
        XCTAssertEqual(try Data(contentsOf: files[1]), edited)
        XCTAssertEqual(try names(here), ["1.png", "2.jpg"])
    }

    func testProtectedFileStopsTheBatchUpFront() async throws {
        let here = try folder("Photos")
        let files = ["1.png", "locked.png", "acl.png"].map { here.appendingPathComponent($0) }
        let bytes = try files.map { try image($0, .png) }
        XCTAssertEqual(chflags(files[1].path, UInt32(UF_IMMUTABLE)), 0)
        func acl(_ change: String) throws {
            let tool = try Process.run(URL(fileURLWithPath: "/bin/chmod"), arguments: [change, "everyone deny delete", files[2].path])
            tool.waitUntilExit()
        }
        try acl("+a")
        defer { chflags(files[1].path, 0); try? acl("-a") }
        for index in [1, 2] {
            do { _ = try await job(.resize, [files[0], files[index]]).run { _ in }; XCTFail("Accepted a protected file") }
            catch { XCTAssertEqual(error as? OriginalReplacer.Problem, .blocked(files[index].lastPathComponent)) }
        }
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, bytes)
        XCTAssertEqual(try names(here), ["1.png", "acl.png", "locked.png"])
    }

    func testUnreadableOutputFailsVerification() throws {
        let file = root.appendingPathComponent("cut.png")
        let bytes = try image(file, .png)
        XCTAssertNoThrow(try ImageProcessor.verify(file))
        XCTAssertThrowsError(try ImageProcessor.write(bytes, to: file)) // never overwrites
        try Data(bytes.dropFirst(40)).write(to: file)
        XCTAssertThrowsError(try ImageProcessor.verify(file))
    }

    func testPermissionsDateAndFinderTagsCarryOver() async throws {
        let here = try folder("Photos")
        let file = here.appendingPathComponent("private.jpg")
        try image(file, .jpeg)
        XCTAssertEqual(chmod(file.path, 0o600), 0)
        let taken = Date(timeIntervalSince1970: 1_500_000_000)
        try FileManager.default.setAttributes([.creationDate: taken], ofItemAtPath: file.path)
        let key = "com.apple.metadata:_kMDItemUserTags"
        let tags = try PropertyListSerialization.data(fromPropertyList: ["Red\n6"], format: .binary, options: 0)
        XCTAssertEqual(tags.withUnsafeBytes { setxattr(file.path, key, $0.baseAddress, tags.count, 0, 0) }, 0)
        let result = try await job(.convert, [file]).run { _ in }
        let attributes = try FileManager.default.attributesOfItem(atPath: result.urls[0].path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(attributes[.creationDate] as? Date, taken)
        XCTAssertEqual(getxattr(result.urls[0].path, key, nil, 0, 0, 0), tags.count)
    }

    func testReadOnlyFolderIsRefused() async throws {
        let here = try folder("Locked")
        let file = here.appendingPathComponent("a.png")
        let bytes = try image(file, .png)
        XCTAssertEqual(chmod(here.path, 0o500), 0)
        defer { chmod(here.path, 0o700) }
        do { _ = try await job(.resize, [file]).run { _ in }; XCTFail("Wrote to a read-only folder") }
        catch { XCTAssertEqual(error as? OriginalReplacer.Problem, .blocked("a.png")) }
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testAttributesReachReadOnlyFilesAndResizedTIFFsStayCompressed() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appendingPathComponent("tagged.txt")
        let output = folder.appendingPathComponent("output.txt")
        for file in [original, output] { try Data("x".utf8).write(to: file) }
        let tag = "com.apple.metadata:_kMDItemUserTags"
        let value: [UInt8] = [1, 2, 3]
        XCTAssertEqual(setxattr(original.path, tag, value, 3, 0, 0), 0)
        XCTAssertEqual(chmod(original.path, 0o444), 0)
        try OriginalReplacer.carryAttributes(from: original, to: output)
        var copied = [UInt8](repeating: 0, count: 3)
        XCTAssertEqual(getxattr(output.path, tag, &copied, 3, 0, 0), 3)
        XCTAssertEqual(copied, value)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: output.path)[.posixPermissions] as? Int, 0o444)

        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1_000, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let scan = folder.appendingPathComponent("scan.tiff")
        try XCTUnwrap(bitmap.representation(using: .tiff, properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw.rawValue]))
            .write(to: scan)
        let small = folder.appendingPathComponent("small.tiff")
        try ImageProcessor.process(scan, operation: .resize(maxPixel: 900, type: .tiff), to: small)
        // Raw pixels would take 900 × 720 × 4 bytes.
        XCTAssertLessThan(try ProcessingJob.Stamp(small).bytes, 200_000)
        XCTAssertEqual(ImageProcessor.longestEdge(small), 900)
    }
}
