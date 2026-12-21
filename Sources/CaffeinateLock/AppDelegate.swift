import AppKit
import Carbon.HIToolbox
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let stayAwake = StayAwake()
    private let inputLock = InputLock()
    private let hotKeys = HotKeys()
    private let vpn = VPN()
    /// The password for the connection being attempted when it isn't saved in the Keychain. Cleared once the
    /// attempt connects or fails, except when it stops at the certificate check (so accepting can retry).
    private var sessionPassword: String?

    private var statusItem: NSStatusItem!
    private let stayAwakeItem = NSMenuItem(title: "Stay Awake", action: #selector(toggleStayAwake), keyEquivalent: "")
    private let lockItem = NSMenuItem(title: "Lock Input", action: #selector(toggleLock), keyEquivalent: "")
    private let touchIDItem = NSMenuItem(title: "Unlock with Touch ID", action: #selector(toggleTouchIDUnlock), keyEquivalent: "")
    private let launchAtLoginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
    private let vpnItem = NSMenuItem(title: "VPN", action: #selector(toggleVPN), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)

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
        vpnItem.target = self
        menu.addItem(vpnItem)
        let vpnSetupItem = NSMenuItem(title: "Set Up VPN…", action: #selector(openVPNSetup), keyEquivalent: "")
        vpnSetupItem.target = self
        menu.addItem(vpnSetupItem)
        let vpnLogItem = NSMenuItem(title: "Show VPN Log", action: #selector(showVPNLog), keyEquivalent: "")
        vpnLogItem.target = self
        menu.addItem(vpnLogItem)
        menu.addItem(.separator())
        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit CaffeinateLock", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu

        inputLock.onUnlock = { [weak self] in self?.refreshUI() }
        vpn.onStateChange = { [weak self] in
            guard let self else { return }
            if self.vpn.state == .connected || self.vpn.state == .disconnecting { self.sessionPassword = nil }
            self.refreshUI()
        }
        vpn.onCertificateRejected = { [weak self] pin in self?.handleRejectedCertificate(pin) }
        vpn.onAnswerNeeded = { [weak self] prompt in self?.askSecondFactorAnswer(prompt) }
        vpn.onUnexpectedExit = { [weak self] reason in
            self?.sessionPassword = nil
            Notifier.post(title: "VPN disconnected", message: reason)
        }
        vpn.refreshExternalState()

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
        vpn.stopAndWait()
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
        vpn.refreshExternalState()
    }

    private func refreshVPNItem() {
        vpnItem.isEnabled = true
        vpnItem.toolTip = nil
        switch vpn.state {
        case .disconnected:
            vpnItem.title = "VPN"
            vpnItem.state = .off
        case .connecting:
            vpnItem.title = "VPN (connecting…)"
            vpnItem.state = .mixed
        case .connected:
            vpnItem.title = "VPN"
            vpnItem.state = .on
        case .disconnecting:
            vpnItem.title = "VPN (disconnecting…)"
            vpnItem.state = .mixed
            vpnItem.isEnabled = false
        case .external:
            vpnItem.title = "VPN (started outside CaffeinateLock)"
            vpnItem.state = .on
            vpnItem.isEnabled = false
            vpnItem.toolTip = "openconnect is running but wasn't started here, so it can only be stopped where it was started."
        }
    }

    @objc private func toggleVPN() {
        if vpn.isRunningOwnSession {
            vpn.stop()
            return
        }
        guard VPNSettings.config.isComplete else {
            if configureVPN(connectAfterSaving: true) { toggleVPN() }
            return
        }
        let config = VPNSettings.config
        guard let password = sessionPassword ?? VPNSettings.password(for: config.username) ?? askForPassword(config) else {
            return
        }
        // Kept until the attempt settles, so "Use New Certificate" can reconnect without asking again.
        sessionPassword = password
        do {
            try vpn.start(password: password)
        } catch VPN.StartError.openconnectMissing {
            sessionPassword = nil
            NSApp.activate(ignoringOtherApps: true)
            showError("openconnect not found", """
                Install openconnect (e.g. brew install openconnect), or point CaffeinateLock at it with
                defaults write com.local.caffeinatelock vpnOpenconnectPath -string /path/to/openconnect
                """)
        } catch {
            sessionPassword = nil
            NSApp.activate(ignoringOtherApps: true)
            if case VPN.StartError.launchFailed(let message) = error {
                showError("Couldn't start the VPN", message)
            } else {
                showError("Couldn't start the VPN", error.localizedDescription)
            }
        }
    }

    /// Asked on connect when no password is saved. Returns nil on Cancel.
    private func askForPassword(_ config: VPNConfig) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 30, width: 260, height: 24))
        let remember = NSButton(checkboxWithTitle: "Remember password in Keychain", target: nil, action: nil)
        remember.state = VPNSettings.rememberPassword ? .on : .off
        remember.frame = NSRect(x: 0, y: 0, width: 260, height: 22)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 54))
        container.addSubview(field)
        container.addSubview(remember)

        let alert = NSAlert()
        alert.messageText = "VPN password"
        alert.informativeText = "Password for \(config.username) on \(config.server)."
        alert.accessoryView = container
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return nil }

        VPNSettings.rememberPassword = remember.state == .on
        if remember.state == .on, !VPNSettings.setPassword(field.stringValue, for: config.username) {
            showError("Couldn't save the password", "The VPN password couldn't be written to the Keychain. It will be used for this connection only.")
        }
        return field.stringValue
    }

    @objc private func showVPNLog() {
        if !FileManager.default.fileExists(atPath: VPNLog.url.path) {
            VPNLog.write("log created")
            VPNLog.flush()
        }
        // .log files open in Console.app, which follows the file as it grows.
        NSWorkspace.shared.open(VPNLog.url)
    }

    /// openconnect is blocked on a second-factor prompt (e.g. Duo) with no saved answer. An option number can be
    /// remembered as the Second answer; a passcode is one-time, so it never is.
    private func askSecondFactorAnswer(_ prompt: String) {
        NSApp.activate(ignoringOtherApps: true)
        // Pre-fill the first listed option ("1. Duo Push to …" → "1").
        let firstOption = prompt.split(separator: "\n").lazy
            .compactMap { line -> String? in
                guard let range = line.range(of: #"^\d+(?=\. )"#, options: .regularExpression) else { return nil }
                return String(line[range])
            }
            .first
        let field = NSTextField(frame: NSRect(x: 0, y: 30, width: 260, height: 24))
        field.stringValue = firstOption ?? ""
        field.placeholderString = "option number or passcode"
        let remember = NSButton(checkboxWithTitle: "Always use this option (not for passcodes)", target: nil, action: nil)
        remember.state = .on
        remember.frame = NSRect(x: 0, y: 0, width: 300, height: 22)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 54))
        container.addSubview(field)
        container.addSubview(remember)

        let alert = NSAlert()
        alert.messageText = "VPN two-factor authentication"
        alert.informativeText = prompt
        alert.accessoryView = container
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else {
            vpn.stop()
            return
        }
        let typed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else {
            vpn.stop()
            return
        }
        // Option numbers are 1–2 digits; Duo passcodes are 6+, and saving one would fail on the next connection.
        if remember.state == .on, typed.count <= 2, typed.allSatisfy(\.isNumber) {
            var config = VPNSettings.config
            config.extraAnswer = typed
            VPNSettings.config = config
            VPNLog.write("prompt: option \(typed) saved as Second answer")
        }
        vpn.sendAnswer(typed)
    }

    @objc private func openVPNSetup() {
        configureVPN(connectAfterSaving: false)
    }

    /// Returns true when the settings were saved and are complete enough to connect. A password typed here
    /// with "Remember password" off is used for the next connection only.
    @discardableResult
    private func configureVPN(connectAfterSaving: Bool) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        var config = VPNSettings.config
        let hasPassword = !config.username.isEmpty && VPNSettings.password(for: config.username) != nil

        func field(_ value: String, placeholder: String) -> NSTextField {
            let f = NSTextField(string: value)
            f.placeholderString = placeholder
            return f
        }
        let server = field(config.server, placeholder: "vpn.example.com")
        let username = field(config.username, placeholder: "username")
        let password = NSSecureTextField(string: "")
        password.placeholderString = hasPassword ? "Saved in Keychain (leave empty to keep)" : "password"
        let remember = NSButton(checkboxWithTitle: "Remember password in Keychain", target: nil, action: nil)
        remember.state = VPNSettings.rememberPassword ? .on : .off
        let cert = field(config.serverCert, placeholder: "empty = get it from the server")
        let extra = field(config.extraAnswer, placeholder: "e.g. 1 (optional)")

        let rows: [(String, NSView)] = [
            ("Server:", server), ("Username:", username), ("Password:", password), ("", remember),
            ("Server cert:", cert), ("Second answer:", extra),
        ]
        let grid = NSGridView(views: rows.map { label, control in
            control.translatesAutoresizingMaskIntoConstraints = false
            control.widthAnchor.constraint(equalToConstant: 260).isActive = true
            return [NSTextField(labelWithString: label), control]
        })
        grid.column(at: 0).xPlacement = .trailing
        grid.rowSpacing = 8
        grid.frame = NSRect(x: 0, y: 0, width: 370, height: grid.fittingSize.height)

        let alert = NSAlert()
        alert.messageText = "VPN (openconnect)"
        alert.informativeText = """
            CaffeinateLock runs sudo -n openconnect with these settings, so openconnect needs a NOPASSWD sudoers rule. \
            On every connection it sends the password and then the "Second answer" (e.g. 1) to openconnect for you. \
            With "Remember password" off, it asks for the password each time instead. \
            Leave "Server cert" empty and CaffeinateLock asks the server for it when you save.
            """
        alert.accessoryView = grid
        alert.addButton(withTitle: connectAfterSaving ? "Save and Connect" : "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = config.server.isEmpty ? server : password
        guard alert.runModal() == .alertFirstButtonReturn else { return false }

        let trim = { (f: NSTextField) in f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        let oldUsername = config.username
        config = VPNConfig(server: trim(server), serverCert: trim(cert), username: trim(username), extraAnswer: trim(extra))
        if config.serverCert.isEmpty, !config.server.isEmpty {
            config.serverCert = lookUpAndConfirmServerCert(server: config.server)
        }
        VPNSettings.config = config
        VPNSettings.rememberPassword = remember.state == .on

        let typed = password.stringValue
        if VPNSettings.rememberPassword {
            if !typed.isEmpty, !config.username.isEmpty, !VPNSettings.setPassword(typed, for: config.username) {
                showError("Couldn't save the password", "The VPN password couldn't be written to the Keychain.")
                return false
            }
        } else {
            for name in Set([oldUsername, config.username]) where !name.isEmpty {
                VPNSettings.deletePassword(for: name)
            }
            if !typed.isEmpty { sessionPassword = typed }
        }

        guard config.isComplete else {
            if connectAfterSaving {
                showError("VPN not set up", "Server and username are required to connect.")
            }
            return false
        }
        return true
    }

    /// Fetches the certificate pin openconnect would need and asks before trusting it. Returns "" when no pin
    /// is needed, the lookup failed, or the user declined.
    private func lookUpAndConfirmServerCert(server: String) -> String {
        switch VPN.lookUpServerCert(server: server) {
        case .notNeeded:
            return ""
        case .failed(let reason):
            showError("Couldn't check the server certificate", """
                \(reason)

                The settings are saved without a certificate pin. If connecting fails because the certificate \
                can't be verified, CaffeinateLock will offer to trust it then.
                """)
            return ""
        case .pin(let pin):
            return confirmCertificate(newPin: pin, oldPin: nil, server: server) ? pin : ""
        }
    }

    /// Asks whether to trust `newPin`. With an `oldPin`, this is the "certificate changed" prompt showing both.
    private func confirmCertificate(newPin: String, oldPin: String?, server: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        if let oldPin {
            alert.alertStyle = .critical
            alert.messageText = "The certificate of \(server) has changed"
            alert.informativeText = """
                The server no longer presents the certificate you trusted.

                Old: \(oldPin)
                New: \(newPin)

                This is expected after the server gets a new key, but it is also what an interception attempt \
                looks like. Only accept it if you know the certificate was renewed.

                If you decline, the VPN won't connect, and you'll be asked again on the next connection.
                """
            alert.addButton(withTitle: "Use New Certificate")
            alert.addButton(withTitle: "Decline")
        } else {
            alert.alertStyle = .warning
            alert.messageText = "Trust the certificate of \(server)?"
            alert.informativeText = """
                macOS can't verify this certificate on its own, so openconnect only accepts it if it's pinned. \
                The server presents:

                \(newPin)

                Only trust it on a network you trust. If you have the expected pin (from IT or an existing \
                script), compare it first. If you decline, the VPN won't connect.
                """
            alert.addButton(withTitle: "Trust")
            alert.addButton(withTitle: "Decline")
        }
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// The connection stopped at the certificate check. Declining keeps the old pin, so the next connection
    /// fails the same way and asks again: there's no way to connect without accepting.
    private func handleRejectedCertificate(_ newPin: String) {
        var config = VPNSettings.config
        let oldPin = config.serverCert.isEmpty ? nil : config.serverCert
        guard confirmCertificate(newPin: newPin, oldPin: oldPin, server: config.server) else {
            sessionPassword = nil
            return
        }
        config.serverCert = newPin
        VPNSettings.config = config
        toggleVPN()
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
        refreshVPNItem()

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
        let vpnUp = vpn.state == .connected || vpn.state == .external
        statusItem.button?.title = vpnUp ? "VPN" : ""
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
