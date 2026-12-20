import SwiftUI

@main
struct IconBuilder {
    @MainActor static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let artwork = ZStack {
            RoundedRectangle(cornerRadius: 186, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.23), Color(white: 0.028)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 836, height: 836)
            PaperMark().frame(width: 650, height: 650)
        }.frame(width: 1024, height: 1024)
        let renderer = ImageRenderer(content: artwork)
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                renderer.scale = CGFloat(points * scale) / 1024
                guard let image = renderer.cgImage,
                      let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                else { throw CocoaError(.fileWriteUnknown) }
                let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
                try data.write(to: folder.appendingPathComponent(name))
            }
        }
    }
}
