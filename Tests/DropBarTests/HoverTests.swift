import SwiftUI
import XCTest
@testable import DropBar

final class HoverTests: XCTestCase {
    @MainActor
    func testNotchDwellExitAndQuickReturn() async throws {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) else {
            throw XCTSkip("Requires a physical notch")
        }
        let hover = NotchHover()
        hover.refreshDisplays()
        defer { hover.stop() }
        let notch = NSPoint(x: screen.frame.midX, y: screen.frame.maxY - 2)
        let outside = NSPoint(x: screen.frame.midX, y: screen.frame.midY)
        var point = notch
        var frame: NSRect?
        var entries = 0
        hover.pointer = { point }
        var pressed = false
        hover.buttonsDown = { pressed }
        hover.canPreview = { frame == nil }
        hover.previewFrame = { frame }
        hover.enter = { hit in
            entries += 1
            frame = EdgePlacement.frame(for: hit, size: ShelfState.peekSize)
        }
        hover.leave = { frame = nil }

        hover.update(at: notch)
        hover.update(at: outside)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(entries, 0)
        hover.update(at: notch)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(entries, 1)
        XCTAssertEqual(frame?.maxY, screen.frame.maxY)
        point = outside
        hover.update(at: outside)
        point = notch
        hover.update(at: notch)
        try await Task.sleep(for: .milliseconds(225))
        XCTAssertNotNil(frame)
        pressed = true
        point = outside
        hover.update(at: outside)
        try await Task.sleep(for: .milliseconds(225))
        XCTAssertNotNil(frame)
        pressed = false
        try await Task.sleep(for: .milliseconds(225))
        XCTAssertNil(frame)
    }

    @MainActor
    func testCompactLayoutFitsThePreview() async throws {
        let state = ShelfState()
        state.hasNotch = true
        state.compact = true
        state.expanded = true
        let store = ShelfStore()
        let actions = ShelfActions(expand: {}, choose: {}, hide: {}, copy: {}, share: {}, reveal: {}, move: {}, locate: { _ in }, remove: { _ in }, clear: {})
        let view = ShelfView(store: store, state: state, actions: actions)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage)
        XCTAssertEqual(image.width, 632)
        XCTAssertEqual(image.height, 172)
        if let path = ProcessInfo.processInfo.environment["DROPBAR_PREVIEW_PNG"] {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: path))
            state.compact = false
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(origin: .zero, size: ShelfState.fullSize)
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("shelf.png"))
        }
    }
}
