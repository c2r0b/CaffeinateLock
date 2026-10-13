import Foundation
import IOKit.pwr_mgt

final class StayAwake {
    private var assertionID: IOPMAssertionID = 0
    private(set) var isEnabled = false

    @discardableResult
    func enable() -> Bool {
        guard !isEnabled else { return true }
        // PreventUserIdleDisplaySleep also prevents idle system sleep, like `caffeinate -di`.
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertPreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "CaffeinateLock: Stay Awake" as CFString,
            &assertionID
        )
        isEnabled = result == kIOReturnSuccess
        return isEnabled
    }

    func disable() {
        guard isEnabled else { return }
        IOPMAssertionRelease(assertionID)
        assertionID = 0
        isEnabled = false
    }

    func toggle() {
        if isEnabled { disable() } else { enable() }
    }
}
