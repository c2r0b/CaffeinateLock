import Foundation

enum Settings {
    static let defaultUnlockKey = "f"
    private static let unlockKeyDefaultsKey = "unlockKey"

    /// Lowercased single character; also settable via `defaults write com.local.caffeinatelock unlockKey -string g`.
    static var unlockKey: String {
        get {
            let stored = UserDefaults.standard.string(forKey: unlockKeyDefaultsKey) ?? ""
            return normalizedUnlockKey(stored) ?? defaultUnlockKey
        }
        set {
            UserDefaults.standard.set(normalizedUnlockKey(newValue) ?? defaultUnlockKey, forKey: unlockKeyDefaultsKey)
        }
    }

    /// Returns the lowercased key if `raw` is exactly one visible character, otherwise nil.
    static func normalizedUnlockKey(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 1 else { return nil }
        return trimmed.lowercased()
    }
}
