import LocalAuthentication

enum TouchID {
    enum Availability: Equatable {
        case ready
        /// The Mac has (or had) a sensor, but it can't be used right now; `reason` is shown to the user.
        case unavailable(reason: String)
        case noHardware
    }

    static var availability: Availability {
        let context = LAContext()
        var error: NSError?
        let ok = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        // biometryType is filled in by canEvaluatePolicy even when it fails, so it tells us about the hardware.
        guard context.biometryType == .touchID else { return .noHardware }
        if ok { return .ready }
        return .unavailable(reason: reason(for: error))
    }

    private static func reason(for error: NSError?) -> String {
        switch error.flatMap({ LAError.Code(rawValue: $0.code) }) {
        case .biometryNotEnrolled:
            return "No fingerprints are enrolled. Add one in System Settings → Touch ID & Password."
        case .biometryLockout:
            return "Touch ID is locked after too many failed attempts. Unlock your Mac with your password once to re-enable it."
        case .biometryNotAvailable, .biometryDisconnected, .biometryNotPaired:
            return "The Touch ID sensor isn't reachable right now (for example, the lid is closed or the Touch ID keyboard is disconnected)."
        default:
            return error?.localizedDescription ?? "Touch ID isn't available."
        }
    }
}
