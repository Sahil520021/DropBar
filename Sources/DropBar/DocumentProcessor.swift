import Darwin
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Called off the main actor. The caller owns an empty private staging directory
/// and discards it on failure, including any pages already exported.
enum DocumentProcessor {
    enum Operation: Sendable { case mergePDF, compressPDF, imagesToPDF, pdfToImages, zip }

    private enum Problem: String, LocalizedError {
        case inputs = "Select readable local files."
        case selection = "Choose one PDF to compress or export, or at least two to merge."
        case larger = "This copy wouldn’t be smaller. Keep the original PDF."
        case pdf = "A PDF is damaged or empty. Check the original."
        case encrypted = "Choose an unencrypted PDF."
        case image = "Choose readable, single-frame photos."
        case size = "These files are too large. Try a smaller batch."
        case pages = "Export up to 200 pages or merge up to 1,000 pages at a time."
        case folder = "Use an empty output folder."
        case write = "Couldn’t save the result. Check available space."
        case archive = "Couldn’t create the ZIP. Check filenames and available space."

        var errorDescription: String? { rawValue }
    }

    static func process(_ inputs: [URL], operation: Operation, in directory: URL,
                        progress: @Sendable (Double) -> Void) throws -> [URL] {
        try Task.checkCancellation()
        guard !inputs.isEmpty else { throw Problem.inputs }
        guard directory.isFileURL,
              try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty else {
            throw Problem.folder
        }
        guard inputs.count <= 1_000 else { throw Problem.size }
        var total = 0
        for url in inputs {
            try Task.checkCancellation()
            guard url.isFileURL, [nil, "", "localhost"].contains(url.host),
                  let info = try? url.resourceValues(forKeys: [
                      .isRegularFileKey, .isReadableKey, .isSymbolicLinkKey, .volumeIsLocalKey, .fileSizeKey
                  ]), info.isRegularFile == true, info.isReadable == true,
                  info.isSymbolicLink == false, info.volumeIsLocal == true,
                  let size = info.fileSize else { throw Problem.inputs }
            if operation == .imagesToPDF && size > 100_000_000 { throw Problem.size }
            if operation != .zip {
                guard size <= 512 * 1_024 * 1_024 - total else { throw Problem.size }
                total += size
            }
        }

        let results: [URL]
        switch operation {
        case .mergePDF:
            guard inputs.count > 1 else { throw Problem.selection }
            let output = directory.appendingPathComponent("Merged.pdf")
            let merged = PDFDocument()
            for (offset, url) in inputs.enumerated() {
                try Task.checkCancellation()
                let source = try document(url)
                guard source.pageCount <= 1_000 - merged.pageCount else { throw Problem.pages }
                for index in 0..<source.pageCount {
                    try Task.checkCancellation()
                    guard let page = source.page(at: index)?.copy() as? PDFPage else { throw Problem.pdf }
                    merged.insert(page, at: merged.pageCount)
                }
                progress(Double(offset + 1) / Double(inputs.count + 1))
            }
            try Task.checkCancellation()
            guard merged.write(to: output), PDFDocument(url: output)?.pageCount == merged.pageCount else {
                throw Problem.write
            }
            results = [output]
        case .imagesToPDF:
            let output = directory.appendingPathComponent("Photos.pdf")
            try makePDF(inputs, output: output, progress: progress)
            results = [output]
        case .compressPDF:
            guard inputs.count == 1 else { throw Problem.selection }
            let source = try document(inputs[0])
            guard source.pageCount <= 200 else { throw Problem.pages }
            let output = directory.appendingPathComponent("Compressed.pdf")
            try compress(source, output: output, progress: progress)
            guard let bytes = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes > 0 else {
                throw Problem.write
            }
            guard bytes < total else { throw Problem.larger }
            results = [output]
        case .pdfToImages:
            guard inputs.count == 1 else { throw Problem.selection }
            let source = try document(inputs[0])
            guard source.pageCount <= 200 else { throw Problem.pages }
            results = try (0..<source.pageCount).map { index in
                try Task.checkCancellation()
                let name = String(format: "Page %03d.png", index + 1)
                let output = directory.appendingPathComponent(name)
                try autoreleasepool {
                    guard let page = source.page(at: index) else { throw Problem.pdf }
                    let (image, _) = try render(page)
                    guard let writer = CGImageDestinationCreateWithURL(
                        output as CFURL, UTType.png.identifier as CFString, 1, nil
                    ) else { throw Problem.write }
                    CGImageDestinationAddImage(writer, image, nil)
                    guard CGImageDestinationFinalize(writer) else { throw Problem.write }
                }
                progress(Double(index + 1) / Double(source.pageCount))
                return output
            }
        case .zip:
            results = [try archive(inputs, in: directory, progress: progress)]
        }
        try Task.checkCancellation()
        if operation != .pdfToImages { progress(1) }
        return results
    }

    static func estimatedScanSize(_ input: URL) throws -> Int64 {
        guard try SizeChange.total([input]) <= 512 * 1_024 * 1_024 else { throw Problem.size }
        let source = try document(input)
        guard source.pageCount <= 200 else { throw Problem.pages }
        let sample = PDFDocument()
        let indexes = Set([0, source.pageCount / 2, source.pageCount - 1]).sorted()
        for index in indexes {
            try Task.checkCancellation()
            guard let page = source.page(at: index)?.copy() as? PDFPage else { throw Problem.pdf }
            sample.insert(page, at: sample.pageCount)
        }
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Sample.pdf")
        try compress(sample, output: url, progress: { _ in })
        let bytes = try SizeChange.total([url])
        return bytes * Int64(source.pageCount) / Int64(sample.pageCount)
    }

    private static func document(_ url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else { throw Problem.pdf }
        guard !document.isEncrypted else { throw Problem.encrypted }
        guard document.pageCount > 0 else { throw Problem.pdf }
        return document
    }

    private static func makePDF(_ inputs: [URL], output: URL,
                                progress: @Sendable (Double) -> Void) throws {
        guard let context = CGContext(output as CFURL, mediaBox: nil, nil) else { throw Problem.write }
        for (index, url) in inputs.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let identifier = CGImageSourceGetType(source), let type = UTType(identifier as String),
                      [UTType.jpeg, .png, .heic, .heif, .tiff, .bmp, .webP].contains(type),
                      CGImageSourceGetCount(source) == 1,
                      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
                      let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0 else {
                    throw Problem.image
                }
                guard width <= 50_000_000 / height else { throw Problem.size }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: min(4_096, max(width, height))
                ]
                guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                      CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
                else { throw Problem.image }
                var bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                context.beginPage(mediaBox: &bounds)
                context.draw(image, in: bounds)
                context.endPage()
            }
            progress(Double(index + 1) / Double(inputs.count + 1))
        }
        context.closePDF()
        guard CGPDFDocument(output as CFURL)?.numberOfPages == inputs.count else { throw Problem.write }
    }

    /// Rasterize only the visible area. The rotated crop box becomes the output
    /// page size in points, independent of the pixel dimensions of the JPEG.
    private static func compress(_ source: PDFDocument, output: URL,
                                 progress: @Sendable (Double) -> Void) throws {
        guard let context = CGContext(output as CFURL, mediaBox: nil, nil) else { throw Problem.write }
        for index in 0..<source.pageCount {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = source.page(at: index) else { throw Problem.pdf }
                let (image, bounds) = try render(page)
                let data = NSMutableData()
                guard let writer = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
                else { throw Problem.write }
                CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.68] as CFDictionary)
                guard CGImageDestinationFinalize(writer),
                      let provider = CGDataProvider(data: data),
                      let jpeg = CGImage(jpegDataProviderSource: provider, decode: nil,
                                         shouldInterpolate: true, intent: .defaultIntent) else { throw Problem.write }
                try Task.checkCancellation()
                var box = bounds
                context.beginPage(mediaBox: &box)
                context.draw(jpeg, in: box)
                context.endPage()
            }
            progress(Double(index + 1) / Double(source.pageCount + 1))
        }
        context.closePDF()
        try Task.checkCancellation()
        guard CGPDFDocument(output as CFURL)?.numberOfPages == source.pageCount else { throw Problem.write }
    }

    private static func render(_ page: PDFPage) throws -> (CGImage, CGRect) {
        let bounds = page.bounds(for: .cropBox)
        let sideways = page.rotation % 180 != 0
        let width = sideways ? bounds.height : bounds.width
        let height = sideways ? bounds.width : bounds.height
        // 144 dpi for ordinary documents. Bound rasterization of oversized pages.
        guard width.isFinite, height.isFinite, width >= 1, height >= 1 else { throw Problem.pdf }
        let scale = min(2, 4_096 / max(width, height))
        guard let canvas = CGContext(data: nil, width: Int(ceil(width * scale)), height: Int(ceil(height * scale)),
                                     bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Problem.size }
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
        canvas.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: canvas)
        try Task.checkCancellation()
        guard let image = canvas.makeImage() else { throw Problem.write }
        return (image, CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// Stage only file data. No recursion into a swapped directory, inherited
    /// Finder metadata, or uninterruptible copy of an entire large movie.
    private static func stageFile(_ input: URL, at destination: URL) throws {
        let sourceFD = open(input.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard sourceFD >= 0 else { throw Problem.inputs }
        let source = FileHandle(fileDescriptor: sourceFD, closeOnDealloc: true)
        defer { try? source.close() }
        var info = stat()
        guard fstat(sourceFD, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw Problem.inputs }
        let outputFD = open(destination.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard outputFD >= 0 else { throw Problem.archive }
        let output = FileHandle(fileDescriptor: outputFD, closeOnDealloc: true)
        var remaining = Int(info.st_size)
        while remaining > 0 {
            try Task.checkCancellation()
            guard let bytes = try source.read(upToCount: min(remaining, 1_048_576)), !bytes.isEmpty else {
                throw Problem.inputs
            }
            try output.write(contentsOf: bytes)
            remaining -= bytes.count
        }
        try output.close()
    }

    private static func archive(_ inputs: [URL], in directory: URL,
                                progress: @Sendable (Double) -> Void) throws -> URL {
        // Give zip only private, flat copies, never user paths as arguments.
        let manager = FileManager.default
        let folder = directory.appendingPathComponent("Contents", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: folder) }
        var names = Set<String>()
        for (index, url) in inputs.enumerated() {
            try Task.checkCancellation()
            let clean = url.lastPathComponent.replacingOccurrences(of: "\\", with: "_")
            var name = clean
            var counter = 2
            while !names.insert(name.lowercased()).inserted {
                let source = clean as NSString
                let suffix = source.pathExtension.isEmpty ? "" : "." + source.pathExtension
                name = "\(source.deletingPathExtension) (\(counter))\(suffix)"
                counter += 1
            }
            try stageFile(url, at: folder.appendingPathComponent(name))
            // One completed step per staged member and one for the archive itself.
            progress(Double(index + 1) / Double(inputs.count + 1))
        }
        try Task.checkCancellation()
        let output = directory.appendingPathComponent("Archive.zip")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = folder
        zip.environment = ["LANG": "en_US.UTF-8"]
        zip.arguments = ["-qXry", "-MM", "../Archive.zip", "."]
        zip.standardOutput = FileHandle.nullDevice
        zip.standardError = FileHandle.nullDevice
        try zip.run()
        while zip.isRunning {
            if Task.isCancelled {
                zip.terminate()
                zip.waitUntilExit()
                throw CancellationError()
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        guard zip.terminationStatus == 0, manager.fileExists(atPath: output.path) else { throw Problem.archive }
        return output
    }
}
