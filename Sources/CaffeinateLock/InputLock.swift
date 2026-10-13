import AppKit
import Carbon.HIToolbox
import CoreGraphics
import LocalAuthentication

final class InputLock {
    var onUnlock: (() -> Void)?

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let overlay = LockOverlay()
    private var unlockCombo = KeyCombo.defaultUnlock
    private var touchIDEnabled = false
    private var authContext: LAContext?

    var isLocked: Bool { tap != nil }

    /// Returns false when the event tap could not be created (missing Accessibility / Input Monitoring permission).
    func lock() -> Bool {
        guard tap == nil else { return true }
        unlockCombo = Settings.unlockCombo
        let touchIDState: LockOverlay.TouchIDState
        switch Settings.touchIDUnlockEnabled ? TouchID.availability : .noHardware {
        case .ready:
            touchIDEnabled = true
            touchIDState = .idle(message: nil)
        case .unavailable(let reason):
            touchIDEnabled = false
            touchIDState = .unavailable(reason: reason)
        case .noHardware:
            touchIDEnabled = false
            touchIDState = .hidden
        }

        let types: [CGEventType] = [
            .keyDown, .keyUp, .flagsChanged,
            .leftMouseDown, .leftMouseUp, .leftMouseDragged,
            .rightMouseDown, .rightMouseUp, .rightMouseDragged,
            .otherMouseDown, .otherMouseUp, .otherMouseDragged,
            .mouseMoved, .scrollWheel,
        ]
        var mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        // NX_SYSDEFINED (14): media / brightness / volume keys.
        mask |= CGEventMask(1) << 14

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: inputLockCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.tap = tap
        self.runLoopSource = source
        overlay.show(touchID: touchIDState)
        return true
    }

    func unlock() {
        guard let tap else { return }
        authContext?.invalidate()
        authContext = nil
        CGEvent.tapEnable(tap: tap, enable: false)
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        CFMachPortInvalidate(tap)
        self.tap = nil
        self.runLoopSource = nil
        overlay.hide()
        onUnlock?()
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS silently disables a tap whose callback is slow or when secure input kicks in;
            // without re-enabling, input would leak through while the overlay still says LOCKED.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        case .keyDown where isUnlockKey(event):
            // Tearing down the tap from inside its own callback is unsafe; defer it to the next run loop turn.
            if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
            DispatchQueue.main.async { [weak self] in self?.unlock() }
            return nil
        case .keyDown where touchIDEnabled && event.getIntegerValueField(.keyboardEventAutorepeat) == 0:
            switch Int(event.getIntegerValueField(.keyboardEventKeycode)) {
            case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space:
                DispatchQueue.main.async { [weak self] in self?.beginTouchIDUnlock() }
            case kVK_Escape:
                authContext?.invalidate()
            default:
                break
            }
            return nil
        case .leftMouseDown where touchIDEnabled && overlay.touchIDButtonContains(event.location):
            DispatchQueue.main.async { [weak self] in self?.beginTouchIDUnlock() }
            return nil
        default:
            return nil
        }
    }

    private func beginTouchIDUnlock() {
        guard isLocked, touchIDEnabled, authContext == nil else { return }
        if case .unavailable(let reason) = TouchID.availability {
            overlay.update(touchID: .idle(message: reason))
            return
        }

        let context = LAContext()
        // Biometrics only, with no "Use Password" fallback: typing a password is impossible while the tap swallows every key.
        context.localizedFallbackTitle = ""
        authContext = context
        overlay.update(touchID: .waiting)

        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "unlock keyboard and mouse input") { success, error in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.authContext === context else { return }
                self.authContext = nil
                if success {
                    self.unlock()
                } else {
                    let cancelled = [LAError.userCancel, .systemCancel, .appCancel].contains { $0.rawValue == (error as NSError?)?.code }
                    self.overlay.update(touchID: .idle(message: cancelled ? nil : "Touch ID didn't recognise you. Try again or use your unlock key."))
                }
            }
        }
        // The prompt's own Cancel button can't be clicked while locked, so give up on our own after a while.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            if self?.authContext === context { context.invalidate() }
        }
    }

    private func isUnlockKey(_ event: CGEvent) -> Bool {
        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        return unlockCombo.matches(flags: event.flags, keyCode: keyCode)
    }
}

private func inputLockCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let lock = Unmanaged<InputLock>.fromOpaque(userInfo).takeUnretainedValue()
    return lock.handle(type: type, event: event)
}
