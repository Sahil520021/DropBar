import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Runs synchronously on the caller's worker. One source in, one new staged file out.
enum ImageProcessor {
    enum Operation: Sendable {
        case compress(quality: Double, longestEdge: Int? = nil)
        case convert(format: String)
        case resize(maxPixel: Int, type: UTType = .png)
    }

    struct JPEGFit: Sendable {
        let data: Data
        /// ImageIO quality in whole points, not a percentage of detail retained.
        let quality: Int
        let width: Int
        let height: Int
        let originalWidth: Int
        let originalHeight: Int
        var longestEdge: Int { max(width, height) }
        var resized: Bool { width != originalWidth || height != originalHeight }
    }

    struct CannotFit: LocalizedError {
        /// Actual encoded length at the lowest supported quality.
        let minimumBytes: Int64
        let longestEdge: Int

        var errorDescription: String? {
            "A smaller JPEG won’t fit at these dimensions. Increase the limit or resize the image."
        }
    }

    private enum Problem: String, LocalizedError {
        case input = "Choose a readable JPEG, PNG, HEIC, TIFF, BMP or WebP image."
        case large = "Choose an image up to 100 MB and 50 megapixels."
        case multiple = "Choose a still image with one frame or page."
        case settings = "Check the image size, format or quality."
        case encode = "Couldn’t encode this image. Try another format."
        case larger = "This JPEG wouldn’t be smaller. Try lower quality or resize the image."

        var errorDescription: String? { rawValue }
    }

    /// Favor the largest frame that can sustain a moderate encoder setting.
    /// Size is measured, never inferred from the quality number. At the smallest
    /// allowed frame, let quality fall further before reporting an impossible cap.
    static func fitJPEG(_ input: URL, maxBytes: Int64,
                        keepOriginalDimensions: Bool = true) throws -> JPEGFit {
        guard maxBytes > 0 else { throw Problem.settings }
        let (original, originalSize) = try decode(input)
        let limit = min(maxBytes, Int64(originalSize) - 1)
        let fullEdge = max(original.width, original.height)
        let smallest = min(128, fullEdge)
        let preferred = 60

        func trial(edge: Int, quality: Int) throws -> NSData {
            let image = try scaled(original, longestEdge: edge)
            return try encoded(image, format: .jpeg, quality: Double(quality) / 100)
        }

        var edge = fullEdge
        // Avoid resampling for a marginal improvement in the quality setting.
        var quality = keepOriginalDimensions ? 10 : 55
        var best = try trial(edge: edge, quality: quality)
        if !keepOriginalDimensions && best.length > limit {
            // Bisect the scale range geometrically. Using the same probes for
            // nearby limits avoids jumping to smaller dimensions as the cap rises.
            var low = smallest
            var high = fullEdge - 1
            var fittingEdge: Int?
            for _ in 0..<9 {
                guard low <= high else { break }
                let next = Int(sqrt(Double(low) * Double(high)))
                let candidate = try trial(edge: next, quality: preferred)
                if candidate.length <= limit {
                    best = candidate
                    fittingEdge = next
                    low = next + 1
                } else {
                    high = next - 1
                }
                if fittingEdge != nil && high - low < max(2, next / 100) { break }
            }
            if let fittingEdge {
                quality = preferred
                edge = fittingEdge
            } else {
                edge = smallest
                quality = 10
                best = try trial(edge: edge, quality: quality)
                // Converting a tiny or grayscale image to a scaled RGB frame can
                // increase overhead. Smart must fit every target the lock can fit.
                if best.length > limit, edge != fullEdge {
                    let full = try trial(edge: fullEdge, quality: quality)
                    if full.length < best.length {
                        edge = fullEdge
                        best = full
                    }
                }
            }
        }
        guard best.length <= limit else {
            throw CannotFit(minimumBytes: Int64(best.length), longestEdge: edge)
        }

        let image = try scaled(original, longestEdge: edge)
        var high = 100
        while quality < high {
            let mid = (quality + high + 1) / 2
            let candidate = try encoded(image, format: .jpeg, quality: Double(mid) / 100)
            if candidate.length <= limit {
                best = candidate
                quality = mid
            } else {
                high = mid - 1
            }
        }
        try Task.checkCancellation()
        return JPEGFit(data: best as Data, quality: quality, width: image.width, height: image.height,
                       originalWidth: original.width, originalHeight: original.height)
    }

    /// Preview and batch export must use the same resampling path.
    private static func scaled(_ original: CGImage, longestEdge: Int) throws -> CGImage {
        try Task.checkCancellation()
        let longest = max(original.width, original.height)
        guard longestEdge > 0, longestEdge <= longest else { throw Problem.settings }
        if longestEdge == longest { return original }
        let scale = Double(longestEdge) / Double(longest)
        let width = max(1, Int((Double(original.width) * scale).rounded()))
        let height = max(1, Int((Double(original.height) * scale).rounded()))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Problem.encode }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.interpolationQuality = .high
        context.draw(original, in: bounds)
        guard let result = context.makeImage() else { throw Problem.encode }
        return result
    }

    static func process(_ input: URL, operation: Operation, to output: URL) throws {
        guard output.isFileURL else { throw Problem.input }
        let format: UTType
        var quality: Double?
        var maximum: Int?
        var jpegEdge: Int?
        switch operation {
        case .compress(let level, let edge):
            jpegEdge = edge
            format = .jpeg
            quality = level
        case .convert(let name):
            switch name.lowercased() {
            case "jpg", "jpeg": format = .jpeg
            case "heic": format = .heic
            case "png": format = .png
            default: throw Problem.settings
            }
            if format != .png { quality = 0.9 }
        case .resize(let maxPixel, let type):
            guard maxPixel > 0 else { throw Problem.settings }
            format = type
            if type == .jpeg || type == .heic { quality = 0.9 }
            maximum = maxPixel
        }

        let (decoded, originalSize) = try decode(input, maximum: maximum)
        let image = try jpegEdge.map { try scaled(decoded, longestEdge: $0) } ?? decoded
        let data = try encoded(image, format: format, quality: quality)
        if case .compress = operation, data.length >= originalSize { throw Problem.larger }
        try write(data as Data, to: output)
    }

    /// ImageIO reports truncated files as complete, so compare the saved bytes instead.
    static func write(_ data: Data, to output: URL) throws {
        try data.write(to: output, options: .withoutOverwriting)
        guard try Data(contentsOf: output) == data else { throw Problem.encode }
    }

    /// Decode a finished output before anything happens to its original.
    static func verify(_ output: URL) throws {
        try autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(output as CFURL, nil), CGImageSourceGetCount(source) == 1,
                  CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) != nil,
                  CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw Problem.encode }
        }
    }

    /// Formats a resized replacement can keep. macOS reads WebP but cannot write it.
    static func writableType(_ ext: String) -> UTType? {
        switch ext.lowercased() {
        case "jpg", "jpeg": .jpeg
        case "png": .png
        case "heic", "heif": .heic
        case "tif", "tiff": .tiff
        case "bmp": .bmp
        default: nil
        }
    }

    /// Reads the header only. JPEG output fills these areas with white.
    static func hasTransparency(_ input: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return false }
        return properties[kCGImagePropertyHasAlpha] as? Bool ?? false
    }

    /// Reads the header only.
    static func longestEdge(_ input: URL) -> Int? {
        guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return max(width, height)
    }

    static func jpegSize(_ input: URL, quality: Double) throws -> Int64 {
        let (image, _) = try decode(input)
        return Int64(try encoded(image, format: .jpeg, quality: quality).length)
    }

    private static func decode(_ input: URL, maximum: Int? = nil) throws -> (CGImage, Int) {
        try autoreleasepool {
            try Task.checkCancellation()
            var current = input
            current.removeAllCachedResourceValues()
            guard current.isFileURL,
                  let info = try? current.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true,
                  let bytes = info.fileSize, bytes > 0 else { throw Problem.input }
            guard bytes <= 100_000_000 else { throw Problem.large }

            let formats: Set<UTType> = [.jpeg, .png, .heic, .heif, .tiff, .bmp, .webP]
            guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
                  let identifier = CGImageSourceGetType(source),
                  let type = UTType(identifier as String), formats.contains(type),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0
            else { throw Problem.input }
            guard CGImageSourceGetCount(source) == 1 else { throw Problem.multiple }
            guard width <= 50_000_000 / height else { throw Problem.large }

            let longest = min(max(width, height), maximum ?? Int.max)
            // Apply EXIF orientation to the pixels. Request the full source rather
            // than any low-resolution preview embedded by the camera.
            let decode: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: longest,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, decode as CFDictionary),
                  CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw Problem.input }
            if maximum == nil {
                let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
                let sideways = (5...8).contains(orientation)
                guard image.width == (sideways ? height : width),
                      image.height == (sideways ? width : height) else { throw Problem.input }
            }
            try Task.checkCancellation()
            return (image, bytes)
        }
    }

    private static func encoded(_ image: CGImage, format: UTType, quality: Double?) throws -> NSData {
        try autoreleasepool {
            try Task.checkCancellation()
            var options: [CFString: Any] = [:]
            if let quality {
                guard (0...1).contains(quality) else { throw Problem.settings }
                options[kCGImageDestinationLossyCompressionQuality] = quality
            }
            let buffer = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(buffer, format.identifier as CFString, 1, nil)
            else { throw Problem.encode }
            if format == .jpeg {
                options[kCGImageDestinationBackgroundColor] = CGColor(gray: 1, alpha: 1)
            }
            // ImageIO writes raw pixels unless asked. LZW is lossless and opens everywhere.
            if format == .tiff { options[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: 5] }
            CGImageDestinationAddImage(destination, image, options as CFDictionary)
            guard CGImageDestinationFinalize(destination), buffer.length > 0 else { throw Problem.encode }
            try Task.checkCancellation()
            return buffer
        }
    }
}
