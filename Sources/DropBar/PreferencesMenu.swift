import ServiceManagement
import SwiftUI

struct PreferencesMenu: View {
    let changeShortcut: (ShortcutChoice) -> Void
    let login: () -> Void
    @ObservedObject var state: ShelfState
    @AppStorage("shakeToSummon") private var shake = false
    @AppStorage("hoverDelay") private var delay = 110
    @AppStorage("reduceMotion") private var reduceMotion = false

    var body: some View {
        Menu("Preferences") {
            Toggle("Shake while dragging", isOn: $shake)
            Picker("Notch hover", selection: $delay) {
                Text("Quick").tag(60)
                Text("Standard").tag(110)
                Text("Deliberate").tag(350)
                Text("Off").tag(0)
            }
            Toggle("Reduce motion", isOn: $reduceMotion)
            if state.shortcutConflict { Text("Shortcut unavailable. Choose another.") }
            Picker("Keyboard shortcut", selection: Binding(get: { state.shortcut }, set: changeShortcut)) {
                ForEach(ShortcutChoice.allCases, id: \.self) { choice in
                    Text(choice.rawValue).tag(choice)
                }
            }
            Divider()
            if state.loginStatus == .requiresApproval {
                Button("Review Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            } else {
                Button(state.loginStatus == .enabled ? "Disable launch at login" : "Launch at login",
                       action: login)
            }
        }
    }
}

extension ShelfState {
    func updateLoginItem() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
            loginStatus = SMAppService.mainApp.status
            if loginStatus == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "Couldn’t change launch at login"
            alert.informativeText = "Install DropBar in Applications, then check Login Items in System Settings."
            alert.runModal()
        }
    }
}
