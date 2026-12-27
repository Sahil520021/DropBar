import SwiftUI

/// Keep the native control as large as its visible background. A borderless
/// SwiftUI Menu sizes its AppKit hit area to just the ellipsis on macOS.
struct FileActionsMenu: NSViewRepresentable {
    let tools: [ContextTool]
    /// How many already have a button of their own.
    var shown = 3
    let actions: ShelfActions

    final class PullDown: NSPopUpButton {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
        override var intrinsicContentSize: NSSize { NSSize(width: 42, height: 38) }
    }

    final class Command: NSMenuItem {
        private let handler: () -> Void

        init(_ title: String, action: @escaping () -> Void) {
            handler = action
            super.init(title: title, action: #selector(performCommand), keyEquivalent: "")
            target = self
        }

        required init(coder: NSCoder) { fatalError("Not loaded from a nib") }

        @objc private func performCommand() { handler() }
    }

    func makeNSView(context: Context) -> PullDown {
        let button = PullDown(frame: .zero, pullsDown: true)
        button.isBordered = false
        button.isTransparent = true
        (button.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        button.setAccessibilityLabel("More file actions")
        button.toolTip = "More file actions"
        return button
    }

    func updateNSView(_ button: PullDown, context: Context) {
        button.isEnabled = context.environment.isEnabled && !tools.isEmpty
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "More file actions", action: nil, keyEquivalent: ""))
        for tool in tools.dropFirst(shown) {
            menu.addItem(Command(tool.rawValue) { actions.configure(tool) })
        }
        if tools.count > shown { menu.addItem(.separator()) }
        if tools.count >= 3 { menu.addItem(Command("Copy", action: actions.copy)) }
        if tools.count >= 2 { menu.addItem(Command("Move…", action: actions.move)) }
        menu.addItem(Command("Share…", action: actions.share))
        menu.addItem(Command("Reveal in Finder", action: actions.reveal))
        button.menu = menu
    }
}
