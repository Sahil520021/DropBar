import SwiftUI

struct FileDragSource: NSViewRepresentable {
    let store: ShelfStore
    let id: UUID
    var commands: () -> [FileCommand] = { [] }

    func makeNSView(context: Context) -> FileDragView { FileDragView() }

    func updateNSView(_ view: FileDragView, context: Context) {
        view.store = store
        view.id = id
        view.commands = commands
    }
}

struct FileCommand {
    let title: String
    let action: () -> Void
}

final class FileDragView: NSView, NSDraggingSource {
    weak var store: ShelfStore?
    var id: UUID? {
        didSet { if id != oldValue { start = nil } }
    }
    var commands: () -> [FileCommand] = { [] }
    private var start: NSPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), let menu = menu(for: event) {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        } else {
            start = event.locationInWindow
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let commands = commands()
        guard !commands.isEmpty else { return nil }
        let menu = NSMenu()
        for command in commands { menu.addItem(FileActionsMenu.Command(command.title, action: command.action)) }
        return menu
    }

    override func mouseUp(with event: NSEvent) {
        defer { start = nil }
        guard start != nil, let id, let store,
              bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        store.select(id, toggling: event.modifierFlags.contains(.command),
                     extending: event.modifierFlags.contains(.shift))
    }

    override func mouseDragged(with event: NSEvent) {
        let point = event.locationInWindow
        guard let start, hypot(start.x - point.x, start.y - point.y) >= 4 else { return }
        self.start = nil
        guard let id, let files = store?.dragFiles(from: id) else { return }
        let cursor = convert(point, from: nil)
        let items = files.map { file in
            let item = NSDraggingItem(pasteboardWriter: file.url as NSURL)
            let size = DragPreviewSize.fit(file.preview.size, within: NSSize(width: 114, height: 80))
            item.setDraggingFrame(NSRect(x: cursor.x - 8, y: cursor.y - size.height + 8,
                                         width: size.width, height: size.height), contents: file.preview)
            return item
        }
        let session = beginDraggingSession(with: items, event: event, source: self)
        if items.count > 1 { session.draggingFormation = .stack }
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
}

private enum DragPreviewSize {
    static func fit(_ size: NSSize, within box: NSSize) -> NSSize {
        guard size.width > 0, size.height > 0 else { return box }
        let ratio = min(box.width / size.width, box.height / size.height)
        return NSSize(width: size.width * ratio, height: size.height * ratio)
    }
}

extension ShelfStore {
    func dragFiles(from id: UUID) -> [ShelfItem]? {
        guard items.contains(where: { $0.id == id }) else { return nil }
        if !selected.contains(id) {
            refresh()
            guard items.contains(where: { $0.id == id && !$0.unavailable }) else { return nil }
            selectOnly(id)
        }
        guard let urls = checkedURLs(), !urls.isEmpty else { return nil }
        // Keep the pasteboard in shelf order even if the drag began on a later row.
        let files = items.filter { selected.contains($0.id) }
        guard files.map(\.url) == urls else { return nil }
        return files
    }

    func copyReference(to pasteboard: NSPasteboard) -> Bool {
        guard let urls = checkedURLs(), !urls.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects(urls as [NSURL])
    }
}
