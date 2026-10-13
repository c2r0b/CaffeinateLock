import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let stayAwake = StayAwake()
    private let inputLock = InputLock()
    private let hotKeys = HotKeys()

    private var statusItem: NSStatusItem!
    private let stayAwakeItem = NSMenuItem(title: "Stay Awake", action: #selector(toggleStayAwake), keyEquivalent: "")
    private let lockItem = NSMenuItem(title: "Lock Input", action: #selector(toggleLock), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        let menu = NSMenu()
        stayAwakeItem.target = self
        lockItem.target = self
        menu.addItem(stayAwakeItem)
        menu.addItem(lockItem)
        menu.addItem(.separator())
        let unlockKeyItem = NSMenuItem(title: "Set Unlock Key…", action: #selector(configureUnlockKey), keyEquivalent: "")
        unlockKeyItem.target = self
        menu.addItem(unlockKeyItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit CaffeinateLock", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu

        inputLock.onUnlock = { [weak self] in self?.refreshUI() }

        hotKeys.register(keyCode: toggleStayAwakeKeyCode, modifiers: toggleStayAwakeModifiers) { [weak self] in
            self?.toggleStayAwake()
        }
        hotKeys.register(keyCode: toggleLockKeyCode, modifiers: toggleLockModifiers) { [weak self] in
            self?.toggleLock()
        }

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

    @objc private func configureUnlockKey() {
        NSApp.activate(ignoringOtherApps: true)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 60, height: 24))
        field.stringValue = Settings.unlockKey
        field.alignment = .center

        let alert = NSAlert()
        alert.messageText = "Unlock Key"
        alert.informativeText = """
            Type the single character that unlocks input while locked (case-insensitive). \
            Pick one you can type with a single key press on your keyboard layout. Default: \(Settings.defaultUnlockKey.uppercased()).
            """
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Reset to Default")
        alert.window.initialFirstResponder = field

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if let key = Settings.normalizedUnlockKey(field.stringValue) {
                Settings.unlockKey = key
            } else {
                let error = NSAlert()
                error.alertStyle = .warning
                error.messageText = "Invalid unlock key"
                error.informativeText = "Enter exactly one visible character. The unlock key was not changed."
                error.runModal()
            }
        case .alertThirdButtonReturn:
            Settings.unlockKey = Settings.defaultUnlockKey
        default:
            break
        }
    }

    private func refreshUI() {
        stayAwakeItem.state = stayAwake.isEnabled ? .on : .off
        lockItem.state = inputLock.isLocked ? .on : .off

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
