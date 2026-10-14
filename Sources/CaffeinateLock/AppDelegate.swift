import AppKit
import Carbon.HIToolbox
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let stayAwake = StayAwake()
    private let inputLock = InputLock()
    private let hotKeys = HotKeys()

    private var statusItem: NSStatusItem!
    private let stayAwakeItem = NSMenuItem(title: "Stay Awake", action: #selector(toggleStayAwake), keyEquivalent: "")
    private let lockItem = NSMenuItem(title: "Lock Input", action: #selector(toggleLock), keyEquivalent: "")
    private let touchIDItem = NSMenuItem(title: "Unlock with Touch ID", action: #selector(toggleTouchIDUnlock), keyEquivalent: "")
    private let launchAtLoginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        let menu = NSMenu()
        stayAwakeItem.target = self
        lockItem.target = self
        menu.addItem(stayAwakeItem)
        menu.addItem(lockItem)
        menu.addItem(.separator())
        let lockShortcutItem = NSMenuItem(title: "Set Lock Shortcut…", action: #selector(configureLockShortcut), keyEquivalent: "")
        lockShortcutItem.target = self
        menu.addItem(lockShortcutItem)
        let unlockKeyItem = NSMenuItem(title: "Set Unlock Key…", action: #selector(configureUnlockKey), keyEquivalent: "")
        unlockKeyItem.target = self
        menu.addItem(unlockKeyItem)
        touchIDItem.target = self
        menu.addItem(touchIDItem)
        menu.delegate = self
        menu.addItem(.separator())
        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit CaffeinateLock", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu

        inputLock.onUnlock = { [weak self] in self?.refreshUI() }

        hotKeys.register(.toggleStayAwake, keyCode: toggleStayAwakeKeyCode, modifiers: toggleStayAwakeModifiers) { [weak self] in
            self?.toggleStayAwake()
        }
        stayAwakeItem.keyEquivalent = "a"
        stayAwakeItem.keyEquivalentModifierMask = [.control, .option, .command]
        registerLockHotKey(Settings.lockCombo)

        // The lock hot key is registered by key code, which depends on the active keyboard layout.
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.registerLockHotKey(Settings.lockCombo)
        }

        LaunchAtLogin.restoreIfNeeded()
        refreshUI()
    }

    func applicationWillTerminate(_ notification: Notification) {
        inputLock.unlock()
        stayAwake.disable()
    }

    @objc private func toggleStayAwake() {
        stayAwake.toggle()
        refreshUI()
    }

    @objc private func toggleLock() {
        if inputLock.isLocked {
            inputLock.unlock()
        } else if !inputLock.lock() {
            showPermissionAlert()
        }
        refreshUI()
    }

    private func engageLock() {
        guard !inputLock.isLocked else { return }
        if !inputLock.lock() {
            showPermissionAlert()
        }
        refreshUI()
    }

    @discardableResult
    private func registerLockHotKey(_ combo: KeyCombo) -> Bool {
        let ok = hotKeys.register(.lock, combo: combo) { [weak self] in self?.engageLock() }
        lockItem.keyEquivalent = ok ? combo.key : ""
        lockItem.keyEquivalentModifierMask = NSEvent.ModifierFlags(rawValue: UInt(combo.modifiers.rawValue))
        return ok
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshTouchIDItem()
        refreshLaunchAtLoginItem()
    }

    private func refreshLaunchAtLoginItem() {
        guard LaunchAtLogin.isSupported else {
            launchAtLoginItem.isEnabled = false
            launchAtLoginItem.state = .off
            launchAtLoginItem.toolTip = "Only available when running CaffeinateLock.app (build it with scripts/build_app.sh)."
            return
        }
        launchAtLoginItem.isEnabled = true
        switch LaunchAtLogin.status {
        case .enabled:
            launchAtLoginItem.state = .on
            launchAtLoginItem.toolTip = nil
        case .requiresApproval:
            launchAtLoginItem.state = .mixed
            launchAtLoginItem.toolTip = "Waiting for approval in System Settings → General → Login Items."
        default:
            launchAtLoginItem.state = .off
            launchAtLoginItem.toolTip = nil
        }
    }

    @objc private func toggleLaunchAtLogin() {
        let enable = LaunchAtLogin.status != .enabled && LaunchAtLogin.status != .requiresApproval
        switch LaunchAtLogin.setEnabled(enable) {
        case .success:
            if enable, LaunchAtLogin.status == .requiresApproval {
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "Approve CaffeinateLock as a login item"
                alert.informativeText = "macOS needs you to allow CaffeinateLock in System Settings → General → Login Items before it can open at login."
                alert.addButton(withTitle: "Open Login Items Settings")
                alert.addButton(withTitle: "Later")
                if alert.runModal() == .alertFirstButtonReturn {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
        case .failure(.notBundled):
            NSApp.activate(ignoringOtherApps: true)
            showError("Launch at Login unavailable", "Launch at Login only works from CaffeinateLock.app. Build it with ./scripts/build_app.sh and run the app bundle.")
        case .failure(.system(let error)):
            NSApp.activate(ignoringOtherApps: true)
            showError("Couldn't change Launch at Login", error.localizedDescription)
        }
        refreshLaunchAtLoginItem()
    }

    private func refreshTouchIDItem() {
        let availability = TouchID.availability
        touchIDItem.isHidden = availability == .noHardware
        touchIDItem.state = Settings.touchIDUnlockEnabled ? .on : .off
        if case .unavailable(let reason) = availability {
            touchIDItem.title = "Unlock with Touch ID (unavailable)"
            touchIDItem.toolTip = reason
        } else {
            touchIDItem.title = "Unlock with Touch ID"
            touchIDItem.toolTip = nil
        }
    }

    @objc private func toggleTouchIDUnlock() {
        Settings.touchIDUnlockEnabled.toggle()
        refreshTouchIDItem()
        if Settings.touchIDUnlockEnabled, case .unavailable(let reason) = TouchID.availability {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Touch ID isn't available right now"
            alert.informativeText = "\(reason)\n\nTouch ID unlock stays enabled and will work once this is fixed. Until then, only your unlock key unlocks input."
            alert.runModal()
        }
    }

    @objc private func configureUnlockKey() {
        let message = """
            Click the box and press the key or key combination that unlocks input while locked, \
            e.g. F, ⌘F or ⌘⇧L. Modifiers (⌃ ⌥ ⇧ ⌘) must match exactly. Default: \(KeyCombo.defaultUnlock.displayString).
            """
        if let combo = runKeyComboDialog(title: "Unlock Key", message: message, current: Settings.unlockCombo, defaultCombo: .defaultUnlock) {
            Settings.unlockCombo = combo
        }
    }

    @objc private func configureLockShortcut() {
        let message = """
            Click the box and press the global shortcut that turns the lock on from anywhere, \
            e.g. ⌃⌥⌘L or ⌘⇧K. It must include ⌃, ⌥ or ⌘. Default: \(KeyCombo.defaultLock.displayString).
            """
        guard let combo = runKeyComboDialog(title: "Lock Shortcut", message: message, current: Settings.lockCombo, defaultCombo: .defaultLock) else {
            return
        }
        guard combo.isUsableAsHotKey else {
            showError("Invalid lock shortcut", "\(combo.displayString) has no ⌃, ⌥ or ⌘ modifier, so it would block normal typing. The lock shortcut was not changed.")
            return
        }
        if registerLockHotKey(combo) {
            Settings.lockCombo = combo
        } else {
            registerLockHotKey(Settings.lockCombo)
            showError("Shortcut unavailable", "\(combo.displayString) couldn't be registered (it may already be in use). The lock shortcut was not changed.")
        }
    }

    /// Returns the chosen combo (the default if "Reset to Default" was clicked), or nil on Cancel.
    private func runKeyComboDialog(title: String, message: String, current: KeyCombo, defaultCombo: KeyCombo) -> KeyCombo? {
        NSApp.activate(ignoringOtherApps: true)
        let recorder = KeyRecorderView(combo: current)

        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.accessoryView = recorder
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Reset to Default")
        alert.window.initialFirstResponder = recorder
        DispatchQueue.main.async { alert.window.makeFirstResponder(recorder) }

        switch alert.runModal() {
        case .alertFirstButtonReturn: return recorder.combo
        case .alertThirdButtonReturn: return defaultCombo
        default: return nil
        }
    }

    private func showError(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }

    private func refreshUI() {
        stayAwakeItem.state = stayAwake.isEnabled ? .on : .off
        lockItem.state = inputLock.isLocked ? .on : .off
        refreshTouchIDItem()
        refreshLaunchAtLoginItem()

        let symbol: String
        if inputLock.isLocked {
            symbol = "lock.fill"
        } else if stayAwake.isEnabled {
            symbol = "cup.and.saucer.fill"
        } else {
            symbol = "cup.and.saucer"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "CaffeinateLock")
        image?.isTemplate = true
        statusItem.button?.image = image
    }

    private func showPermissionAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "CaffeinateLock needs permission to lock input"
        alert.informativeText = """
            To block the keyboard and mouse, grant CaffeinateLock access in System Settings → Privacy & Security under BOTH:

            • Accessibility
            • Input Monitoring (a separate pane)

            Add CaffeinateLock.app to each list, enable it, then quit and relaunch CaffeinateLock.
            """
        alert.addButton(withTitle: "Open Accessibility Settings")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
