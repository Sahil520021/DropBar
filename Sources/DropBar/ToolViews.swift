import SwiftUI

enum ShelfStage {
    case shelf
    case configure(ContextTool)
    case running(ContextTool)

    var isShelf: Bool {
        if case .shelf = self { return true }
        return false
    }

    var busy: Bool {
        if case .running = self { return true }
        return false
    }
}

struct ActionStrip: View {
    let selected: [ShelfItem]
    let actions: ShelfActions

    var body: some View {
        let tools = ContextTool.available(for: selected.map(\.url))
        let primary = Array(tools.prefix(3))
        HStack(spacing: 7) {
            ForEach(primary) { tool in
                Button { actions.configure(tool) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tool.symbol).font(.system(size: 13))
                        Text(tool.rawValue)
                    }.lineLimit(1).minimumScaleFactor(0.85)
                }
                .buttonStyle(ShelfButtonStyle())
                .help(tool.rawValue)
            }
            if primary.count < 3 {
                Button(action: actions.copy) { Label("Copy", systemImage: "doc.on.doc") }
                    .buttonStyle(ShelfButtonStyle())
            }
            if primary.count < 2 {
                Button(action: actions.move) { Label("Move…", systemImage: "arrow.turn.up.right") }
                    .buttonStyle(ShelfButtonStyle())
            }
            FileActionsMenu(tools: tools, actions: actions)
                .frame(width: 42, height: 38)
                .overlay(Image(systemName: "ellipsis").allowsHitTesting(false).accessibilityHidden(true))
                .background(Color(white: 0.15), in: RoundedRectangle(cornerRadius: 11))
        }
        .frame(height: 38)
        .disabled(selected.isEmpty)
        .opacity(selected.isEmpty ? 0.48 : 1)
    }
}

struct ToolEditor: View {
    let tool: ContextTool
    @ObservedObject var state: ShelfState
    let actions: ShelfActions
    @State private var pixelText = "1280"
    private var detail: String {
        if invalidSize { return "Enter a whole number between 1 and 50,000." }
        return state.jobError ?? tool.explanation(state.options)
    }

    private var invalidSize: Bool {
        tool == .resize && !(1...50000).contains(Int(pixelText) ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: tool.symbol).foregroundStyle(accent).accessibilityHidden(true)
                Text(tool.rawValue).font(.system(size: 20, design: .serif)).layoutPriority(1)
                Spacer()
                Text(state.sourceLabel).truncationMode(.middle).lineLimit(1).foregroundStyle(muted).help(state.sourceLabel)
            }
            Text(detail)
                .foregroundStyle(state.jobError == nil && !invalidSize ? muted : accent)
                .font(.system(size: 13)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .help(detail)
            switch tool {
            case .convert:
                Picker("Format", selection: $state.options.format) {
                    Text("JPEG").tag("jpg")
                    Text("PNG").tag("png")
                    Text("HEIC").tag("heic")
                }.pickerStyle(.segmented)
            case .resize:
                HStack {
                    ForEach(["640", "1024", "1280", "1920"], id: \.self) { size in
                        Button { pixelText = size } label: {
                            Text(size).frame(width: 57, height: 28)
                                .foregroundStyle(pixelText == size ? .black : .white)
                                .background(pixelText == size ? accent : Color(white: 0.15),
                                            in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain).accessibilityLabel(size + " pixels")
                    }
                    Spacer()
                    TextField("Custom", text: $pixelText)
                        .frame(width: 72).accessibilityLabel("Custom longest edge in pixels")
                    Text("px").foregroundStyle(muted)
                }
            default: EmptyView()
            }
            if tool.estimatesSize {
                EstimateRow(tool: tool, inputs: state.sources)
            }
            OutputPicker(state: state, actions: actions)
            Spacer(minLength: 0)
            HStack {
                Button("Back", action: actions.back).buttonStyle(ShelfButtonStyle())
                Button {
                    if tool == .resize { state.options.maxPixel = Int(pixelText) ?? 0 }
                    actions.start()
                } label: {
                    Text(state.jobError == nil ? "Create copy" : "Try again")
                        .fontWeight(.semibold).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .foregroundStyle(.black).background(accent, in: RoundedRectangle(cornerRadius: 11))
                }
                .buttonStyle(.plain).keyboardShortcut(.defaultAction).disabled(invalidSize)
                .opacity(invalidSize ? 0.5 : 1)
            }.frame(height: 38)
        }
        .padding(.top, 10)
        .onAppear { pixelText = String(state.options.maxPixel) }
        .onChange(of: state.options) { _, _ in state.jobError = nil }
    }
}

struct JobProgress: View {
    let tool: ContextTool
    @ObservedObject var state: ShelfState
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            if let fraction = state.fraction {
                ProgressView(value: fraction).progressViewStyle(.circular)
                    .accessibilityLabel(tool.rawValue)
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("Processing")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(state.cancelling ? "Cancelling…" : tool.rawValue).fontWeight(.medium)
                Text(state.sourceLabel).lineLimit(1).truncationMode(.middle).foregroundStyle(muted)
            }
            Spacer(minLength: 0)
            if let fraction = state.fraction {
                Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
            }
            Button(action: cancel) {
                Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(muted)
            }.buttonStyle(.plain).disabled(state.cancelling).accessibilityLabel("Cancel processing")
        }
        .tint(accent).frame(maxHeight: .infinity)
    }
}

struct DropTargets: View {
    @ObservedObject var state: ShelfState
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @AppStorage("reduceMotion") private var minimalMotion = false
    private var reduced: Bool { systemReduced || minimalMotion }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 16) {
                PaperMark(spread: true).frame(width: 48, height: 48)
                Text(state.fileCount == 0 ? "Drop to hold" : "Add to shelf")
                    .font(.system(size: 20, design: .serif))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.09), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16)
                .strokeBorder(state.dropChoice == .collect ? accent : .clear))
            HStack(spacing: DropChoice.gap) {
                zone(.process(state.dropTool), state.dropTool.rawValue, state.dropTool.symbol)
                zone(.share, "Share", "square.and.arrow.up")
                zone(.move, "Move…", "arrow.turn.up.right")
            }
            .frame(height: DropChoice.height)
        }
        .animation(reduced ? nil : .easeOut(duration: 0.12), value: state.dropChoice)
    }

    private func zone(_ choice: DropChoice, _ title: String, _ symbol: String) -> some View {
        let active = state.dropChoice == choice
        return VStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 15))
            Text(title).font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(active ? .black : .white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(active ? accent : Color(white: 0.15), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct FileStack: View {
    let items: [ShelfItem]
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @AppStorage("reduceMotion") private var minimalMotion = false
    private var reduced: Bool { systemReduced || minimalMotion }

    var body: some View {
        ZStack {
            ForEach(Array(items.suffix(3))) { file in
                let depth = items.suffix(3).firstIndex(where: { $0.id == file.id }).map { items.count - 1 - $0 } ?? 0
                Image(nsImage: file.preview).resizable().scaledToFit()
                    .frame(width: 21, height: 22)
                    .background(Color(white: 0.15), in: RoundedRectangle(cornerRadius: 4))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .rotationEffect(.degrees(Double(depth) * -12))
                    .offset(x: CGFloat(depth) * -4)
                    .transition(reduced ? .identity : .move(edge: .trailing).combined(with: .opacity))
            }
        }
        .overlay(alignment: .topTrailing) {
            if items.count > 1 {
                Text(items.count > 99 ? "99+" : String(items.count))
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.black).padding(.horizontal, 4).frame(height: 14)
                    .background(accent, in: Capsule()).offset(x: 10, y: -3)
                    .contentTransition(.numericText())
            }
        }
        .animation(reduced ? nil : .spring(duration: 0.25, bounce: 0.12), value: items.last?.id)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(items.count) files")
    }
}

struct OutputPicker: View {
    @ObservedObject var state: ShelfState
    let actions: ShelfActions

    var body: some View {
        Button(action: actions.pickOutput) {
            HStack(spacing: 6) {
                Image(systemName: "folder")
                Text("Save to").foregroundStyle(muted)
                Text(state.folder?.lastPathComponent ?? "Choose folder").lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.caption).foregroundStyle(muted)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(state.folder?.path ?? "Choose folder")
    }
}

private struct EstimateRow: View {
    let tool: ContextTool
    let inputs: [URL]
    @State private var estimate: SizeChange?
    @State private var unavailable = false

    var body: some View {
        HStack(spacing: 6) {
            if let size = estimate {
                Text(SizeChange.format(size.input))
                Image(systemName: "arrow.right").foregroundStyle(muted)
                Text("≈ " + SizeChange.format(size.output))
                Spacer(minLength: 3)
                Text(size.summary).foregroundStyle(size.output < size.input ? accent : muted)
            } else if unavailable {
                Text("Size estimate unavailable").foregroundStyle(muted)
            } else {
                ProgressView().controlSize(.small)
                Text("Estimating size…").foregroundStyle(muted)
            }
        }
        .font(.system(size: 12, weight: .medium)).monospacedDigit()
        .lineLimit(1).minimumScaleFactor(0.82)
        .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
        .background(Color(white: 0.10), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Estimate for the entire selection")
        .task {
            do {
                let result = try await SizeEstimator.shared.estimate(tool, inputs: inputs)
                try Task.checkCancellation()
                estimate = result
            } catch {
                if !Task.isCancelled { unavailable = true }
            }
        }
    }
}
