import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// A base key (one visible character, as produced by the key with no modifiers on the current layout)
/// plus an exact set of modifiers. Stored as e.g. `f`, `cmd+f`, `ctrl+opt+shift+cmd+l`.
struct UnlockCombo: Equatable {
    static let relevantFlags: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
    static let `default` = UnlockCombo(validatedModifiers: [], key: "f")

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
            return UnlockCombo.normalizedKey(String(utf16CodeUnits: chars, count: length))
        }
        return nil
    }
}

enum Settings {
    private static let unlockKeyDefaultsKey = "unlockKey"

    /// Also settable via `defaults write com.local.caffeinatelock unlockKey -string "cmd+shift+l"`.
    static var unlockCombo: UnlockCombo {
        get {
            UserDefaults.standard.string(forKey: unlockKeyDefaultsKey).flatMap(UnlockCombo.init(string:)) ?? .default
        }
        set {
            UserDefaults.standard.set(newValue.storageString, forKey: unlockKeyDefaultsKey)
        }
    }
}
