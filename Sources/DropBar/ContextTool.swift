import Foundation

/// Extensions decide which controls to show. Each processor validates the actual input.
enum ContextTool: String, Identifiable, Sendable {
    case compress = "Compress"
    case resize = "Resize"
    case convert = "Convert"
    case imagesToPDF = "Make PDF"
    case compressPDF = "Shrink PDF"
    case mergePDF = "Merge PDFs"
    case pdfToImages = "Export PNGs"
    case zip = "ZIP"
    case compressVideo = "Shrink video"
    case mp4 = "To MP4"
    case audio = "Extract audio"
    case m4a = "To M4A"

    var id: String { rawValue }

    /// Short enough to stay left of the camera cutout. The main button has the full name.
    var heading: String {
        switch self {
        case .compressPDF, .compressVideo: "Shrink"
        case .mergePDF: "Merge"
        case .pdfToImages: "Export"
        case .audio: "Extract"
        default: rawValue
        }
    }

    static func available(for urls: [URL]) -> [Self] {
        guard !urls.isEmpty else { return [] }
        let extensions = Set(urls.map { $0.pathExtension.lowercased() })
        if extensions.isSubset(of: ["jpg", "jpeg", "png", "heif", "heic", "tif", "tiff", "bmp", "webp"]) {
            return [.compress, .convert, .resize, .imagesToPDF, .zip]
        }
        if extensions == ["pdf"] { return urls.count == 1 ? [.compressPDF, .pdfToImages, .zip] : [.mergePDF, .zip] }
        if extensions.isSubset(of: ["mov", "m4v", "mp4"]) {
            return extensions == ["mp4"] ? [.compressVideo, .audio, .zip] : [.compressVideo, .mp4, .audio, .zip]
        }
        if extensions.isSubset(of: ["wav", "aif", "aiff", "caf", "mp3"]) { return [.m4a, .zip] }
        return [.zip]
    }

    var symbol: String {
        switch self {
        case .compress, .compressVideo, .compressPDF: "arrow.down.right.and.arrow.up.left"
        case .convert, .mp4, .m4a: "arrow.triangle.2.circlepath"
        case .resize: "aspectratio"
        case .imagesToPDF, .mergePDF: "doc.on.doc"
        case .pdfToImages: "photo.stack"
        case .zip: "archivebox"
        case .audio: "waveform"
        }
    }

    /// One output per input that can take over its row. Combining, splitting and
    /// extracting make something else, so those outputs get rows of their own.
    var makesVersion: Bool {
        [.compress, .convert, .resize, .compressPDF, .compressVideo, .mp4, .m4a].contains(self)
    }

    /// Only what the result loses. Labels and buttons cover the rest.
    func warning(_ options: ToolOptions, transparent: Bool) -> String? {
        switch self {
        case .compress where transparent, .convert where transparent && options.format == "jpg":
            "Transparent areas turn white."
        case .compressPDF: "For scans only. Pages become images, so text search, links and forms are lost."
        case .compressVideo: "Video resolution may decrease."
        default: nil
        }
    }

    /// Says what the main button will do.
    func actionTitle(_ options: ToolOptions, count: Int, copies: Bool = false) -> String {
        let one = count == 1
        if options.replacing {
            let format = self == .compress ? "JPEG" : options.formatName
            if self != .resize { return one ? "Replace with \(format)" : "Replace \(count) with \(format)" }
            return one ? (copies ? "Replace copy" : "Replace original")
                : "Replace \(count) " + (copies ? "copies" : "originals")
        }
        func copy(_ kind: String) -> String { one ? "Create \(kind) copy" : "Create \(count) \(kind) copies" }
        return switch self {
        case .compress: copy("JPEG")
        case .convert: copy(options.formatName)
        case .resize: one ? "Create resized PNG" : "Create \(count) resized PNGs"
        case .imagesToPDF: "Create PDF"
        case .compressPDF: "Shrink PDF"
        case .mergePDF: "Merge \(count) PDFs"
        case .pdfToImages: "Export PNGs"
        case .zip: "Create ZIP"
        case .compressVideo: one ? "Shrink video" : "Shrink \(count) videos"
        case .mp4: copy("MP4")
        case .audio: one ? "Extract audio" : "Extract \(count) audio files"
        case .m4a: copy("M4A")
        }
    }
}

struct ToolOptions: Equatable, Sendable {
    var compression = TargetDraft()
    var format = "jpg"
    var maxPixel = 1280
    /// Starts off for every job. Only an explicit choice may touch originals.
    var replacing = false

    var formatName: String { format == "jpg" ? "JPEG" : format.uppercased() }
}

enum DropChoice: Equatable {
    case collect, process(ContextTool), share, move

    static let height: CGFloat = 40
    static let gap: CGFloat = 8
    static let margin: CGFloat = 21
    static let bottom: CGFloat = 19

    /// Hit test in points relative to the top left of the shelf.
    static func resolve(point: CGPoint, size: CGSize, primary: ContextTool) -> Self {
        let width = (size.width - 2 * margin - 2 * gap) / 3
        for (index, action) in [Self.process(primary), .share, .move].enumerated() {
            let rect = CGRect(x: margin + CGFloat(index) * (width + gap),
                              y: size.height - bottom - height, width: width, height: height)
            if rect.contains(point) { return action }
        }
        return .collect
    }
}
