import Combine
import SwiftUI
import ServiceManagement

@main
@MainActor
enum DropBar {
    static func main() {
        let app = NSApplication.shared
        let controller = ShelfController()
        app.setActivationPolicy(.accessory)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}

final class ShelfPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    var command: ((NSEvent) -> Bool)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        command?(event) == true || super.performKeyEquivalent(with: event)
    }
    override func cancelOperation(_ sender: Any?) { close() }
}

@MainActor
final class ShelfController: NSObject, NSApplicationDelegate, NSWindowDelegate, @preconcurrency NSSharingServicePickerDelegate {
    private let store = ShelfStore()
    private let state = ShelfState()
    private let panel = ShelfPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
    private var status: NSStatusItem!
    private var clickMonitor: Any?
    private let hover = NotchHover()
    private var transient = false
    private var choosing = false
    private var anchor: NSPoint?
    private var job: Task<ProcessingResult, Error>?
    private var jobID: UUID?
    private var sharing: NSSharingServicePicker?
    private var issues: AnyCancellable?
    private lazy var shortcut = Shortcut { [weak self] in self?.toggle() }
    private lazy var monitor = EdgeMonitor(onApproach: { [weak self] screen in
        self?.approach(screen, at: nil)
    }, onEnd: { [weak self] in
        self?.state.targeted = false
        if self?.transient == true { self?.hide() }
    })

    func applicationDidFinishLaunching(_ notification: Notification) {
        configurePanel()
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.target = self
        status.button?.action = #selector(statusClick)
        status.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        NSApp.servicesProvider = self
        let saved = UserDefaults.standard.string(forKey: "shortcut").flatMap(ShortcutChoice.init(rawValue:))
        let choice = saved ?? .defaultKey
        if shortcut.register(choice) { state.shortcut = choice }
        else { state.shortcutConflict = true }
        hover.entryDelay = { UserDefaults.standard.object(forKey: "hoverDelay") as? Int ?? 110 }
        updateStatus()
        // A message can arrive without a change of files, and it needs its own line.
        issues = store.$issue.map { $0 != nil }.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.didChangeFiles() }
        hover.canPreview = { [weak self] in
            guard let self else { return false }
            return !self.state.expanded && !self.choosing
        }
        hover.previewFrame = { [weak self] in
            guard let self, self.state.expanded, self.state.compact else { return nil }
            return self.panel.frame
        }
        hover.enter = { [weak self] screen in self?.show(screen: screen, focus: false, compact: true) }
        hover.leave = { [weak self] in self?.hide() }
        hover.start()
        monitor.panelSize = { [weak self] in self?.state.openSize ?? ShelfState.fullSize }
        monitor.shakeEnabled = { UserDefaults.standard.bool(forKey: "shakeToSummon") }
        monitor.activePanelFrame = { [weak self] in self?.panel.frame }
        monitor.onShake = { [weak self] screen, point in self?.approach(screen, at: point) }
        monitor.start()
        if !store.items.isEmpty { didChangeFiles(); show() }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(reposition),
            name: NSWorkspace.didWakeNotification, object: nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        job?.cancel()
        hover.stop()
        monitor.stop()
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        store.remove()
    }

    // Finder may deliver an explicit Open With request before launch finishes.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard !choosing, !state.moving, state.stage.isShelf else { return }
        store.accept(urls)
        if status != nil { didChangeFiles(); show() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) { reposition() }

    @objc private func reposition() {
        hover.refreshDisplays()
        guard state.expanded else { return }
        if state.compact { hide(); return }
        anchor = nil
        show(screen: panel.screen, focus: false)
    }

    private func approach(_ screen: NSScreen, at point: NSPoint?) {
        guard !choosing, !state.busy, state.stage.isShelf else { return }
        if !state.expanded || state.compact { transient = true }
        anchor = point
        show(screen: screen, focus: false)
    }

    private func configurePanel() {
        let actions = ShelfActions(expand: { [weak self] in self?.show() },
                                   choose: { [weak self] in self?.choose() },
                                   hide: { [weak self] in self?.hide() },
                                   copy: { [weak self] in self?.copyFile() },
                                   share: { [weak self] in self?.share() },
                                   reveal: { [weak self] in self?.reveal() },
                                   move: { [weak self] in self?.moveFiles() },
                                   locate: { [weak self] in self?.chooseFiles(locating: $0) },
                                   remove: { [weak self] in self?.remove($0) },
                                   clear: { [weak self] in self?.remove(nil) },
                                   setShortcut: { [weak self] in self?.changeShortcut($0) },
                                   configure: { [weak self] in self?.configure($0) },
                                   start: { [weak self] in self?.startProcessing() },
                                   saveJPEG: { [weak self] plan in self?.startProcessing(plan) },
                                   back: { [weak self] in self?.back() },
                                   pickOutput: { [weak self] in self?.chooseOutputFolder() },
                                   resizePanel: { [weak self] in self?.didChangeFiles() },
                                   toggleEarlier: { [weak self] in
                                       self?.store.toggleEarlier($0)
                                       self?.didChangeFiles()
                                   })
        let view = EdgeHostingView(rootView: ShelfView(store: store, state: state, actions: actions))
        view.sizingOptions = []
        view.canAccept = { [weak self] in
            guard let self else { return false }
            return self.state.stage.isShelf && !self.state.moving && !self.choosing
        }
        view.onZone = { [weak self] tool, choice in
            guard let self else { return }
            if self.state.dropTool != tool { self.state.dropTool = tool }
            if self.state.dropChoice != choice { self.state.dropChoice = choice }
        }
        view.onTarget = { [weak self] active in
            guard let self, !self.state.moving else { return }
            if active && self.state.compact {
                self.transient = true
                self.show(screen: self.panel.screen, focus: false)
            }
            self.state.targeted = active
            if !active { self.state.dropChoice = .collect }
        }
        view.onUnsupported = { [weak self] unsupported in self?.state.unsupported = unsupported }
        view.onDropFiles = { [weak self] urls in
            guard let self, !self.state.moving, !self.choosing else { return false }
            self.transient = false
            self.sharing = nil
            self.state.notify(nil)
            let choice = self.state.dropChoice
            guard self.store.accept(urls, selectingOnlyIncoming: choice != .collect) else { return false }
            self.didChangeFiles()
            // Let AppKit finish the drag before opening a picker or share menu.
            let selection = self.store.selected
            DispatchQueue.main.async {
                guard self.store.selected == selection, self.state.stage.isShelf,
                      !self.choosing, !self.state.moving else { return }
                switch choice {
                case .collect: break
                case .process(let tool): self.configure(tool)
                case .share: self.share()
                case .move: self.moveFiles()
                }
            }
            return true
        }
        view.onDragEnded = { [weak self] in
            self?.monitor.dragEnded()
            if self?.transient == true { self?.hide() }
        }
        panel.contentView = view
        panel.title = "DropBar"
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.acceptsMouseMovedEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.delegate = self
        panel.command = { [weak self] event in self?.handle(event) ?? false }
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard !state.moving, !choosing else { return false }
        if event.keyCode == 53 {
            if state.stage.isShelf { hide() } else { back() }
            return true
        }
        guard state.stage.isShelf else { return false }
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return false }
        switch event.charactersIgnoringModifiers {
        case "o": choose()
        case "a": store.selectAll()
        case "c": copyFile()
        case "r": reveal()
        case "p": state.pinned.toggle()
        case "w": hide()
        case "q": NSApp.terminate(nil)
        default: return false
        }
        return true
    }

    private func changeShortcut(_ choice: ShortcutChoice) {
        guard state.shortcut != choice || state.shortcutConflict else { return }
        guard shortcut.register(choice) else {
            let alert = NSAlert()
            alert.messageText = "That shortcut is already in use."
            alert.informativeText = "Choose a different shortcut in Preferences."
            alert.runModal()
            return
        }
        state.shortcut = choice
        state.shortcutConflict = false
        UserDefaults.standard.set(choice.rawValue, forKey: "shortcut")
        updateStatus()
    }

    private func updateStatus() {
        let symbol = store.items.isEmpty ? "tray" : "tray.full.fill"
        status.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "DropBar")
        status.button?.toolTip = state.shortcutConflict ? "Shortcut unavailable. Choose another in Preferences."
            : state.shortcut == .off ? "DropBar" : "DropBar  " + state.shortcut.rawValue
    }

    @objc private func statusClick() {
        guard !state.busy, !choosing else { return }
        guard state.stage.isShelf else { back(); return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            for (name, action) in [("Show DropBar", #selector(openShelf)), ("Add Files…", #selector(choose)),
                                    ("Quit DropBar", #selector(quit))] {
                menu.addItem(withTitle: name, action: action, keyEquivalent: "").target = self
            }
            status.menu = menu
            status.button?.performClick(nil)
            status.menu = nil
        } else { toggle() }
    }

    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func openShelf() { show() }

    private func toggle() {
        guard !choosing, !state.busy else { return }
        if state.expanded && !state.compact && !transient { hide() } else { show() }
    }

    private func show(screen: NSScreen? = nil, focus: Bool = true, compact: Bool = false) {
        hover.cancel()
        guard !choosing else { return }
        if focus { state.loginStatus = SMAppService.mainApp.status }
        let hovered = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        guard let screen = screen ?? hovered ?? NSScreen.main else { return }
        if focus { transient = false }
        state.hasNotch = anchor == nil && screen.safeAreaInsets.top > 0
        // The wordmark side of the header ends where the cutout begins.
        let cutout = screen.frame.width - (screen.auxiliaryTopLeftArea?.width ?? 0) - (screen.auxiliaryTopRightArea?.width ?? 0)
        state.headingWidth = state.hasNotch ? max(40, (ShelfState.fullSize.width - cutout) / 2 - 48) : 200
        panel.level = state.hasNotch ? NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1) : .floating
        let fromPreview = state.expanded && state.compact && !compact
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || UserDefaults.standard.bool(forKey: "reduceMotion")
        let frame = placement(screen: screen, size: compact ? ShelfState.peekSize : state.openSize)
        panel.setFrame(frame, display: true)
        store.refresh()
        withAnimation(fromPreview && !reduced ? .spring(duration: 0.26, bounce: 0.04) : nil) {
            state.compact = compact
        }
        if !state.expanded {
            panel.ignoresMouseEvents = false
            panel.orderFrontRegardless()
            panel.contentView?.layoutSubtreeIfNeeded()
            withAnimation(reduced ? nil : .spring(duration: 0.28, bounce: 0.06)) {
                state.expanded = true
            }
        }
        if clickMonitor == nil {
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
                [weak self] _ in
                guard let self, !self.state.pinned, !self.choosing, !self.state.busy else { return }
                self.hide()
            }
        }
        if focus { panel.makeKeyAndOrderFront(nil) }
    }

    func windowWillClose(_ notification: Notification) { hide() }

    private func hide() {
        guard !state.busy else { return }
        anchor = nil
        state.sources = []
        state.folder = nil
        state.stage = .shelf
        hover.cancel()
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor); self.clickMonitor = nil }
        panel.ignoresMouseEvents = true
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || UserDefaults.standard.bool(forKey: "reduceMotion")
        withAnimation(reduced ? nil : .easeInOut(duration: 0.18), completionCriteria: .removed) {
            state.expanded = false
        } completion: { [weak self] in
            guard let self, !self.state.expanded else { return }
            self.panel.orderOut(nil)
        }
        transient = false
        state.targeted = false
        state.unsupported = false
        state.pinned = false
        store.clearIssue()
    }

    private func placement(screen: NSScreen, size: NSSize) -> NSRect {
        if let anchor { return EdgePlacement.shakenFrame(at: anchor, visible: screen.visibleFrame, size: size) }
        return EdgePlacement.frame(for: screen, size: size)
    }

    // Keep the panel anchored to the display edge as rows are added or removed.
    private func didChangeFiles() {
        state.fileCount = store.visible.count
        state.listed = store.rows.count > 1
        state.hasIssue = store.issue != nil
        updateStatus()
        guard state.expanded, !state.compact, let screen = panel.screen else { return }
        let frame = placement(screen: screen, size: state.openSize)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    private func pick(_ picker: NSOpenPanel) -> [URL] {
        hover.cancel()
        choosing = true
        sharing = nil
        state.notify(nil)
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor); self.clickMonitor = nil }
        panel.orderOut(nil)
        state.expanded = false
        NSApp.activate()
        let urls = picker.runModal() == .OK ? picker.urls : []
        choosing = false
        return urls
    }

    @objc private func choose() { chooseFiles(locating: nil) }

    private func chooseFiles(locating id: UUID?) {
        guard !choosing, !state.moving else { return }
        let picker = NSOpenPanel()
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = id == nil
        picker.prompt = id == nil ? "Add to Shelf" : "Locate"
        let urls = pick(picker)
        if let first = urls.first {
            if let id { store.locate(id, at: first) } else { store.accept(urls) }
            didChangeFiles()
        }
        show()
    }

    private func remove(_ id: UUID?) {
        sharing = nil
        state.notify(nil)
        if let id { store.removeLine(id) } else { store.remove() }
        didChangeFiles()
    }

    private func copyFile() {
        guard store.copyReference(to: .general) else {
            if store.issue == nil { state.notify("Couldn’t copy files", short: "Not copied") }
            return
        }
        state.notify(store.selected.count == 1 ? "Copied" : "Copied \(store.selected.count) files", short: "Copied")
    }

    private func share() {
        guard let urls = store.checkedURLs(), let view = panel.contentView else { return }
        sharing = NSSharingServicePicker(items: urls)
        sharing?.delegate = self
        // Point at the More button, where Share lives.
        let bounds = view.bounds
        sharing?.show(relativeTo: NSRect(x: bounds.maxX - 60, y: view.isFlipped ? bounds.maxY - 52 : 14,
                                         width: 40, height: 38), of: view, preferredEdge: .minY)
    }

    private func moveFiles() {
        guard !choosing, !state.moving, let urls = store.checkedURLs() else { return }
        let mover: FileMover
        do { mover = try FileMover(sources: urls) }
        catch { showMoveProblem(error.localizedDescription); return }
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.prompt = "Move"
        let subject = urls.count == 1 ? "“" + urls[0].lastPathComponent + "”" : "\(urls.count) files"
        picker.message = "Move \(subject) to this folder on the same volume. Originals will leave their current location."
        guard let folder = pick(picker).first else { show(); return }
        state.moving = true
        show()
        Task {
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            let result = await Task.detached(priority: .userInitiated) { mover.move(to: folder) }.value
            store.applyMoves(result.moved)
            store.refresh()
            state.moving = false
            didChangeFiles()
            if let issue = result.issue {
                showMoveProblem(issue)
            } else {
                state.notify(urls.count == 1 ? "File moved" : "Moved \(urls.count) files", short: "Moved")
            }
        }
    }

    private func showMoveProblem(_ message: String) { showProblem("Couldn’t complete the move", message) }

    private func showProblem(_ title: String, _ message: String) {
        choosing = true
        panel.orderOut(nil)
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
        choosing = false
        show()
    }

    func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        if sharing === picker { sharing = nil }
    }

    private func reveal() {
        guard let urls = store.checkedURLs() else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
        if !state.pinned { hide() }
    }
}

extension ShelfController {
    private func configure(_ tool: ContextTool) {
        guard state.stage.isShelf, !state.moving, let urls = store.checkedURLs(),
              ContextTool.available(for: urls).contains(tool), let first = urls.first else { return }
        state.notify(nil)
        state.sources = urls
        state.sourceLabel = urls.count == 1 ? first.lastPathComponent : "\(urls.count) files"
        state.comparing = false
        state.options = ToolOptions()
        state.noteHeight = 0
        state.copies = store.items.allSatisfy { !store.selected.contains($0.id) || $0.isCopy }
        if tool == .convert && urls.allSatisfy({ ["jpg", "jpeg"].contains($0.pathExtension.lowercased()) }) {
            state.options.format = "png"
        }
        state.folder = first.deletingLastPathComponent()
        state.jobError = nil
        state.stage = .configure(tool)
        didChangeFiles()
        panel.makeKeyAndOrderFront(nil)
    }

    private func chooseOutputFolder() {
        guard case .configure = state.stage, !choosing else { return }
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.canCreateDirectories = true
        picker.directoryURL = state.folder
        picker.prompt = "Choose"
        let screen = panel.screen
        if let folder = pick(picker).first {
            state.folder = folder
            state.jobError = nil
        }
        show(screen: screen)
    }

    private func back() {
        if state.stage.busy {
            state.cancelling = true
            job?.cancel()
        } else {
            state.stage = .shelf
            state.folder = nil
            state.sources = []
            state.jobError = nil
            didChangeFiles()
        }
    }

    private func startProcessing(_ compression: CompressionPlan? = nil) {
        guard case .configure(let tool) = state.stage, !choosing, job == nil,
              let folder = state.folder else { return }
        guard let urls = store.checkedURLs(), ContextTool.available(for: urls).contains(tool) else {
            state.jobError = "Check the selected files and try again."
            return
        }
        guard urls == state.sources, (tool == .compress) == (compression != nil),
              (compression?.sources ?? urls) == urls else {
            state.jobError = "Selection changed. Choose the files again."
            return
        }
        let inputs = compression?.entries.map(\.url)
            ?? (state.options.replacing ? tool.replaceable(urls, options: state.options) : urls)
        guard !inputs.isEmpty else { return }
        let request = ProcessingJob(tool: tool, options: state.options, inputs: inputs,
                                    folder: folder, compression: compression)
        let id = UUID()
        jobID = id
        state.fraction = nil
        state.cancelling = false
        state.jobError = nil
        state.stage = .running(tool)
        didChangeFiles()
        let scoped = folder.startAccessingSecurityScopedResource()
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            try await request.run { [weak self] value in
                Task { @MainActor in
                    guard let self, self.jobID == id, value.isFinite else { return }
                    self.state.fraction = max(self.state.fraction ?? 0, min(value, 1))
                }
            }
        }
        job = task
        Task {
            let result = await task.result
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            guard jobID == id else { return }
            job = nil
            jobID = nil
            state.cancelling = false
            switch result {
            case .failure(let error):
                state.stage = .configure(tool)
                if !(error is CancellationError) { state.jobError = error.localizedDescription }
            case .success(let output):
                state.stage = .shelf
                state.sources = []
                if !output.replaced.isEmpty {
                    finishReplacing(output, tool: tool)
                } else if store.acceptOutput(output, versionsOf: tool.makesVersion ? inputs : []) {
                    // A new version says how it compares on its own row. ZIPs and PDFs have no such row.
                    if !tool.makesVersion { state.notify("Saved", seconds: 3) }
                }
                state.folder = nil
            }
            didChangeFiles()
        }
    }

    private func finishReplacing(_ output: ProcessingResult, tool: ContextTool) {
        // Only the files that went to the Trash. Others in the selection may differ.
        let gone = Set(output.replaced)
        let copies = store.items.allSatisfy { !gone.contains($0.url) || $0.isCopy }
        let intact = store.applyReplacements(output)
        if let issue = output.issue {
            didChangeFiles()
            showProblem("Couldn’t replace every file", issue)
        } else if intact {
            let count = output.urls.count
            let was = copies ? (count == 1 ? "Copy" : "Copies") : count == 1 ? "Original" : "Originals"
            state.notify("Replaced, \(output.sizes.difference.lowercased()). \(was) in Trash",
                         short: "Replaced \(count)", seconds: 5)
        }
    }
}

// Finder provides this pasteboard for an explicit Services command.
extension ShelfController {
    @objc func addToDropBar(_ board: NSPasteboard, userData: String?,
                            error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard !state.busy, state.stage.isShelf, !choosing else {
            error.pointee = "Finish the current DropBar action first."
            return
        }
        guard board.containsOnlyFileURLs,
              let urls = board.readObjects(forClasses: [NSURL.self],
                                          options: [.urlReadingFileURLsOnly: true]) as? [URL],
              urls.count == board.pasteboardItems?.count,
              store.accept(urls) else {
            error.pointee = "Choose readable local files."
            return
        }
        sharing = nil
        state.notify(nil)
        didChangeFiles()
        show()
    }
}
