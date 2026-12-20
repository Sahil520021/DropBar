import SwiftUI

/// Compare the original and the trial JPEG at the same crop before writing a file.
struct TargetComparison: View {
    let comparison: ImageComparison
    @State private var fraction = 0.5
    @State private var enlarged = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("reduceMotion") private var minimalMotion = false

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let aspect = CGFloat(comparison.before.width) / CGFloat(comparison.before.height)
            let width = min(size.width, size.height * aspect) * (enlarged ? 2 : 1)
            // Only count visible image pixels, excluding the letterbox margins.
            let visible = max(1, min(width, size.width))
            let inset = (size.width - visible) / 2
            let split = inset + visible * fraction

            ZStack {
                layer(comparison.after, width: width, aspect: aspect, viewport: size)
                layer(comparison.before, width: width, aspect: aspect, viewport: size)
                    .mask(alignment: .leading) { Rectangle().frame(width: split) }
                Rectangle().fill(.white).frame(width: 1)
                    .shadow(color: .black.opacity(0.6), radius: 1)
                    .position(x: split, y: size.height / 2)
                Image(systemName: "chevron.left.chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.black).frame(width: 25, height: 25)
                    .background(.white, in: Circle()).shadow(color: .black.opacity(0.35), radius: 3)
                    .position(x: max(13, min(split, size.width - 13)), y: size.height / 2)
                VStack {
                    HStack {
                        tag("Original").opacity(split > 66 ? 1 : 0)
                        Spacer()
                        tag("JPEG").opacity(size.width - split > 52 ? 1 : 0)
                    }
                    Spacer()
                }.padding(8)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
            .comparisonPointer()
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                focused = true
                fraction = min(1, max(0, (value.location.x - inset) / visible))
            })
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .onKeyPress(.leftArrow) { adjust(-0.05); return .handled }
            .onKeyPress(.rightArrow) { adjust(0.05); return .handled }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Original and JPEG comparison")
            .accessibilityValue("Original \(Int((fraction * 100).rounded()))% visible")
            .accessibilityHint("Move left to reveal more JPEG, right to reveal more original.")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: adjust(0.05)
                case .decrement: adjust(-0.05)
                @unknown default: break
                }
            }
            .overlay(alignment: .bottomTrailing) { zoomButton }
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func adjust(_ delta: Double) {
        fraction = min(1, max(0, fraction + delta))
    }

    private func layer(_ image: CGImage, width: CGFloat, aspect: CGFloat, viewport: CGSize) -> some View {
        Image(decorative: image, scale: 1)
            .resizable().frame(width: width, height: width / aspect)
            .frame(width: viewport.width, height: viewport.height)
            .background(Color(white: 0.085))
    }

    private func tag(_ label: String) -> some View {
        Text(label).font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 3)
            .background(.black.opacity(0.72), in: Capsule())
    }

    private var zoomButton: some View {
        let title = enlarged ? "Fit image" : "Enlarge center detail"
        return Button {
            withAnimation(reduceMotion || minimalMotion ? nil : .easeOut(duration: 0.18)) {
                enlarged.toggle()
            }
        } label: {
            Image(systemName: enlarged ? "minus.magnifyingglass" : "plus.magnifyingglass")
                .font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
                .frame(width: 29, height: 29).background(.black.opacity(0.72), in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title).padding(7)
    }
}

private extension View {
    @ViewBuilder
    func comparisonPointer() -> some View {
        if #available(macOS 15, *) { pointerStyle(.columnResize) } else { self }
    }
}
