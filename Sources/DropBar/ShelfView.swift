import SwiftUI
import ServiceManagement

let accent = Color(red: 0.98, green: 0.75, blue: 0.57)
let muted = Color(white: 0.72)

@MainActor
final class ShelfState: ObservableObject {
    @Published var expanded = false
    @Published var compact = false
    static let peekSize = NSSize(width: 316, height: 86)
    static let fullSize = NSSize(width: 452, height: 204)
    @Published var fileCount = 0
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
    var sourceLabel = ""
    var sources: [URL] = []
    var busy: Bool { moving || stage.busy }
    var openSize: NSSize {
        switch stage {
        case .configure(let tool):
            if tool == .compress { return NSSize(width: 452, height: comparing ? 500 : 346) }
            let adjustable = [ContextTool.convert, .resize].contains(tool)
            return NSSize(width: 452, height: (adjustable ? 252 : 215) + (tool.estimatesSize ? 46 : 0))
        case .running: return NSSize(width: 452, height: 108)
        case .shelf: break
        }
        guard fileCount > 1 else { return Self.fullSize }
        return NSSize(width: Self.fullSize.width, height: 152 + 60 * CGFloat(min(fileCount, 3)))
    }
    var size: NSSize { compact ? Self.peekSize : openSize }
    @Published var pinned = false
    @Published var targeted = false
    @Published var unsupported = false
    @Published var hasNotch = false
    @Published var shortcut: ShortcutChoice = .off
    @Published var shortcutConflict = false
    @Published var loginStatus = SMAppService.Status.notRegistered
    @Published private(set) var feedback: String?
    private var timer: Task<Void, Never>?

    func notify(_ text: String?, seconds: Double = 1.5) {
        timer?.cancel()
        feedback = text
        guard text != nil else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.feedback = nil }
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
}

struct ShelfView: View {
    @ObservedObject var store: ShelfStore
    @ObservedObject var state: ShelfState
    let actions: ShelfActions
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @AppStorage("reduceMotion") private var minimalMotion = false
    private var reduceMotion: Bool { systemReduced || minimalMotion }


    private var fullShelf: some View {
        VStack(spacing: 0) {
            header.frame(height: 38)
            switch state.stage {
            case .running(let tool):
                JobProgress(tool: tool, state: state, cancel: actions.back)
            case .configure(.compress):
                CompressionEditor(state: state, actions: actions)
            case .configure(let tool):
                ToolEditor(tool: tool, state: state, actions: actions)
            case .shelf:
                Spacer(minLength: 0)
                if state.moving {
                    HStack(spacing: 12) {
                        ProgressView().controlSize(.small)
                        Text("Moving files…")
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if state.unsupported {
                    Text("Drop local files that can be copied.").foregroundStyle(accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if state.targeted {
                    DropTargets(state: state).padding(.top, 8)
                } else if let file = store.items.first {
                    if multiple {
                        selectionBar
                        fileList
                    } else {
                        fileRow(file)
                    }
                    Group {
                        if !multiple && file.unavailable {
                            tool("Locate file", "folder") { actions.locate(file.id) }
                        } else {
                            ActionStrip(selected: store.items.filter { store.selected.contains($0.id) }, actions: actions)
                        }
                    }
                    .padding(.top, 13)
                } else {
                    prompt("Drop files here")
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: state.targeted)
        .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: state.stage.isShelf)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: store.items.count)
        .foregroundStyle(.white)
        .padding(.horizontal, 21)
        .padding(.bottom, 19)
    }

    private var preview: some View {
        Button(action: actions.expand) {
            VStack(spacing: 1) {
                HStack {
                    if store.items.isEmpty { PaperMark().frame(width: 23, height: 23) }
                    else { FileStack(items: store.items) }
                    Spacer()
                    Image(systemName: "chevron.down").foregroundStyle(muted)
                }
                .font(.system(size: 15, weight: .semibold))
                .padding(.horizontal, 22)
                .frame(height: 34)
                if let item = store.items.first {
                    Text(multiple ? "\(store.items.count) files" : item.name).font(.system(size: 14, weight: .medium))
                        .lineLimit(1).truncationMode(.middle).padding(.horizontal, 14)
                    let urls = store.items.filter { store.selected.contains($0.id) }.map(\.url)
                    let titles = ContextTool.available(for: urls).prefix(3).map(\.rawValue)
                    Text(!multiple && item.unavailable ? "File unavailable" :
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

    private var header: some View {
        HStack(spacing: 6) {
            Text("DropBar").font(.system(size: multiple ? 15 : 18, weight: .medium, design: .serif)).italic().tracking(-0.5)
            if store.items.count > 1 && state.stage.isShelf {
                FileStack(items: store.items).scaleEffect(0.86).padding(.leading, 7)
            }
            Spacer()
            if !store.items.isEmpty && state.stage.isShelf {
                Button(action: actions.choose) {
                    Image(systemName: "plus").frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(muted)
                .accessibilityLabel("Add files").help("Add files (⌘O)")
            }
            if state.stage.isShelf {
                Button { state.pinned.toggle() } label: {
                    Image(systemName: state.pinned ? "pin.fill" : "pin")
                        .contentTransition(.symbolEffect(.replace))
                        .transaction { if reduceMotion { $0.disablesAnimations = true } }
                        .foregroundStyle(state.pinned ? accent : muted)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).help(state.pinned ? "Unpin" : "Pin open")
                    .accessibilityLabel(state.pinned ? "Unpin" : "Pin open")
                Menu {
                    Button("Add Files…", action: actions.choose)
                    if !store.items.isEmpty {
                        Button("Clear Shelf", action: actions.clear)
                    }
                    Button("Hide DropBar", action: actions.hide)
                    Divider()
                    PreferencesMenu(changeShortcut: actions.setShortcut, login: state.updateLoginItem, state: state)
                    Button("Quit DropBar") { NSApp.terminate(nil) }
                } label: {
                    Image(systemName: "gearshape").frame(width: 24, height: 28)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("DropBar options").help("DropBar options")
            }
        }
        .disabled(state.moving)
        .padding(.horizontal, 4)
        .font(.system(size: 15, weight: .medium))
    }

    private func prompt(_ text: String) -> some View {
        HStack(spacing: 27) {
            PaperMark(spread: state.targeted)
                .frame(width: 78, height: 78)
                .animation(reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.14), value: state.targeted)
            VStack(alignment: .leading, spacing: 10) {
                Text(text).font(.system(size: 23, weight: .regular, design: .serif)).tracking(-0.6)
                if !state.targeted {
                    Button(action: actions.choose) {
                        HStack(spacing: 6) {
                            Text("Choose files")
                            Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .medium))
                        }
                    }
                    .buttonStyle(ShelfButtonStyle())
                    .frame(width: 128, height: 32)
                    if let issue = store.issue {
                        Text(issue).font(.system(size: 12)).foregroundStyle(accent).lineLimit(2)
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity).frame(height: 138)
        .background {
            RoundedRectangle(cornerRadius: 19)
                .fill(RadialGradient(colors: [Color(red: 0.20, green: 0.15, blue: 0.27),
                                              Color(red: 0.091, green: 0.088, blue: 0.105)],
                                     center: UnitPoint(x: 0.26, y: 0.6), startRadius: 0, endRadius: 184))
                .overlay(RoundedRectangle(cornerRadius: 19)
                    .strokeBorder(state.targeted ? accent : .white.opacity(0.10), lineWidth: 1))
        }
    }

    private var multiple: Bool { store.items.count > 1 }

    private var selectionBar: some View {
        HStack {
            if let message = store.issue ?? state.feedback {
                Text(message).foregroundStyle(accent).lineLimit(2).help(message)
            } else {
                Text("\(store.selected.count) of \(store.items.count) selected").monospacedDigit()
            }
            Spacer()
            let all = store.selected.count == store.items.count
            Button(all ? "Deselect all" : "Select all") {
                state.notify(nil)
                if all { store.deselectAll() } else { store.selectAll() }
            }
            .buttonStyle(.plain).foregroundStyle(accent).fixedSize()
        }
        .font(.system(size: 12, weight: .medium)).foregroundStyle(muted)
        .padding(.horizontal, 5).frame(height: 35)
    }

    private var fileList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(store.items) { file in
                        fileRow(file)
                            .frame(height: 60)
                            .id(file.id)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: CGFloat(min(store.items.count, 3) * 60))
            .background(Color(white: 0.088))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .onAppear { if let last = store.items.last { proxy.scrollTo(last.id, anchor: .bottom) } }
            .onChange(of: store.items.last?.id) { _, id in
                if let id { proxy.scrollTo(id, anchor: .bottom) }
            }
        }
    }

    private func fileRow(_ file: ShelfItem) -> some View {
        let selected = store.selected.contains(file.id)
        let duplicateName = multiple && store.items.contains { $0.id != file.id && $0.name == file.name }
        return HStack(spacing: multiple ? 5 : 8) {
            if multiple {
                Button {
                    state.notify(nil)
                    store.toggle(file.id)
                } label: {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16)).foregroundStyle(selected ? accent : muted)
                        .frame(width: 26, height: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Select " + file.name)
                .accessibilityValue(selected ? "Selected" : "Not selected")
            }
            HStack(spacing: multiple ? 10 : 14) {
                Image(nsImage: file.preview).resizable().aspectRatio(contentMode: .fit)
                    .frame(width: multiple ? 44 : 70, height: multiple ? 36 : 58)
                    .clipShape(RoundedRectangle(cornerRadius: 7)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: multiple ? 3 : 6) {
                    Text(file.name).font(.system(size: multiple ? 14 : 15, weight: .medium))
                        .truncationMode(.middle).lineLimit(1)
                    if !multiple, let issue = store.issue {
                        Text(issue).foregroundStyle(accent)
                    } else if file.unavailable {
                        Text("File unavailable").foregroundStyle(accent)
                    } else if !multiple, let feedback = state.feedback {
                        Text(feedback).foregroundStyle(accent)
                    } else {
                        let parent = file.url.deletingLastPathComponent().lastPathComponent
                        Text(duplicateName ? parent + "  ·  " + file.details : file.details)
                            .monospacedDigit().foregroundStyle(muted).lineLimit(1)
                    }
                }
                .font(.system(size: multiple ? 12 : 13)).lineLimit(2)
                Spacer(minLength: 0)
            }
            .overlay(FileDragSource(store: store, id: file.id).accessibilityHidden(true))
            .accessibilityElement(children: .combine)
            .help(file.url.path)
            if multiple && file.unavailable {
                Button("Locate") { actions.locate(file.id) }.buttonStyle(.plain).foregroundStyle(accent)
            }
            Button { actions.remove(file.id) } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .medium)).foregroundStyle(muted)
                    .frame(width: 28, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Remove " + file.name + " from shelf").help("Remove from shelf")
        }
        .padding(multiple ? 8 : 12)
        .background {
            if !multiple {
                RoundedRectangle(cornerRadius: 17).fill(Color(white: 0.097))
                    .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.09)))
            } else if selected {
                Rectangle().fill(accent.opacity(0.055))
            }
        }
    }

    private func tool(_ name: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) { Image(systemName: icon); Text(name) }.lineLimit(1)
        }.buttonStyle(ShelfButtonStyle()).frame(height: 38)
    }
}

struct ShelfButtonStyle: ButtonStyle {
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @AppStorage("reduceMotion") private var minimalMotion = false
    private var reduceMotion: Bool { systemReduced || minimalMotion }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .medium))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: configuration.isPressed ? 0.28 : hovered ? 0.22 : 0.15),
                        in: RoundedRectangle(cornerRadius: 11))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: hovered)
            .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: configuration.isPressed)
            .contentShape(Rectangle()).onHover { hovered = $0 }
    }
}
