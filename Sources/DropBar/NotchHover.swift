import AppKit

/// Observe motion without placing an input-capturing window over the menu bar.
/// Only the small physical cutout and its lower lip can trigger a preview.
@MainActor
final class NotchHover {
    private var events: Any?
    private var localEvents: Any?
    private var pending: Task<Void, Never>?
    private var waitingForEntry: Bool?
    private var zones: [(screen: NSScreen, rect: NSRect)] = []

    var pointer: () -> NSPoint = { NSEvent.mouseLocation }
    var buttonsDown: () -> Bool = { NSEvent.pressedMouseButtons != 0 }
    var entryDelay = { 110 }
    var canPreview: () -> Bool = { false }
    var previewFrame: () -> NSRect? = { nil }
    var enter: (NSScreen) -> Void = { _ in }
    var leave: () -> Void = {}

    nonisolated static func zone(display: NSRect, left: NSRect?, right: NSRect?) -> NSRect? {
        guard let left, let right, right.minX > left.maxX,
              left.height > 0, left.height <= 38 else { return nil }
        return NSRect(x: left.maxX - 3, y: display.maxY - left.height - 4,
                      width: right.minX - left.maxX + 6, height: left.height + 5)
    }

    func refreshDisplays() {
        cancel()
        zones = NSScreen.screens.compactMap { screen in
            guard screen.safeAreaInsets.top > 0,
                  let area = Self.zone(display: screen.frame, left: screen.auxiliaryTopLeftArea,
                                       right: screen.auxiliaryTopRightArea) else { return nil }
            return (screen, area)
        }
    }

    func start() {
        refreshDisplays()
        localEvents = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseUp, .leftMouseDragged]) { [weak self] event in
            if self?.previewFrame() != nil { self?.update(at: NSEvent.mouseLocation) }
            return event
        }
        events = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseUp]) { [weak self] _ in
            self?.update(at: NSEvent.mouseLocation)
        }
    }

    func stop() {
        if let events { NSEvent.removeMonitor(events) }
        if let localEvents { NSEvent.removeMonitor(localEvents) }
        localEvents = nil
        events = nil
        cancel()
    }

    func cancel() {
        pending?.cancel()
        pending = nil
        waitingForEntry = nil
    }

    func update(at point: NSPoint) {
        if let frame = previewFrame() {
            if frame.insetBy(dx: -4, dy: -4).contains(point) { cancel(); return }
            schedule(entry: false)
        } else if canPreview(), zones.contains(where: { $0.rect.contains(point) }) {
            if entryDelay() > 0 { schedule(entry: true) }
        } else if pending != nil {
            cancel()
        }
    }

    private func schedule(entry: Bool) {
        guard waitingForEntry != entry else { return }
        cancel()
        waitingForEntry = entry
        let delay = entry ? entryDelay() : 170
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            guard let self else { return }
            self.waitingForEntry = nil
            self.pending = nil
            let point = self.pointer()
            if self.buttonsDown() {
                if !entry && self.previewFrame() != nil { self.schedule(entry: false) }
                return
            }
            if entry, self.canPreview(), let hit = self.zones.first(where: { $0.rect.contains(point) }) {
                self.enter(hit.screen)
            } else if !entry, let frame = self.previewFrame(), !frame.insetBy(dx: -4, dy: -4).contains(point) {
                self.leave()
            }
        }
    }
}
