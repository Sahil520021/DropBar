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

    func explanation(_ options: ToolOptions) -> String {
        switch self {
        case .compress: "Smaller JPEG copies. Transparency becomes white."
        case .convert: options.format == "jpg" ? "JPEG copies use white for transparency." : "Convert at the original dimensions."
        case .resize: "Longest edge in pixels. Keep proportions and save as PNG."
        case .imagesToPDF: "One image per page, in shelf order."
        case .compressPDF: "For scans only. Pages become images. Text search, links and forms are lost in the copy."
        case .mergePDF: "Combine selected documents in shelf order."
        case .pdfToImages: "Save each page as a separate PNG."
        case .zip: "Create one ZIP archive from your selection."
        case .compressVideo: "Make a smaller MP4. Video resolution may decrease."
        case .mp4: "Export a high-quality MP4 copy."
        case .audio: "Save the audio track as an M4A file."
        case .m4a: "Convert audio to M4A."
        }
    }
}

struct ToolOptions: Equatable, Sendable {
    var compression = TargetDraft()
    var format = "jpg"
    var maxPixel = 1280
}

enum DropChoice: Equatable {
    case collect, process(ContextTool), share, move

    static let height: CGFloat = 52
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
