import AppKit

enum EdgePlacement {
    @MainActor
    static func frame(for screen: NSScreen, size: NSSize) -> NSRect {
        frame(display: screen.frame, visible: screen.visibleFrame,
              safeTop: screen.safeAreaInsets.top, size: size)
    }

    static func frame(display: NSRect, visible: NSRect, safeTop: CGFloat, size: NSSize) -> NSRect {
        // The shelf's header has 38 points of clearance in its center.
        let top = (safeTop > 0 && safeTop <= 38)
            ? display.maxY : min(visible.maxY, display.maxY - safeTop)
        return NSRect(x: (display.midX - size.width / 2).rounded(.down),
                      y: top - size.height, width: size.width, height: size.height)
    }

    static func nearEdge(_ point: NSPoint, display: NSRect) -> Bool {
        abs(point.x - display.midX) <= 118 &&
            (0...88).contains(display.maxY - point.y)
    }

    static func withinShelf(_ point: NSPoint, display: NSRect, panel: NSRect) -> Bool {
        // Hysteresis allows movement from the menu bar to either edge of the shelf.
        abs(point.x - panel.midX) <= panel.width / 2 + 12 &&
            (panel.minY - 12...display.maxY).contains(point.y)
    }
}

/// No invisible window or idle polling. Only external mouse drags can reveal the shelf.
@MainActor
final class EdgeMonitor {
    var panelSize: () -> NSSize = { ShelfState.fullSize }
    private let onApproach: (NSScreen) -> Void
    private let onEnd: () -> Void
    private var events: Any?
    private var activeScreen: NSScreen?
    private var releaseCheck: Timer?
    private var initialChangeCount = 0
    private let dragBoard = NSPasteboard(name: .drag)

    init(onApproach: @escaping (NSScreen) -> Void, onEnd: @escaping () -> Void) {
        self.onApproach = onApproach
        self.onEnd = onEnd
    }

    func start() {
        guard events == nil else { return }
        initialChangeCount = dragBoard.changeCount
        events = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged]) {
            [weak self] event in
            guard let self else { return }
            if event.type == .leftMouseDown {
                self.dragEnded()
                self.initialChangeCount = self.dragBoard.changeCount
                self.watchMouseRelease()
            } else {
                self.update(at: NSEvent.mouseLocation)
            }
        }
    }

    func stop() {
        if let events { NSEvent.removeMonitor(events) }
        events = nil
        dragEnded()
    }

    func dragEnded() {
        releaseCheck?.invalidate()
        releaseCheck = nil
        guard activeScreen != nil else { return }
        activeScreen = nil
        onEnd()
    }

    private func update(at point: NSPoint) {
        if let screen = activeScreen {
            let panel = EdgePlacement.frame(for: screen, size: panelSize())
            if EdgePlacement.withinShelf(point, display: screen.frame, panel: panel) { return }
            activeScreen = nil
            onEnd()
        }
        guard let screen = NSScreen.screens.first(where: { EdgePlacement.nearEdge(point, display: $0.frame) }),
              dragBoard.changeCount != initialChangeCount,
              dragBoard.containsOnlyFileURLs else { return }
        activeScreen = screen
        onApproach(screen)
        watchMouseRelease()
    }

    private func watchMouseRelease() {
        guard releaseCheck == nil else { return }
        // External drags can swallow mouse events, so also sample while pressed.
        // A source can swallow mouse-up. Give the destination a tick to finish the
        // drop before dismissing an unclaimed preview. No timer remains after release.
        var released = false
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                if released {
                    self.dragEnded()
                } else if NSEvent.pressedMouseButtons & 1 == 0 {
                    released = true
                } else {
                    self.update(at: NSEvent.mouseLocation)
                }
            }
        }
        releaseCheck = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}


extension NSPasteboard {
    /// Inspect types only. File URLs are read when the user completes the drop.
    var containsOnlyFileURLs: Bool {
        guard let items = pasteboardItems, !items.isEmpty else { return false }
        return items.allSatisfy { $0.types.contains(.fileURL) }
    }
}
