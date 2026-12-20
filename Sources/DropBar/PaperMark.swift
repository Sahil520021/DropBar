import SwiftUI

/// Three miniature prints drawn at the point size of the control or app icon.
struct PaperMark: View {
    var spread = false

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let width = side * 0.65
            let height = side * 0.76
            let radius = side * 0.09
            ZStack {
                paper([0x8dbbff, 0x3443ce], radius: radius)
                    .rotationEffect(.degrees(spread ? -31 : -22))
                    .offset(x: -side * (spread ? 0.21 : 0.14), y: side * 0.05)
                paper([0xe5cbff, 0x8750ed], radius: radius)
                    .rotationEffect(.degrees(spread ? -10 : -5))
                    .offset(y: -side * 0.06)
                postcard(width: width, height: height)
                    .rotationEffect(.degrees(spread ? 19 : 12))
                    .offset(x: side * (spread ? 0.21 : 0.13), y: side * 0.04)
            }
            .frame(width: width, height: height)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .accessibilityHidden(true)
    }

    private func paper(_ colors: [Int], radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(LinearGradient(colors: colors.map(ink), startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(.white.opacity(0.45), lineWidth: radius * 0.09))
            .shadow(color: .black.opacity(0.32), radius: radius * 0.7, y: radius * 0.2)
    }

    private func postcard(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            LinearGradient(colors: [ink(0xff8a75), ink(0xffce8d), ink(0xffdeb0)],
                           startPoint: .top, endPoint: .bottom)
            Circle().fill(ink(0xfff3cb)).frame(width: width * 0.34)
                .offset(x: width * 0.14, y: -height * 0.18)
            Path { path in
                path.move(to: CGPoint(x: 0, y: height * 0.36))
                path.addCurve(to: CGPoint(x: width, y: height * 0.73),
                              control1: CGPoint(x: width * 0.5, y: height * 0.37),
                              control2: CGPoint(x: width * 0.46, y: height * 0.71))
                path.addLine(to: CGPoint(x: width, y: height))
                path.addLine(to: CGPoint(x: 0, y: height))
            }.fill(ink(0xb65082))
            Path { path in
                path.move(to: CGPoint(x: 0, y: height * 0.76))
                path.addCurve(to: CGPoint(x: width, y: height * 0.45),
                              control1: CGPoint(x: width * 0.56, y: height * 0.8),
                              control2: CGPoint(x: width * 0.52, y: height * 0.45))
                path.addLine(to: CGPoint(x: width, y: height))
                path.addLine(to: CGPoint(x: 0, y: height))
            }.fill(LinearGradient(colors: [ink(0x593dbc), ink(0x1d245f)], startPoint: .top, endPoint: .bottom))
        }
        .clipShape(RoundedRectangle(cornerRadius: width * 0.14))
        .overlay(RoundedRectangle(cornerRadius: width * 0.14)
            .strokeBorder(ink(0xfff5ea), lineWidth: width * 0.055))
        .shadow(color: .black.opacity(0.32), radius: width * 0.09, y: width * 0.05)
    }

    private func ink(_ value: Int) -> Color {
        Color(red: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255,
              blue: Double(value & 255) / 255)
    }
}
