import SwiftUI

/// AppKit owns the destination, including the spaces between SwiftUI buttons.
/// No file URL is read until the user actually drops it here.
@MainActor
final class EdgeHostingView<Content: View>: NSHostingView<Content> {
    var onUnsupported: ((Bool) -> Void)?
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
        return onDropFiles?(urls) ?? false
    }

    private func accepts(_ sender: NSDraggingInfo) -> Bool {
        // AppKit supplies a source only for a drag originating inside DropBar.
        return sender.draggingSource == nil
            && sender.draggingSourceOperationMask.contains(.copy)
            && sender.draggingPasteboard.containsOnlyFileURLs
    }

    private func setTarget(_ newValue: Bool, unsupported: Bool = false) {
        if self.unsupported != unsupported {
            self.unsupported = unsupported
            onUnsupported?(unsupported)
        }
        guard targeted != newValue else { return }
        targeted = newValue
        onTarget?(newValue)
    }
}
