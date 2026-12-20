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

    static func shakenFrame(at point: NSPoint, visible: NSRect, size: NSSize) -> NSRect {
        let width = min(size.width, visible.width)
        let height = min(size.height, visible.height)
        // Keep the cursor in the collect area. When low on the display, open
        // just above the pointer so releasing cannot accidentally choose Move.
        let desiredY = point.y < visible.minY + 84 ? point.y + 6 : point.y + 48 - height
        let x = min(max(visible.minX, (point.x - width / 2).rounded()), visible.maxX - width)
        let y = min(max(visible.minY, desiredY.rounded()), visible.maxY - height)
        return NSRect(x: x, y: y, width: width, height: height)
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

/// Track direction changes at the furthest point of each sweep. Jitter and
/// duplicate samples from the mouse-release timer do not count as reversals.
struct DragShake {
    private var extreme: NSPoint?
    private var direction: CGFloat = 0
    private var sweeps: [(time: TimeInterval, y: CGFloat)] = []

    mutating func sample(_ point: NSPoint, at time: TimeInterval) -> Bool {
        guard let last = extreme else {
            extreme = point
            return false
        }
        let dx = point.x - last.x
        if dx * direction > 0 {
            extreme = point
            return false
        }
        guard abs(dx) >= 34 else { return false }
        extreme = point
        direction = dx > 0 ? 1 : -1
        // Use a rolling window so the gesture can begin anywhere in a long drag.
        sweeps.removeAll { !(0...0.65).contains(time - $0.time) }
        if abs(point.y - last.y) > 52 || sweeps.contains(where: { abs(point.y - $0.y) > 52 }) {
            sweeps.removeAll(keepingCapacity: true)
            return false
        }
        sweeps.append((time, point.y))
        if sweeps.count < 4 { return false }
        sweeps.removeAll(keepingCapacity: true)
        return true
    }
}

/// No invisible window or idle polling. Only external mouse drags can reveal the shelf.
@MainActor
final class EdgeMonitor {
    var panelSize: () -> NSSize = { ShelfState.fullSize }
    var shakeEnabled: () -> Bool = { false }
    var onShake: ((NSScreen, NSPoint) -> Void)?
    var activePanelFrame: (() -> NSRect?)?
    private var shake = DragShake()
    private var shakeScreen: NSScreen?
    private var didShake = false
    private var summonedFrame: NSRect?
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
        shake = DragShake()
        shakeScreen = nil
        didShake = false
        summonedFrame = nil
        guard activeScreen != nil else { return }
        activeScreen = nil
        onEnd()
    }

    private func update(at point: NSPoint) {
        if let screen = activeScreen {
            if let summonedFrame {
                let actual = activePanelFrame?() ?? summonedFrame
                if actual.insetBy(dx: -16, dy: -16).contains(point) { return }
                self.summonedFrame = nil
            } else {
                let panel = EdgePlacement.frame(for: screen, size: panelSize())
                if EdgePlacement.withinShelf(point, display: screen.frame, panel: panel) { return }
            }
            activeScreen = nil
            onEnd()
        }

        let screens = NSScreen.screens
        if let screen = screens.first(where: { EdgePlacement.nearEdge(point, display: $0.frame) }) {
            guard dragBoard.changeCount != initialChangeCount, dragBoard.containsOnlyFileURLs else { return }
            shake = DragShake()
            activeScreen = screen
            onApproach(screen)
            watchMouseRelease()
            return
        }

        guard !didShake, let onShake, shakeEnabled(),
              let screen = screens.first(where: { $0.visibleFrame.contains(point) }) else {
            shakeScreen = nil
            return
        }
        if shakeScreen != screen {
            shake = DragShake()
            shakeScreen = screen
        }
        // Check pasteboard types only after a complete gesture.
        guard shake.sample(point, at: ProcessInfo.processInfo.systemUptime),
              NSEvent.pressedMouseButtons & 1 != 0,
              dragBoard.changeCount != initialChangeCount, dragBoard.containsOnlyFileURLs else { return }
        activeScreen = screen
        didShake = true
        summonedFrame = EdgePlacement.shakenFrame(at: point, visible: screen.visibleFrame, size: panelSize())
        onShake(screen, point)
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
    /// The detector only checks types. The drop view handles the URLs.
    var containsOnlyFileURLs: Bool {
        guard let items = pasteboardItems, !items.isEmpty else { return false }
        return items.allSatisfy { $0.types.contains(.fileURL) }
    }
}
