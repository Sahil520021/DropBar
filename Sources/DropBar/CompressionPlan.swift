import Foundation

enum CompressionTarget: Equatable, Sendable {
    case reduction(Int)
    case byteLimit(Int64)

    func limit(for bytes: Int64) -> Int64 {
        switch self {
        case .reduction(let percent):
            guard (1...99).contains(percent), bytes > 0 else { return 0 }
            let keep = Int64(100 - percent)
            return bytes / 100 * keep + (bytes % 100 * keep) / 100
        case .byteLimit(let limit): return limit
        }
    }
}

struct TargetDraft: Equatable, Sendable {
    enum Mode: String { case percentage = "Reduce by", size = "File size limit" }
    enum Unit: String { case kb = "KB", mb = "MB" }
    var mode = Mode.percentage
    var percent = 30
    var keepOriginalDimensions = false
    var amount = ""
    var unit = Unit.kb

    var target: CompressionTarget? {
        if mode == .percentage { return (1...99).contains(percent) ? .reduction(percent) : nil }
        // Parse decimal units using integer arithmetic. Never round a cap up.
        let parts = amount.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".").components(separatedBy: ".")
        let places = unit == .kb ? 3 : 6
        let fraction = parts.count == 2 ? parts[1] : ""
        guard parts.count <= 2, fraction.count <= places,
              parts.joined().utf8.allSatisfy({ (48...57).contains($0) }),
              let bytes = Int64(parts[0] + fraction + String(repeating: "0", count: places - fraction.count)),
              bytes > 0 else { return nil }
        return .byteLimit(bytes)
    }

    // Keep a typed cap exact when switching back and forth. Only replace it
    // when the user actually moves the reduction slider.
    mutating func showPercentage(original: Int64) {
        if case .byteLimit(let bytes) = target, bytes < original, original > 0 {
            percent = min(99, max(1, Int((Double(original - bytes) * 100 / Double(original)).rounded())))
        }
        mode = .percentage
    }

    mutating func setPercent(_ value: Int) {
        percent = value
        amount = ""
    }

    mutating func setLimit(_ bytes: Int64) {
        mode = .size
        unit = bytes >= 1_000_000 ? .mb : .kb
        let value = Decimal(bytes) / (unit == .kb ? 1_000 : 1_000_000)
        amount = NSDecimalNumber(decimal: value).stringValue
    }
}

struct CompressionPlan: Sendable {
    struct Entry: Sendable {
        let url: URL
        let stamp: ProcessingJob.Stamp
        let quality: Int
        let width: Int
        let height: Int
        let originalWidth: Int
        let originalHeight: Int
        var resized: Bool { width != originalWidth || height != originalHeight }
        let limit: Int64
        let bytes: Int64
        let previewData: Data?

        func save(to output: URL) throws {
            if let previewData {
                try previewData.write(to: output, options: .withoutOverwriting)
            } else {
                let operation = ImageProcessor.Operation.compress(quality: Double(quality) / 100,
                                                                  longestEdge: max(width, height))
                try ImageProcessor.process(url, operation: operation, to: output)
            }
            let written = try ProcessingJob.Stamp(output).bytes
            guard written == bytes, written <= limit, written < stamp.bytes else {
                throw ProcessingJob.Problem.output
            }
        }
    }

    struct Blocked: Error {
        let name: String
        let original: Int64
        let minimum: Int64
        let edge: Int

        var achievableReduction: Int {
            guard minimum < original else { return 0 }
            return Int((original - minimum) * 100 / original)
        }
    }

    let target: CompressionTarget
    let keepOriginalDimensions: Bool
    let entries: [Entry]
    let sources: [URL]
    let sourceStamps: [ProcessingJob.Stamp]
    var skipped: Int { sources.count - entries.count }

    func validateSources() throws {
        guard try sources.map(ProcessingJob.Stamp.init) == sourceStamps else {
            throw ProcessingJob.Problem.changed
        }
    }
    let sizes: SizeChange
    let comparison: ImageComparison?

    var qualityLabel: String {
        let scores = entries.map(\.quality)
        guard let low = scores.min(), let high = scores.max() else { return "" }
        return (low == high ? "\(low)" : "\(low)–\(high)") + "/100"
    }
}

extension SizeEstimator {
    /// Work on one image at a time. Keep the preview JPEG for a single image,
    /// but only the settings and byte counts for a batch.
    func plan(_ target: CompressionTarget, inputs: [URL], keepOriginalDimensions: Bool = false) throws -> CompressionPlan {
        guard ContextTool.available(for: inputs).contains(.compress) else { throw ProcessingJob.Problem.unsupported }
        var entries: [CompressionPlan.Entry] = []
        var stamps: [ProcessingJob.Stamp] = []
        var comparison: ImageComparison?
        var original: Int64 = 0
        var output: Int64 = 0
        for url in inputs {
            try Task.checkCancellation()
            let stamp = try ProcessingJob.Stamp(url)
            stamps.append(stamp)
            let ceiling = target.limit(for: stamp.bytes)
            guard ceiling > 0 else { throw ProcessingJob.Problem.unsupported }
            if case .byteLimit = target, stamp.bytes <= ceiling { continue }
            let fit: ImageProcessor.JPEGFit
            do {
                fit = try ImageProcessor.fitJPEG(url, maxBytes: ceiling, keepOriginalDimensions: keepOriginalDimensions)
            } catch let problem as ImageProcessor.CannotFit {
                throw CompressionPlan.Blocked(name: url.lastPathComponent, original: stamp.bytes,
                                              minimum: problem.minimumBytes, edge: problem.longestEdge)
            }
            try Task.checkCancellation()
            let bytes = Int64(fit.data.count)
            guard bytes > 0, bytes <= ceiling, bytes < stamp.bytes else { throw ProcessingJob.Problem.output }
            if inputs.count == 1 { comparison = ImageComparison(original: url, jpeg: fit.data) }
            guard try ProcessingJob.Stamp(url) == stamp else { throw ProcessingJob.Problem.changed }
            entries.append(.init(url: url, stamp: stamp, quality: fit.quality,
                                 width: fit.width, height: fit.height,
                                 originalWidth: fit.originalWidth, originalHeight: fit.originalHeight,
                                 limit: ceiling, bytes: bytes, previewData: inputs.count == 1 ? fit.data : nil))
            original += stamp.bytes
            output += bytes
        }
        return CompressionPlan(target: target, keepOriginalDimensions: keepOriginalDimensions,
                               entries: entries, sources: inputs, sourceStamps: stamps,
                               sizes: SizeChange(input: original, output: output), comparison: comparison)
    }
}
