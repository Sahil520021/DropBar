import SwiftUI

/// AppKit owns the destination, including the spaces between SwiftUI buttons.
/// Only the file extensions are used for preview. Read file contents after drop.
@MainActor
final class EdgeHostingView<Content: View>: NSHostingView<Content> {
    var onUnsupported: ((Bool) -> Void)?
    var canAccept: () -> Bool = { true }
    var onZone: ((ContextTool, DropChoice) -> Void)?
    private var primary: ContextTool?
    var onTarget: ((Bool) -> Void)?
    var onDropFiles: (([URL]) -> Bool)?
    var onDragEnded: (() -> Void)?
    private var targeted = false
    private var unsupported = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            registerForDraggedTypes([.fileURL])
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let allowed = accepts(sender)
        setTarget(allowed, unsupported: !allowed && sender.draggingSource == nil)
        if allowed { highlight(sender) }
        return allowed ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        setTarget(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        setTarget(false)
        if sender.draggingSource == nil { onDragEnded?() }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { setTarget(false) }
        guard accepts(sender),
              let urls = sender.draggingPasteboard.readObjects(
                  forClasses: [NSURL.self],
                  options: [.urlReadingFileURLsOnly: true]
              ) as? [URL],
              urls.count == sender.draggingPasteboard.pasteboardItems?.count else { return false }
        highlight(sender)
        return onDropFiles?(urls) ?? false
    }

    private func accepts(_ sender: NSDraggingInfo) -> Bool {
        // AppKit supplies a source only for a drag originating inside DropBar.
        return canAccept() && sender.draggingSource == nil
            && sender.draggingSourceOperationMask.contains(.copy)
            && sender.draggingPasteboard.containsOnlyFileURLs
    }

    private func highlight(_ sender: NSDraggingInfo) {
        if primary == nil {
            let urls = sender.draggingPasteboard.pasteboardItems?.compactMap { item in
                item.string(forType: .fileURL).flatMap(URL.init(string:))
            } ?? []
            primary = ContextTool.available(for: urls).first ?? .zip
        }
        guard let primary else { return }
        var point = convert(sender.draggingLocation, from: nil)
        if !isFlipped { point.y = bounds.height - point.y }
        onZone?(primary, DropChoice.resolve(point: point, size: bounds.size, primary: primary))
    }

    private func setTarget(_ newValue: Bool, unsupported: Bool = false) {
        if self.unsupported != unsupported {
            self.unsupported = unsupported
            onUnsupported?(unsupported)
        }
        guard targeted != newValue else { return }
        if !newValue { primary = nil }
        targeted = newValue
        onTarget?(newValue)
    }
}
