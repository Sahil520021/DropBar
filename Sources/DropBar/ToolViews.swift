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
    /// Selection count or a brief result, when several files are listed.
    var status: String?
    let actions: ShelfActions

    var body: some View {
        let tools = ContextTool.available(for: selected.map(\.url))
        let primary = Array(tools.prefix(shownCount(tools)))
        if let status {
            Text(status).font(.system(size: 13)).foregroundStyle(muted).monospacedDigit()
                .fixedSize().help(status)
            Spacer(minLength: 12)
        }
        Group {
            ForEach(primary) { tool in
                ActionButton(title: tool.rawValue, symbol: tool.symbol) { actions.configure(tool) }
                Spacer(minLength: 12)
            }
            if tools.count < 3 {
                ActionButton(title: "Copy", symbol: "doc.on.doc", action: actions.copy)
                Spacer(minLength: 12)
            }
            if tools.count < 2 {
                ActionButton(title: "Move…", symbol: "arrow.turn.up.right", action: actions.move)
                Spacer(minLength: 12)
            }
            FileActionsMenu(tools: tools, shown: primary.count, actions: actions)
                .frame(width: 42, height: 38)
                .overlay {
                    Image(systemName: "ellipsis").font(.system(size: 14, weight: .medium))
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                .padding(.horizontal, -12)
        }
        .disabled(selected.isEmpty)
        .opacity(selected.isEmpty ? 0.48 : 1)
    }

    /// Long names beside the count would be cut off. The third then moves into the menu.
    private func shownCount(_ tools: [ContextTool]) -> Int {
        let letters = tools.prefix(3).map(\.rawValue.count).reduce(0, +)
        return status != nil && letters > 24 ? 2 : 3
    }
}

/// The accent marks the choice. VoiceOver gets a native picker.
struct Segments<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let options: [(String, Value)]
    var padding: CGFloat = 13
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.1) { title, value in
                let chosen = value == selection
                Button { selection = value } label: {
                    Text(title).font(.system(size: 13, weight: chosen ? .semibold : .medium))
                        .foregroundStyle(chosen ? ink : Color(white: 0.81))
                        .padding(.horizontal, padding).frame(height: 25)
                        .background(chosen ? accent : .clear, in: RoundedRectangle(cornerRadius: 6.5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).focusable(false)
            }
        }
        .padding(3)
        .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 9))
        .overlay { if focused { RoundedRectangle(cornerRadius: 9).strokeBorder(accent, lineWidth: 1.5) } }
        .fixedSize()
        .focusable(interactions: .activate).focusEffectDisabled().focused($focused)
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            guard let index = options.firstIndex(where: { $0.1 == selection }) else { return .ignored }
            let next = index + (press.key == .leftArrow ? -1 : 1)
            if options.indices.contains(next) { selection = options[next].1 }
            return .handled
        }
        .accessibilityRepresentation {
            Picker(label, selection: $selection) {
                ForEach(options, id: \.1) { Text($0.0).tag($0.1) }
            }.pickerStyle(.segmented).labelsHidden()
        }
    }
}

/// A label on the left and its control on the right.
struct ToolLine<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 12) {
            Text(label).font(.system(size: 13.5)).foregroundStyle(Color(white: 0.81)).fixedSize()
            Spacer(minLength: 0)
            content
        }
        .padding(.horizontal, 4).frame(height: 31).padding(.top, 11)
    }
}

/// What the tool is working on.
struct SourceLine<Trailing: View>: View {
    let files: [ShelfItem]
    let label: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            Thumbnail(file: files.first, behind: files.count > 1 ? files[1] : nil,
                      size: CGSize(width: 42, height: 32), radius: 6)
            Text(label).font(.system(size: 14.5, weight: .medium)).lineLimit(1).truncationMode(.middle).help(label)
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 4).padding(.top, 4)
    }
}

struct SaveLine: View {
    @ObservedObject var state: ShelfState

    var body: some View {
        ToolLine(label: "Save as") {
            let kind = state.copies ? (state.sources.count == 1 ? "copy" : "copies")
                : state.sources.count == 1 ? "original" : "originals"
            Segments(label: "Save as", selection: $state.options.replacing,
                     options: [("New copy", false), ("Replace " + kind, true)])
        }
    }
}

struct ToolNote: View {
    let text: String?
    let isError: Bool
    let height: CGFloat

    var body: some View {
        if let text {
            Text(text).font(.system(size: 12.5)).foregroundStyle(isError ? accent : muted)
                .lineLimit(height > 22 ? 2 : 1).help(text)
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .bottomLeading)
                .padding(.horizontal, 4).padding(.top, 6).padding(.bottom, -6)
        }
    }

    static func height(_ text: String?) -> CGFloat {
        guard let text else { return 0 }
        return text.count > 60 ? 38 : 22
    }
}

/// Where the result goes, then the one button that makes it.
struct ToolFooter: View {
    let title: String
    var enabled = true
    /// Files that Replace would move to the Trash.
    let replacing: [URL]
    var showsFolder = true
    @ObservedObject var state: ShelfState
    let actions: ShelfActions
    let start: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if state.options.replacing {
                if let first = replacing.first {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 0) {
                            Text(replacing.count == 1 ? first.lastPathComponent : "\(replacing.count) files")
                                .truncationMode(.middle)
                            Text(replacing.count == 1 ? " goes to the Trash" : " go to the Trash").fixedSize()
                        }
                        Text("Photo date and location are removed")
                    }
                    .font(.system(size: 12)).foregroundStyle(muted).lineLimit(1)
                    .help("You can recover replaced files until the Trash is emptied.")
                    .accessibilityElement(children: .combine)
                }
            } else if showsFolder {
                OutputPicker(state: state, actions: actions)
            }
            Spacer(minLength: 0)
            Button(title, action: start).buttonStyle(PrimaryButtonStyle()).fixedSize()
                .keyboardShortcut(.defaultAction).disabled(!enabled)
        }
        .padding(.leading, 4).frame(height: 36)
    }
}

extension ContextTool {
    /// Labelled lines on this tool’s screen. Compress has its own layout.
    func lineCount(files: Int) -> Int {
        switch self {
        case .convert, .resize: 2
        case .mergePDF, .imagesToPDF: files > 1 ? 1 : 0
        default: estimatesSize ? 1 : 0
        }
    }
}

struct ToolEditor: View {
    let tool: ContextTool
    let files: [ShelfItem]
    @ObservedObject var state: ShelfState
    let actions: ShelfActions
    @State private var pixelText = "1280"
    /// Read once, since typing a size redraws this view.
    @State private var edges: [URL: Int] = [:]
    @State private var transparent = false

    private var note: String? {
        if invalidSize { return "Enter a whole number between 1 and 50,000." }
        if let error = state.jobError { return error }
        let warning = tool.warning(state.options, transparent: transparent)
        guard state.options.replacing else { return warning }
        let replaced = replacements
        let kept = state.sources.count - replaced.count
        if tool == .resize {
            if replaced.isEmpty { return "Already within \(pixelText) px. Choose a smaller size." }
            var parts = kept > 0 ? ["\(kept) already \(kept == 1 ? "fits" : "fit"), left as is."] : []
            if replaced.contains(where: { ImageProcessor.writableType($0.pathExtension) == nil }) {
                parts.append("WebP is saved as PNG.")
            }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        }
        let format = state.options.formatName
        if replaced.isEmpty { return "Already \(format). Choose another format." }
        let left = kept > 0 ? "\(kept) already \(format), left as is." : nil
        return [left, warning].compactMap { $0 }.joined(separator: " ").nonEmpty
    }

    private var replacements: [URL] {
        var options = state.options
        if tool == .resize { options.maxPixel = Int(pixelText) ?? 0 }
        return tool.replaceable(state.sources, options: options) { edges[$0] }
    }
    private var blocked: Bool { invalidSize || (state.options.replacing && replacements.isEmpty) }

    private var buttonTitle: String {
        if state.jobError != nil { return "Try again" }
        let count = state.options.replacing ? replacements.count : state.sources.count
        return tool.actionTitle(state.options, count: max(count, 1), copies: state.copies)
    }

    private var invalidSize: Bool {
        tool == .resize && !(1...50000).contains(Int(pixelText) ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SourceLine(files: files, label: state.sourceLabel) {}
            switch tool {
            case .convert:
                ToolLine(label: "Format") {
                    Segments(label: "Format", selection: $state.options.format,
                             options: [("JPEG", "jpg"), ("PNG", "png"), ("HEIC", "heic")])
                }
            case .resize:
                ToolLine(label: "Longest edge") {
                    Segments(label: "Longest edge", selection: $pixelText,
                             options: ["640", "1024", "1280", "1920"].map { ($0, $0) }, padding: 9)
                    HStack(spacing: 5) {
                        TextField("Custom", text: $pixelText).textFieldStyle(.plain)
                            .multilineTextAlignment(.trailing).monospacedDigit()
                            .accessibilityLabel("Custom longest edge in pixels")
                        Text("px").foregroundStyle(muted)
                    }
                    .font(.system(size: 13)).padding(.horizontal, 9).frame(width: 78, height: 31)
                    .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 9))
                }
            case .mergePDF, .imagesToPDF:
                if state.sources.count > 1 {
                    ToolLine(label: "Page order") { Text("Same as the shelf").font(.system(size: 13)) }
                }
            default:
                if tool.estimatesSize { EstimateLine(tool: tool, inputs: state.sources) }
            }
            if tool.canReplace { SaveLine(state: state) }
            ToolNote(text: note, isError: state.jobError != nil || invalidSize, height: state.noteHeight)
            Spacer(minLength: 0)
            ToolFooter(title: buttonTitle, enabled: !blocked, replacing: replacements, state: state, actions: actions) {
                if tool == .resize { state.options.maxPixel = Int(pixelText) ?? 0 }
                actions.start()
            }
        }
        .onAppear {
            pixelText = String(state.options.maxPixel)
            if tool == .convert { transparent = state.sources.contains(where: ImageProcessor.hasTransparency) }
            if tool == .resize { for url in state.sources { edges[url] = ImageProcessor.longestEdge(url) } }
        }
        .onChange(of: state.options) { _, _ in state.jobError = nil }
        .onChange(of: pixelText) { _, _ in state.jobError = nil }
        .onChange(of: ToolNote.height(note), initial: true) { _, height in
            state.noteHeight = height
            actions.resizePanel()
        }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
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
                Text(state.sourceLabel).font(.system(size: 14.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(state.cancelling ? "Cancelling…" : "Working…").font(.system(size: 13)).foregroundStyle(muted)
            }
            Spacer(minLength: 0)
            if let fraction = state.fraction {
                Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
            }
            Button(action: cancel) {
                Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(muted)
                    .frame(width: 30, height: 30).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(state.cancelling).accessibilityLabel("Cancel processing").help("Cancel (esc)")
        }
        .padding(.horizontal, 4).tint(accent).frame(maxHeight: .infinity)
    }
}

struct DropTargets: View {
    @ObservedObject var state: ShelfState
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @AppStorage("reduceMotion") private var minimalMotion = false
    private var reduced: Bool { systemReduced || minimalMotion }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 14) {
                PaperMark(spread: true).frame(width: 38, height: 38)
                Text(state.fileCount == 0 ? "Drop to hold" : "Add to shelf")
                    .font(.system(size: 20, design: .serif)).tracking(-0.4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(accent.opacity(state.dropChoice == .collect ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 12))
            Rectangle().fill(.white.opacity(0.11)).frame(height: 1)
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
        return HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(active ? ink : accent)
            Text(title).font(.system(size: 14, weight: .medium))
        }
        .foregroundStyle(active ? ink : .white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(active ? accent : .clear, in: RoundedRectangle(cornerRadius: 11))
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
                Image(systemName: "folder").foregroundStyle(muted)
                Text(state.folder?.lastPathComponent ?? "Choose folder").lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(muted)
            }
            .font(.system(size: 13)).foregroundStyle(Color(white: 0.81))
            .frame(height: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Save to " + (state.folder?.path ?? "a folder you choose"))
        .accessibilityLabel("Save to " + (state.folder?.lastPathComponent ?? "a folder you choose"))
    }
}

private struct EstimateLine: View {
    let tool: ContextTool
    let inputs: [URL]
    @State private var estimate: SizeChange?
    @State private var unavailable = false

    var body: some View {
        ToolLine(label: "New size") {
            HStack(spacing: 6) {
                if let size = estimate {
                    Text(SizeChange.format(size.input)).foregroundStyle(muted)
                    Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(muted)
                    Text("about " + SizeChange.format(size.output)).fontWeight(.medium)
                    Text(size.difference).foregroundStyle(size.output < size.input ? accent : muted).padding(.leading, 6)
                } else if unavailable {
                    Text("Estimate unavailable").foregroundStyle(muted)
                } else {
                    ProgressView().controlSize(.small)
                    Text("Estimating…").foregroundStyle(muted)
                }
            }
            .font(.system(size: 13)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.82)
        }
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
