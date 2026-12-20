import SwiftUI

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
    private var sharing: NSSharingServicePicker?
    private lazy var shortcut = Shortcut { [weak self] in self?.toggle() }
    private lazy var monitor = EdgeMonitor(onApproach: { [weak self] screen in
        guard let self, !self.choosing, !self.state.moving else { return }
        if !self.state.expanded || self.state.compact { self.transient = true }
        self.show(screen: screen, focus: false)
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
        state.shortcutAvailable = shortcut.register()
        updateStatus()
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
        monitor.start()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(reposition),
            name: NSWorkspace.didWakeNotification, object: nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        hover.stop()
        monitor.stop()
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        store.remove()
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
        show(screen: panel.screen, focus: false)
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
                                   clear: { [weak self] in self?.remove(nil) })
        let view = EdgeHostingView(rootView: ShelfView(store: store, state: state, actions: actions))
        view.sizingOptions = []
        view.onTarget = { [weak self] active in
            guard let self, !self.state.moving else { return }
            if active && self.state.compact {
                self.transient = true
                self.show(screen: self.panel.screen, focus: false)
            }
            self.state.targeted = active
        }
        view.onUnsupported = { [weak self] unsupported in self?.state.unsupported = unsupported }
        view.onDropFiles = { [weak self] urls in
            guard let self, !self.state.moving, !self.choosing else { return false }
            self.transient = false
            self.sharing = nil
            self.state.notify(nil)
            let accepted = self.store.accept(urls)
            self.didChangeFiles()
            return accepted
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
        if event.keyCode == 53 { hide(); return true }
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

    private func updateStatus() {
        let symbol = store.items.isEmpty ? "tray" : "tray.full.fill"
        status.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "DropBar")
        status.button?.toolTip = state.shortcutAvailable ? "DropBar  ⌃⌥⌘D" : "DropBar"
    }

    @objc private func statusClick() {
        guard !state.moving, !choosing else { return }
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
        guard !choosing, !state.moving else { return }
        if state.expanded && !state.compact && !transient { hide() } else { show() }
    }

    private func show(screen: NSScreen? = nil, focus: Bool = true, compact: Bool = false) {
        hover.cancel()
        guard !choosing else { return }
        let hovered = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        guard let screen = screen ?? hovered ?? NSScreen.main else { return }
        if focus { transient = false }
        state.hasNotch = screen.safeAreaInsets.top > 0
        panel.level = state.hasNotch ? NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1) : .floating
        let fromPreview = state.expanded && state.compact && !compact
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let frame = EdgePlacement.frame(for: screen, size: compact ? ShelfState.peekSize : state.openSize)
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
                guard let self, !self.state.pinned, !self.choosing, !self.state.moving else { return }
                self.hide()
            }
        }
        if focus { panel.makeKeyAndOrderFront(nil) }
    }

    func windowWillClose(_ notification: Notification) { hide() }

    private func hide() {
        hover.cancel()
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor); self.clickMonitor = nil }
        panel.ignoresMouseEvents = true
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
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

    // Keep the panel anchored to the display edge as rows are added or removed.
    private func didChangeFiles() {
        state.fileCount = store.items.count
        updateStatus()
        guard state.expanded, !state.compact, let screen = panel.screen else { return }
        let frame = EdgePlacement.frame(for: screen, size: state.openSize)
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
        if let id { store.remove(id) } else { store.remove() }
        didChangeFiles()
    }

    private func copyFile() {
        guard store.copyReference(to: .general) else {
            if store.issue == nil { state.notify("Couldn’t copy files") }
            return
        }
        state.notify(store.selected.count == 1 ? "Copied" : "Copied \(store.selected.count) files")
    }

    private func share() {
        guard let urls = store.checkedURLs(), let view = panel.contentView else { return }
        sharing = NSSharingServicePicker(items: urls)
        sharing?.delegate = self
        sharing?.show(relativeTo: NSRect(x: 258, y: 20, width: 80, height: 38), of: view, preferredEdge: .minY)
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
                state.notify(urls.count == 1 ? "File moved" : "Moved \(urls.count) files")
            }
        }
    }

    private func showMoveProblem(_ message: String) {
        choosing = true
        panel.orderOut(nil)
        let alert = NSAlert()
        alert.messageText = "Couldn’t complete the move"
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
