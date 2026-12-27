import SwiftUI
import ServiceManagement

let accent = Color(red: 0.98, green: 0.75, blue: 0.57)
let muted = Color(white: 0.72)
let ink = Color(red: 0.086, green: 0.051, blue: 0.024)

@MainActor
final class ShelfState: ObservableObject {
    @Published var expanded = false
    @Published var compact = false
    static let peekSize = NSSize(width: 316, height: 86)
    static let fullSize = NSSize(width: 452, height: 166)
    /// Lines showing on the shelf, including any earlier versions that are open.
    @Published var fileCount = 0
    /// One file fills the width, with its earlier versions below it when open.
    @Published var listed = false
    /// A message needs its own line above the actions when several files are listed.
    @Published var hasIssue = false
    @Published var moving = false
    @Published var stage: ShelfStage = .shelf
    @Published var dropTool: ContextTool = .zip
    @Published var dropChoice: DropChoice = .collect
    @Published var fraction: Double?
    @Published var cancelling = false
    @Published var options = ToolOptions()
    @Published var comparing = false
    @Published var folder: URL?
    @Published var jobError: String?
    /// Room for a warning or error above the footer of a tool.
    @Published var noteHeight: CGFloat = 0
    /// The files in use are copies DropBar made, so Replace must not call them originals.
    var copies = false
    var sourceLabel = ""
    var sources: [URL] = []
    var busy: Bool { moving || stage.busy }
    var openSize: NSSize {
        let width = Self.fullSize.width
        switch stage {
        case .configure(.compress): return NSSize(width: width, height: (comparing ? 484 : 329) + noteHeight)
        case .configure(let tool):
            let lines = CGFloat(tool.lineCount(files: sources.count))
            return NSSize(width: width, height: 152 + 42 * lines + noteHeight)
        case .running: return NSSize(width: width, height: 108)
        case .shelf: break
        }
        if fileCount > 1 && !listed {
            return NSSize(width: width, height: Self.fullSize.height + 7 + Self.listHeight(fileCount - 1))
        }
        guard fileCount > 1 else { return Self.fullSize }
        return NSSize(width: width, height: 106 + Self.listHeight(fileCount) + (hasIssue ? 24 : 0))
    }

    /// A long list ends partway through a row to show that it scrolls.
    static func listHeight(_ count: Int) -> CGFloat {
        (FileRow.height * (count > 5 ? 5.5 : CGFloat(count))).rounded()
    }
    var size: NSSize { compact ? Self.peekSize : openSize }
    @Published var pinned = false
    @Published var targeted = false
    @Published var unsupported = false
    @Published var hasNotch = false
    /// Space for a tool’s name before the camera cutout.
    @Published var headingWidth: CGFloat = 200
    @Published var shortcut: ShortcutChoice = .off
    @Published var shortcutConflict = false
    @Published var loginStatus = SMAppService.Status.notRegistered
    @Published private(set) var feedback: String?
    /// The same message for the narrow space beside the actions.
    @Published private(set) var shortFeedback: String?
    private var timer: Task<Void, Never>?

    func notify(_ text: String?, short: String? = nil, seconds: Double = 1.5) {
        timer?.cancel()
        feedback = text
        shortFeedback = short ?? text
        guard text != nil else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.notify(nil) }
        }
    }
}

struct ShelfActions {
    let expand: () -> Void
    let choose: () -> Void
    let hide: () -> Void
    let copy: () -> Void
    let share: () -> Void
    let reveal: () -> Void
    let move: () -> Void
    let locate: (UUID) -> Void
    let remove: (UUID) -> Void
    let clear: () -> Void
    var setShortcut: (ShortcutChoice) -> Void = { _ in }
    var configure: (ContextTool) -> Void = { _ in }
    var start: () -> Void = {}
    var saveJPEG: (CompressionPlan) -> Void = { _ in }
    var back: () -> Void = {}
    var pickOutput: () -> Void = {}
    var resizePanel: () -> Void = {}
    var toggleEarlier: (UUID) -> Void = { _ in }
}

struct ShelfView: View {
    @ObservedObject var store: ShelfStore
    @ObservedObject var state: ShelfState
    let actions: ShelfActions
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @AppStorage("reduceMotion") private var minimalMotion = false
    private var reduceMotion: Bool { systemReduced || minimalMotion }
    @FocusState private var focus: RowFocus?
    /// The arrival the list has already scrolled to.
    @State private var shown: UUID?

    private var fullShelf: some View {
        VStack(spacing: 0) {
            header.frame(height: 38)
            switch state.stage {
            case .running(let tool):
                JobProgress(tool: tool, state: state, cancel: actions.back)
            case .configure(.compress):
                CompressionEditor(files: sources, state: state, actions: actions)
            case .configure(let tool):
                ToolEditor(tool: tool, files: sources, state: state, actions: actions)
            case .shelf:
                if state.moving {
                    HStack(spacing: 12) {
                        ProgressView().controlSize(.small)
                        Text("Moving files…")
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if state.unsupported {
                    Text("Drop local files that can be copied.").foregroundStyle(accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if state.targeted {
                    DropTargets(state: state).padding(.top, 4)
                } else {
                    shelf
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: state.targeted)
        .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: state.stage.isShelf)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: store.visible.map(\.id))
        // A focus ring is for the keyboard. A click already shows what it did.
        .onChange(of: focus) { _, new in
            if new != nil, [.leftMouseDown, .leftMouseUp].contains(NSApp.currentEvent?.type) { focus = nil }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 21)
        .padding(.bottom, 19)
    }

    /// The held files a tool screen is about to use.
    private var sources: [ShelfItem] {
        let urls = Set(state.sources)
        return store.items.filter { urls.contains($0.url) }
    }

    @ViewBuilder private var shelf: some View {
        let rows = store.rows
        if let first = rows.first {
            if rows.count > 1 {
                fileList(rows).padding(.top, 4)
                if let issue = store.issue {
                    Text(issue).font(.system(size: 12.5)).foregroundStyle(accent).lineLimit(1).help(issue)
                        .frame(maxWidth: .infinity, alignment: .leading).frame(height: 24).padding(.horizontal, 4)
                }
            } else {
                FileRow(file: first.current, row: first, large: true, store: store, state: state,
                        actions: actions, focus: $focus).padding(.top, 6)
                if store.revealed.contains(first.id) { fileList(rows, below: true).padding(.top, 7) }
            }
            Spacer(minLength: 0)
            ActionBar {
                if store.visible.count == 1 && first.current.unavailable {
                    ActionButton(title: "Locate file", symbol: "folder") { actions.locate(first.current.id) }
                    Spacer()
                    ActionButton(title: "Remove from shelf", symbol: "xmark") { actions.remove(first.current.id) }
                } else {
                    ActionStrip(selected: store.items.filter { store.selected.contains($0.id) },
                                status: store.visible.count > 1
                                    ? state.shortFeedback ?? "\(store.selected.count) selected" : nil,
                                actions: actions)
                }
            }
        } else {
            HStack(spacing: 14) {
                PaperMark().frame(width: 58, height: 52).frame(width: 70)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Drop files here").font(.system(size: 20, design: .serif)).tracking(-0.4)
                    if let issue = store.issue {
                        Text(issue).font(.system(size: 13)).foregroundStyle(accent).lineLimit(1).help(issue)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(height: 52).padding(.horizontal, 4).padding(.top, 6)
            Spacer(minLength: 0)
            ActionBar {
                ActionButton(title: "Choose files", symbol: "plus", action: actions.choose)
                Spacer()
            }
        }
    }

    private var preview: some View {
        let rows = store.rows
        return Button(action: actions.expand) {
            VStack(spacing: 1) {
                HStack {
                    if rows.isEmpty { PaperMark().frame(width: 23, height: 23) }
                    else { FileStack(items: rows.map(\.current)) }
                    Spacer()
                    Image(systemName: "chevron.down").foregroundStyle(muted)
                }
                .font(.system(size: 15, weight: .semibold))
                .padding(.horizontal, 22)
                .frame(height: 34)
                if let item = rows.first?.current {
                    Text(rows.count > 1 ? "\(rows.count) files" : item.name).font(.system(size: 14, weight: .medium))
                        .lineLimit(1).truncationMode(.middle).padding(.horizontal, 14)
                    let urls = store.items.filter { store.selected.contains($0.id) }.map(\.url)
                    let titles = ContextTool.available(for: urls).prefix(3).map(\.rawValue)
                    Text(rows.count == 1 && item.unavailable ? "File unavailable" :
                            (titles.isEmpty ? "Click to open" : titles.joined(separator: "   ·   ")))
                        .font(.system(size: 12)).foregroundStyle(muted)
                } else {
                    Text("Drop files here").font(.system(size: 18, design: .serif)).italic()
                    Text("Click to open").font(.system(size: 11.5)).foregroundStyle(muted)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Open DropBar")
    }

    var body: some View {
        Group {
            if state.compact { preview } else { fullShelf }
        }
        .frame(width: state.size.width, height: state.size.height, alignment: .top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(white: 0.012), in: UnevenRoundedRectangle(
            topLeadingRadius: state.hasNotch ? 0 : 26, bottomLeadingRadius: 30,
            bottomTrailingRadius: 30, topTrailingRadius: state.hasNotch ? 0 : 26))
        // The visible edge moves while the AppKit drop target stays stationary.
        .mask(alignment: .top) {
            RoundedRectangle(cornerRadius: state.expanded ? 0 : 24, style: .continuous)
                .frame(width: state.expanded ? state.size.width : 180, height: state.expanded ? state.size.height : 32)
        }
        .opacity(state.expanded ? 1 : 0)
        .accessibilityHidden(!state.expanded)
        .environment(\.colorScheme, .dark)
    }

    private func heading(_ tool: ContextTool) -> some View {
        Text(tool.heading).font(.system(size: 18, weight: .medium, design: .serif))
            .lineLimit(1).minimumScaleFactor(0.6)
    }

    /// Keep the middle clear. The camera cutout sits there.
    private var header: some View {
        HStack(spacing: 2) {
            switch state.stage {
            case .configure(let tool):
                Button(action: actions.back) {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)).foregroundStyle(muted)
                        heading(tool).frame(maxWidth: state.headingWidth, alignment: .leading)
                    }.frame(height: 38).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Back (esc)")
                .accessibilityLabel("Back").accessibilityValue(tool.rawValue)
            case .running(let tool):
                heading(tool).accessibilityLabel(tool.rawValue)
            case .shelf:
                Text("DropBar").font(.system(size: 18, weight: .medium, design: .serif)).italic().tracking(-0.5)
            }
            Spacer()
            if state.stage.isShelf {
                if state.pinned {
                    Button { state.pinned = false } label: {
                        Image(systemName: "pin.fill").font(.system(size: 13)).foregroundStyle(accent)
                            .frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Unpin (⌘P)").accessibilityLabel("Unpin")
                }
                Menu {
                    Button("Add Files…", action: actions.choose).keyboardShortcut("o")
                    Toggle("Pin Open", isOn: $state.pinned).keyboardShortcut("p")
                    if !store.items.isEmpty {
                        Button("Clear Shelf", action: actions.clear)
                    }
                    Button("Hide DropBar", action: actions.hide)
                    Divider()
                    PreferencesMenu(changeShortcut: actions.setShortcut, login: state.updateLoginItem, state: state)
                    Button("Quit DropBar") { NSApp.terminate(nil) }
                } label: {
                    // The menu button reads the image’s own description.
                    Image(nsImage: NSImage(systemSymbolName: "gearshape", accessibilityDescription: "DropBar options")
                        ?? NSImage()).frame(width: 24, height: 28)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("DropBar options").help("DropBar options")
            }
        }
        .disabled(state.moving)
        .padding(.horizontal, 4)
        .font(.system(size: 15, weight: .medium))
    }

    /// `below` leaves out the newest version, which the large row already shows.
    private func fileList(_ rows: [ShelfRow], below: Bool = false) -> some View {
        let list = Array(store.visible.map(\.id).dropFirst(below ? 1 : 0))
        let positions = Dictionary(uniqueKeysWithValues: list.enumerated().map { ($1, $0) })
        func selected(_ index: Int) -> Bool { list.indices.contains(index) && store.selected.contains(list[index]) }
        func line(_ file: ShelfItem, row: ShelfRow? = nil) -> some View {
            let index = positions[file.id] ?? 0
            return FileRow(file: file, row: row, nested: row == nil, large: false,
                           joinsAbove: selected(index - 1), joinsBelow: selected(index + 1),
                           store: store, state: state, actions: actions, focus: $focus).id(file.id)
        }
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        if !below { line(row.current, row: row) }
                        if store.revealed.contains(row.id) {
                            ForEach(row.earlier) { line($0) }
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: ShelfState.listHeight(list.count))
            .padding(.horizontal, -6)
            // Coming back from a tool, keep to what was selected. Only an arrival moves the list.
            .onAppear {
                if let id = store.latest == shown ? list.first(where: store.selected.contains) : store.latest {
                    proxy.scrollTo(id)
                }
                shown = store.latest
            }
            .onChange(of: store.latest) { _, id in
                if let id { proxy.scrollTo(id) }
                shown = id
            }
            .onChange(of: focus) { _, focus in if let focus { proxy.scrollTo(focus.id) } }
        }
    }
}

/// The hairline and the row under it.
struct ActionBar<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 0) { content }
            .padding(.horizontal, 4)
            .frame(height: 38)
            .padding(.top, 7).padding(.bottom, -5)
            .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.11)).frame(height: 1) }
    }
}

struct ActionButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(accent)
                Text(title).lineLimit(1)
            }
        }
        .buttonStyle(QuietButtonStyle()).help(title)
    }
}

/// Plain until the pointer arrives. The background reaches past the label so the target is easy to hit.
struct QuietButtonStyle: ButtonStyle {
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @AppStorage("reduceMotion") private var minimalMotion = false
    private var reduceMotion: Bool { systemReduced || minimalMotion }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .medium))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .padding(.horizontal, 9).frame(height: 38)
            .background(.white.opacity(configuration.isPressed ? 0.17 : hovered ? 0.1 : 0),
                        in: RoundedRectangle(cornerRadius: 10))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: hovered)
            .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: configuration.isPressed)
            .contentShape(Rectangle()).onHover { hovered = $0 }
            .padding(.horizontal, -9)
    }
}

/// The one filled button on a tool screen.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
            .foregroundStyle(ink).padding(.horizontal, 17).frame(height: 36)
            .background(accent.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 11))
            .opacity(enabled ? 1 : 0.5).contentShape(Rectangle())
    }
}
