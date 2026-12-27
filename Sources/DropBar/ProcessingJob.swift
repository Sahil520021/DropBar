import Foundation
import ImageIO
import Darwin

struct ImageComparison: Sendable {
    let before: CGImage
    let after: CGImage
    init?(original: URL, jpeg: Data) {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(original as CFURL, nil),
              let encoded = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let a = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              let b = CGImageSourceCreateThumbnailAtIndex(encoded, 0, options) else { return nil }
        before = a
        after = b
    }
}

struct ProcessingResult: Sendable {
    let urls: [URL]
    let sizes: SizeChange
    let stamps: [ProcessingJob.Stamp]
    /// Originals now in the Trash, matched by position with `urls`. Empty for new copies.
    var replaced: [URL] = []
    /// Why a replacement batch stopped early. Later originals were not touched.
    var issue: String? = nil
}

struct ProcessingJob: Sendable {
    let tool: ContextTool
    let options: ToolOptions
    let inputs: [URL]
    let folder: URL
    var compression: CompressionPlan? = nil
    var replacer = OriginalReplacer()

    enum Problem: String, LocalizedError {
        case unsupported = "Choose compatible files and try again."
        case destination = "Choose a writable local folder."
        case changed = "A source changed. Check the selection and try again."
        case output = "No usable output was created."
        var errorDescription: String? { rawValue }
    }

    struct Stamp: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let bytes: off_t
        let seconds: Int
        let nanoseconds: Int

        init(_ url: URL) throws {
            var info = stat()
            guard url.isFileURL, lstat(url.path, &info) == 0,
                  info.st_mode & S_IFMT == S_IFREG else { throw Problem.changed }
            device = info.st_dev
            inode = info.st_ino
            bytes = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanoseconds = info.st_mtimespec.tv_nsec
        }
    }

    /// Work in a fresh private folder beside the final output. New copies commit with one
    /// exclusive rename, so an interrupted batch cannot leave half a group visible.
    /// Replacements finish every output first, then change one original at a time.
    func run(progress: @escaping @Sendable (Double) -> Void) async throws -> ProcessingResult {
        try Task.checkCancellation()
        guard ContextTool.available(for: inputs).contains(tool) else { throw Problem.unsupported }
        let stamps = try inputs.map(Stamp.init)
        if tool == .compress {
            guard let compression, !compression.entries.isEmpty,
                  compression.target == options.compression.target,
                  compression.keepOriginalDimensions == options.compression.keepOriginalDimensions,
                  !compression.keepOriginalDimensions || !compression.entries.contains(where: \.resized),
                  compression.entries.map(\.url) == inputs,
                  compression.entries.map(\.stamp) == stamps else { throw Problem.changed }
            try compression.validateSources()
        }
        if options.replacing { return try await replaceOriginals(stamps, progress: progress) }
        let fm = FileManager.default
        guard folder.isFileURL, (try? folder.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true
        else { throw Problem.destination }
        let stage: URL
        do { stage = try Self.makeStage(in: folder) } catch { throw Problem.destination }
        var staged = true
        defer { if staged { try? fm.removeItem(at: stage) } }

        // Some encoders report completion before the output has even been checked.
        let encoding: @Sendable (Double) -> Void = { if $0 < 1 { progress($0) } }
        let outputs: [URL]
        switch tool {
        case .compressPDF, .mergePDF, .imagesToPDF, .pdfToImages, .zip:
            let op: DocumentProcessor.Operation
            switch tool {
            case .compressPDF: op = .compressPDF
            case .mergePDF: op = .mergePDF
            case .imagesToPDF: op = .imagesToPDF
            case .pdfToImages: op = .pdfToImages
            default: op = .zip
            }
            outputs = try DocumentProcessor.process(inputs, operation: op, in: stage, progress: encoding)
        default:
            var completed: [URL] = []
            for (index, file) in inputs.enumerated() {
                try Task.checkCancellation()
                let output = try await process(file, at: index, in: stage) { fraction in
                    encoding((Double(index) + fraction) / Double(inputs.count))
                }
                completed.append(output)
                encoding(Double(completed.count) / Double(inputs.count))
            }
            outputs = completed
        }

        let identities = try outputs.map(Stamp.init)
        guard !outputs.isEmpty, identities.allSatisfy({ $0.bytes > 0 }) else { throw Problem.output }
        let sizes = SizeChange(input: try SizeChange.total(inputs), output: try SizeChange.total(outputs))
        guard try inputs.map(Stamp.init) == stamps else { throw Problem.changed }
        try compression?.validateSources()
        try Task.checkCancellation()

        let group = outputs.count > 1
        let source = group ? stage : outputs[0]
        let base = group ? "DropBar – " + tool.rawValue : source.deletingPathExtension().lastPathComponent
        for index in 1...1000 {
            try Task.checkCancellation()
            let name = base + (index == 1 ? "" : " \(index)") + (group ? "" : "." + source.pathExtension)
            let target = folder.appendingPathComponent(name, isDirectory: group)
            if renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0 {
                if group { staged = false }
                let urls = group ? outputs.map { target.appendingPathComponent($0.lastPathComponent) } : [target]
                progress(1)
                return ProcessingResult(urls: urls, sizes: sizes, stamps: identities)
            }
            guard errno == EEXIST else { throw Problem.destination }
        }
        throw Problem.destination
    }

    private static func makeStage(in folder: URL) throws -> URL {
        let stage = folder.appendingPathComponent(".dropbar-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        return stage
    }

    private func replaceOriginals(_ stamps: [Stamp],
                                  progress: @escaping @Sendable (Double) -> Void) async throws -> ProcessingResult {
        guard tool.canReplace else { throw Problem.unsupported }
        // A shelf can hold files from several folders. Stage beside each original
        // so publishing never crosses a volume.
        var stages: [URL: URL] = [:]
        defer { for stage in stages.values { try? FileManager.default.removeItem(at: stage) } }
        var outputs: [URL] = []
        for input in inputs { try OriginalReplacer.checkRemovable(input) }
        for (index, input) in inputs.enumerated() {
            try Task.checkCancellation()
            let parent = input.deletingLastPathComponent()
            if stages[parent] == nil {
                do { stages[parent] = try Self.makeStage(in: parent) }
                catch { throw OriginalReplacer.Problem.blocked(input.lastPathComponent) }
            }
            guard let stage = stages[parent] else { throw Problem.destination }
            let output = try await process(input, at: index, in: stage) { _ in }
            try ImageProcessor.verify(output)
            try OriginalReplacer.carryAttributes(from: input, to: output)
            outputs.append(output)
            if outputs.count < inputs.count { progress(Double(outputs.count) / Double(inputs.count)) }
        }
        let identities = try outputs.map(Stamp.init)
        let sizes = SizeChange(input: try SizeChange.total(inputs), output: try SizeChange.total(outputs))
        guard try inputs.map(Stamp.init) == stamps else { throw Problem.changed }
        try compression?.validateSources()
        // The last chance to cancel. Finishing is quicker and safer than stopping halfway.
        try Task.checkCancellation()

        var urls: [URL] = []
        var issue: String?
        for (index, input) in inputs.enumerated() {
            do {
                urls.append(try replacer.replace(input, stamp: stamps[index], with: outputs[index]))
            } catch {
                if urls.isEmpty { throw error }
                issue = "Replaced \(urls.count) of \(inputs.count). The rest are still selected. " + error.localizedDescription
                break
            }
        }
        progress(1)
        return ProcessingResult(urls: urls, sizes: sizes, stamps: Array(identities.prefix(urls.count)),
                                replaced: Array(inputs.prefix(urls.count)), issue: issue)
    }

    private func process(_ input: URL, at index: Int, in stage: URL,
                         progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let base = String(input.deletingPathExtension().lastPathComponent.prefix(48))
        func destination(_ suffix: String, _ ext: String) -> URL {
            var number = 1
            var result: URL
            repeat {
                let extra = number > 1 ? " \(number)" : ""
                result = stage.appendingPathComponent("\(base)-\(suffix)\(extra).\(ext)")
                number += 1
            } while FileManager.default.fileExists(atPath: result.path)
            return result
        }
        let url: URL
        switch tool {
        case .compress:
            url = destination("compressed", "jpg")
            guard let compression else { throw Problem.changed }
            try compression.entries[index].save(to: url)
        case .resize:
            // A copy is always PNG. A replacement keeps its name and format where possible.
            let kept = options.replacing ? ImageProcessor.writableType(input.pathExtension) : nil
            url = destination("resized", kept == nil ? "png" : input.pathExtension)
            try ImageProcessor.process(input, operation: .resize(maxPixel: options.maxPixel, type: kept ?? .png), to: url)
        case .convert:
            guard ["jpg", "png", "heic"].contains(options.format) else { throw Problem.unsupported }
            url = destination("converted", options.format)
            try ImageProcessor.process(input, operation: .convert(format: options.format), to: url)
        case .mp4, .compressVideo, .audio, .m4a:
            let op: MediaProcessor.Operation
            switch tool {
            case .compressVideo: op = .compressVideo; url = destination("compressed", "mp4")
            case .mp4: op = .convertMP4; url = destination("converted", "mp4")
            default: op = .extractAudio; url = destination("audio", "m4a")
            }
            try await MediaProcessor.process(input, operation: op, to: url, progress: progress)
        default: throw Problem.unsupported
        }
        return url
    }
}
