import Foundation
import ServiceManagement

enum LaunchAtLogin {
    enum Failure: Error {
        case notBundled
        case system(Error)
    }

    private static let defaultsKey = "launchAtLogin"

    /// Login items are tied to an app bundle, so the unbundled `swift build` binary can't register.
    static var isSupported: Bool { Bundle.main.bundleIdentifier != nil }

    static var status: SMAppService.Status { SMAppService.mainApp.status }

    /// The user's choice, stored separately from the system registration so it can be restored
    /// if macOS drops the login item (e.g. after the app is moved or re-signed). Defaults to off.
    static var isWanted: Bool {
        get { UserDefaults.standard.bool(forKey: defaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    static func setEnabled(_ enabled: Bool) -> Result<Void, Failure> {
        guard isSupported else { return .failure(.notBundled) }
        do {
            if enabled {
                if status != .enabled { try SMAppService.mainApp.register() }
            } else if status != .notRegistered {
                try SMAppService.mainApp.unregister()
            }
            isWanted = enabled
            return .success(())
        } catch {
            return .failure(.system(error))
        }
    }

    static func restoreIfNeeded() {
        guard isSupported, isWanted, status == .notRegistered else { return }
        try? SMAppService.mainApp.register()
    }
}
