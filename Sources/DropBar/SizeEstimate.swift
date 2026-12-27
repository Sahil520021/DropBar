import Compression
import Foundation

struct SizeChange: Sendable, Equatable {
    let input: Int64
    let output: Int64

    var summary: String {
        guard input > 0, input != output else { return "No savings" }
        return "\(Self.format(abs(input - output))) \(input > output ? "smaller" : "larger") (\(percent)%)"
    }

    /// Never rounds a real difference to nothing, or a remainder to everything.
    private var percent: String {
        let percent = Double(abs(input - output)) / Double(input) * 100
        return percent < 1 ? "<1" : (percent > 99 && percent < 100 ? ">99" : String(Int(percent.rounded())))
    }

    /// “75% smaller”, or an honest “larger” or “Same size”.
    var difference: String {
        guard input > 0, input != output else { return "Same size" }
        return "\(percent)% \(input > output ? "smaller" : "larger")"
    }

    /// The same for a narrow line.
    var shortDifference: String? {
        guard input > 0, input != output else { return nil }
        return (input > output ? "−" : "+") + "\(percent)%"
    }

    static func format(_ bytes: Int64) -> String {
        let units: [(Int64, String)] = [(1_000_000_000, "GB"), (1_000_000, "MB"), (1_000, "KB")]
        guard let (divisor, unit) = units.first(where: { bytes >= $0.0 }) else { return "\(bytes) B" }
        let value = Double(bytes) / Double(divisor)
        return value.formatted(.number.precision(.fractionLength(0...(value < 10 ? 2 : 1)))) + " " + unit
    }

    static func total(_ urls: [URL]) throws -> Int64 {
        try urls.reduce(0) { total, url in
            var file = url
            file.removeAllCachedResourceValues()
            let info = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true,
                  let size = info.fileSize, Int64(size) <= Int64.max - total else { throw ProcessingJob.Problem.changed }
            return total + Int64(size)
        }
    }
}

extension ContextTool {
    var estimatesSize: Bool {
        [.compress, .compressPDF, .compressVideo, .zip].contains(self)
    }
}

/// Serialize trial encodes so slider updates cannot decode multiple large photos at once.
actor SizeEstimator {
    static let shared = SizeEstimator()

    func estimate(_ tool: ContextTool, inputs: [URL]) async throws -> SizeChange {
        guard tool.estimatesSize, ContextTool.available(for: inputs).contains(tool) else {
            throw ProcessingJob.Problem.unsupported
        }
        let original = try SizeChange.total(inputs)
        var total: Int64 = tool == .zip ? 22 : 0
        for input in inputs {
            try Task.checkCancellation()
            let length: Int64
            switch tool {
            case .compressPDF:
                length = try DocumentProcessor.estimatedScanSize(input)
            case .compressVideo:
                length = try await MediaProcessor.estimatedSize(input)
            case .zip:
                length = try zipMember(input)
            default: throw ProcessingJob.Problem.unsupported
            }
            guard length > 0, length <= Int64.max - total else { throw ProcessingJob.Problem.output }
            total += length
        }
        return SizeChange(input: original, output: total)
    }

    // Approximate DEFLATE from evenly spaced data, including per-file ZIP headers.
    private func zipMember(_ url: URL) throws -> Int64 {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        let overhead = Int64(76 + 2 * url.lastPathComponent.utf8.count)
        guard size > 0 else { return overhead }
        let length = min(size, 65_536)
        let offsets: [UInt64] = size <= length ? [0] : [0, (size - length) / 2, size - length]
        var sum = 0
        for offset in offsets {
            try Task.checkCancellation()
            try file.seek(toOffset: offset)
            guard let bytes = try file.read(upToCount: Int(length)), bytes.count == length else {
                throw ProcessingJob.Problem.changed
            }
            var buffer = [UInt8](repeating: 0, count: bytes.count)
            let compressed = bytes.withUnsafeBytes { raw in
                compression_encode_buffer(&buffer, bytes.count, raw.bindMemory(to: UInt8.self).baseAddress!,
                                          bytes.count, nil, COMPRESSION_ZLIB)
            }
            sum += compressed == 0 ? bytes.count : compressed
        }
        return overhead + Int64(Double(size) * Double(sum) / (Double(offsets.count) * Double(length)))
    }
}
