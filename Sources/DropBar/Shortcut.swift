import Carbon

enum ShortcutChoice: String, CaseIterable {
    case defaultKey = "⌃⌥⌘D"
    case alternate = "⌃⌥Space"
    case letter = "⌥⇧D"
    case off = "Off"

    var modifiers: UInt32 {
        switch self {
        case .defaultKey: UInt32(controlKey | optionKey | cmdKey)
        case .alternate: UInt32(controlKey | optionKey)
        case .letter: UInt32(optionKey | shiftKey)
        case .off: 0
        }
    }
}

/// Register one specific chord. No global key event stream or input permissions.
final class Shortcut {
    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init(action: @escaping () -> Void) { self.action = action }

    func register(_ choice: ShortcutChoice) -> Bool {
        if choice == .off {
            if let registration { UnregisterEventHotKey(registration) }
            registration = nil
            return true
        }
        if handler == nil && !installHandler() { return false }
        let key = UInt32(choice == .alternate ? kVK_Space : kVK_ANSI_D)
        var candidate: EventHotKeyRef?
        let token = EventHotKeyID(signature: 0x44524252, id: 1)
        guard RegisterEventHotKey(key, choice.modifiers, token, GetApplicationEventTarget(),
                                  0, &candidate) == noErr else { return false }
        if let registration { UnregisterEventHotKey(registration) }
        registration = candidate
        return true
    }

    private func installHandler() -> Bool {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let target = GetApplicationEventTarget()
        guard InstallEventHandler(target, { _, event, data in
            guard let data else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                  key.signature == 0x44524252, key.id == 1 else { return OSStatus(eventNotHandledErr) }
            Unmanaged<Shortcut>.fromOpaque(data).takeUnretainedValue().action()
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr else { return false }
        return true
    }

    deinit {
        if let registration { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
    }
}
