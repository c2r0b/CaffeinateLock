import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// A base key (one visible character, as produced by the key with no modifiers on the current layout)
/// plus an exact set of modifiers. Stored as e.g. `f`, `cmd+f`, `ctrl+opt+shift+cmd+l`.
struct KeyCombo: Equatable {
    static let relevantFlags: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
    static let defaultUnlock = KeyCombo(validatedModifiers: [], key: "f")
    static let defaultLock = KeyCombo(validatedModifiers: [.maskControl, .maskAlternate, .maskCommand], key: "l")

    private static let modifierNames: [(flag: CGEventFlags, storage: String, symbol: String, aliases: [String])] = [
        (.maskControl, "ctrl", "⌃", ["ctrl", "control", "⌃"]),
        (.maskAlternate, "opt", "⌥", ["opt", "option", "alt", "⌥"]),
        (.maskShift, "shift", "⇧", ["shift", "⇧"]),
        (.maskCommand, "cmd", "⌘", ["cmd", "command", "⌘"]),
    ]

    let modifiers: CGEventFlags
    let key: String

    private init(validatedModifiers: CGEventFlags, key: String) {
        self.modifiers = validatedModifiers
        self.key = key
    }

    init?(modifiers: CGEventFlags, key: String) {
        guard let key = Self.normalizedKey(key) else { return nil }
        self.init(validatedModifiers: modifiers.intersection(Self.relevantFlags), key: key)
    }

    init?(string raw: String) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let keyPart: String
        let modifierPart: String
        if s == "+" {
            (modifierPart, keyPart) = ("", "+")
        } else if s.hasSuffix("++") {
            (modifierPart, keyPart) = (String(s.dropLast(2)), "+")
        } else if let plus = s.lastIndex(of: "+") {
            (modifierPart, keyPart) = (String(s[..<plus]), String(s[s.index(after: plus)...]))
        } else {
            (modifierPart, keyPart) = ("", s)
        }

        var flags: CGEventFlags = []
        if !modifierPart.isEmpty {
            for token in modifierPart.split(separator: "+", omittingEmptySubsequences: false) {
                let name = token.trimmingCharacters(in: .whitespaces)
                guard let entry = Self.modifierNames.first(where: { $0.aliases.contains(name) }) else { return nil }
                flags.insert(entry.flag)
            }
        }
        self.init(modifiers: flags, key: keyPart)
    }

    var storageString: String {
        (Self.modifierNames.filter { modifiers.contains($0.flag) }.map(\.storage) + [key]).joined(separator: "+")
    }

    var displayString: String {
        Self.modifierNames.filter { modifiers.contains($0.flag) }.map(\.symbol).joined() + key.uppercased()
    }

    /// Global hot keys need ⌃, ⌥ or ⌘; Shift alone (or nothing) would hijack ordinary typing system-wide.
    var isUsableAsHotKey: Bool {
        !modifiers.intersection([.maskControl, .maskAlternate, .maskCommand]).isEmpty
    }

    var carbonModifiers: UInt32 {
        var result = 0
        if modifiers.contains(.maskControl) { result |= controlKey }
        if modifiers.contains(.maskAlternate) { result |= optionKey }
        if modifiers.contains(.maskShift) { result |= shiftKey }
        if modifiers.contains(.maskCommand) { result |= cmdKey }
        return UInt32(result)
    }

    func matches(flags: CGEventFlags, keyCode: CGKeyCode) -> Bool {
        flags.intersection(Self.relevantFlags) == modifiers && KeyLayout.baseCharacter(for: keyCode) == key
    }

    /// One visible character (not whitespace, control, or the private-use codes AppKit uses for arrows/F-keys).
    static func normalizedKey(_ raw: String) -> String? {
        guard raw.count == 1, let scalar = raw.unicodeScalars.first else { return nil }
        if CharacterSet.whitespacesAndNewlines.contains(scalar) || CharacterSet.controlCharacters.contains(scalar) { return nil }
        if (0xF700...0xF8FF).contains(scalar.value) { return nil }
        return raw.lowercased()
    }
}

enum KeyLayout {
    /// The character a physical key produces with no modifiers on the active keyboard layout, lowercased.
    /// Used both when recording and when matching, so Shift/Option never change which key is meant.
    static func baseCharacter(for keyCode: CGKeyCode) -> String? {
        let sources = [TISCopyCurrentKeyboardLayoutInputSource(), TISCopyCurrentASCIICapableKeyboardLayoutInputSource()]
        for case let source? in sources.map({ $0?.takeRetainedValue() }) {
            guard let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { continue }
            let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
            guard let bytes = CFDataGetBytePtr(data) else { continue }
            let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)

            var deadKeyState: UInt32 = 0
            var length = 0
            var chars = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(
                layout,
                UInt16(keyCode),
                UInt16(kUCKeyActionDisplay),
                0,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                chars.count,
                &length,
                &chars
            )
            guard status == noErr, length > 0 else { continue }
            return KeyCombo.normalizedKey(String(utf16CodeUnits: chars, count: length))
        }
        return nil
    }

    /// The physical key that produces `character` on the active layout (Carbon hot keys are registered by key code).
    static func keyCode(for character: String) -> CGKeyCode? {
        (0..<128).lazy.map { CGKeyCode($0) }.first { baseCharacter(for: $0) == character }
    }
}

/// Both values are also settable from Terminal, e.g.
/// `defaults write com.local.caffeinatelock unlockKey -string "cmd+shift+l"` or `... lockShortcut -string "ctrl+opt+cmd+k"`.
enum Settings {
    private static let unlockKeyDefaultsKey = "unlockKey"
    private static let lockShortcutDefaultsKey = "lockShortcut"
    private static let touchIDUnlockDefaultsKey = "touchIDUnlock"

    /// Only takes effect on Macs with a Touch ID sensor. `defaults write com.local.caffeinatelock touchIDUnlock -bool false`
    static var touchIDUnlockEnabled: Bool {
        get { UserDefaults.standard.object(forKey: touchIDUnlockDefaultsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: touchIDUnlockDefaultsKey) }
    }

    static var unlockCombo: KeyCombo {
        get { combo(forKey: unlockKeyDefaultsKey) ?? .defaultUnlock }
        set { UserDefaults.standard.set(newValue.storageString, forKey: unlockKeyDefaultsKey) }
    }

    static var lockCombo: KeyCombo {
        get { combo(forKey: lockShortcutDefaultsKey).flatMap { $0.isUsableAsHotKey ? $0 : nil } ?? .defaultLock }
        set { UserDefaults.standard.set(newValue.storageString, forKey: lockShortcutDefaultsKey) }
    }

    private static func combo(forKey key: String) -> KeyCombo? {
        UserDefaults.standard.string(forKey: key).flatMap(KeyCombo.init(string:))
    }
}
