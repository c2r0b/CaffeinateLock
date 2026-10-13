import Carbon.HIToolbox

// Default stay-awake shortcut. Key code is physical (US layout position); modifiers are Carbon masks.
// The lock shortcut is user-configurable (Settings.lockCombo, default ⌃⌥⌘L).
let toggleStayAwakeKeyCode = UInt32(kVK_ANSI_A)
let toggleStayAwakeModifiers = UInt32(controlKey | optionKey | cmdKey)

enum HotKeyID: UInt32 {
    case toggleStayAwake = 1
    case lock = 2
}

final class HotKeys {
    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var eventHandler: EventHandlerRef?
    private let signature: OSType = 0x43_4C_4B_21 // "CLK!"

    init() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                let hotKeys = Unmanaged<HotKeys>.fromOpaque(userData).takeUnretainedValue()
                hotKeys.handlers[hotKeyID.id]?()
                return noErr
            },
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
    }

    /// Registers (or replaces) the hot key for `id`. Returns false if macOS refused it, e.g. already taken.
    @discardableResult
    func register(_ id: HotKeyID, keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) -> Bool {
        unregister(id)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            EventHotKeyID(signature: signature, id: id.rawValue),
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else {
            NSLog("CaffeinateLock: failed to register hot key \(id) (status \(status))")
            return false
        }
        refs[id.rawValue] = ref
        handlers[id.rawValue] = action
        return true
    }

    /// Registers a `KeyCombo`, resolving its character to a key code on the current keyboard layout.
    @discardableResult
    func register(_ id: HotKeyID, combo: KeyCombo, action: @escaping () -> Void) -> Bool {
        guard combo.isUsableAsHotKey, let keyCode = KeyLayout.keyCode(for: combo.key) else {
            unregister(id)
            return false
        }
        return register(id, keyCode: UInt32(keyCode), modifiers: combo.carbonModifiers, action: action)
    }

    func unregister(_ id: HotKeyID) {
        if let ref = refs.removeValue(forKey: id.rawValue) { UnregisterEventHotKey(ref) }
        handlers[id.rawValue] = nil
    }

    deinit {
        refs.values.forEach { UnregisterEventHotKey($0) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }
}
