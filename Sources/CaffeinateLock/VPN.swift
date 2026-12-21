import Foundation
import Security

/// Connection details for an openconnect VPN. Stored in UserDefaults; the password lives in the Keychain.
struct VPNConfig: Equatable {
    var server = ""
    /// Optional `--servercert` value, e.g. `pin-sha256:AbC…=`.
    var serverCert = ""
    var username = ""
    /// Optional extra line written to openconnect's stdin after the password (e.g. a group or MFA choice).
    var extraAnswer = ""

    var isComplete: Bool { !server.isEmpty && !username.isEmpty }
}

enum VPNSettings {
    private static let serverKey = "vpnServer"
    private static let serverCertKey = "vpnServerCert"
    private static let usernameKey = "vpnUsername"
    private static let extraAnswerKey = "vpnExtraAnswer"
    private static let openconnectPathKey = "vpnOpenconnectPath"
    private static let rememberPasswordKey = "vpnRememberPassword"
    private static let keychainService = "com.local.caffeinatelock.vpn"

    /// Common install locations, tried in order. Override with
    /// `defaults write com.local.caffeinatelock vpnOpenconnectPath -string /path/to/openconnect`.
    private static let openconnectCandidates = [
        "/run/current-system/sw/bin/openconnect",
        "/opt/homebrew/bin/openconnect",
        "/usr/local/bin/openconnect",
    ]

    static var config: VPNConfig {
        get {
            let d = UserDefaults.standard
            return VPNConfig(
                server: d.string(forKey: serverKey) ?? "",
                serverCert: d.string(forKey: serverCertKey) ?? "",
                username: d.string(forKey: usernameKey) ?? "",
                extraAnswer: d.string(forKey: extraAnswerKey) ?? ""
            )
        }
        set {
            let d = UserDefaults.standard
            d.set(newValue.server, forKey: serverKey)
            d.set(newValue.serverCert, forKey: serverCertKey)
            d.set(newValue.username, forKey: usernameKey)
            d.set(newValue.extraAnswer, forKey: extraAnswerKey)
        }
    }

    /// The path passed to sudo. It must be the exact path allowed in sudoers.
    static var openconnectPath: String? {
        if let custom = UserDefaults.standard.string(forKey: openconnectPathKey), !custom.isEmpty {
            return FileManager.default.isExecutableFile(atPath: custom) ? custom : nil
        }
        return openconnectCandidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// When false the password is never written to the Keychain and is asked for on every connection.
    static var rememberPassword: Bool {
        get { UserDefaults.standard.object(forKey: rememberPasswordKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: rememberPasswordKey) }
    }

    static func deletePassword(for username: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: username,
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func password(for username: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: username,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func setPassword(_ password: String, for username: String) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: username,
        ]
        let data = Data(password.utf8)
        let status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = data
            add[kSecAttrLabel as String] = "CaffeinateLock VPN"
            return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }
}

/// Runs `sudo -n openconnect …` as a child process. Requires a NOPASSWD sudoers rule for the openconnect binary,
/// because a menu bar app has no terminal to type a sudo password into.
final class VPN {
    enum State: Equatable {
        case disconnected
        case connecting
        case connected
        case disconnecting
        /// An openconnect process is running that this app did not start (e.g. launched from Terminal).
        case external
    }

    enum StartError: Error {
        case notConfigured
        case noPassword
        case openconnectMissing
        case launchFailed(String)
    }

    private(set) var state: State = .disconnected {
        didSet {
            guard state != oldValue else { return }
            VPNLog.write("state: \(oldValue) -> \(state)")
            onStateChange?()
        }
    }
    var onStateChange: (() -> Void)?
    /// A session this app started ended without being asked to. The argument is a human-readable reason.
    var onUnexpectedExit: ((String) -> Void)?
    /// The server's certificate failed verification (e.g. it changed since it was pinned). The argument is the
    /// `pin-sha256:…` openconnect suggests trusting. Called instead of `onUnexpectedExit`.
    var onCertificateRejected: ((String) -> Void)?
    /// openconnect is waiting for an answer to a second-factor prompt (e.g. Duo's "Passcode or option (1-1):")
    /// that the saved Second answer didn't cover. The argument is the prompt with the options listed before it.
    /// Reply with `sendAnswer(_:)`, or `stop()` to give up.
    var onAnswerNeeded: ((String) -> Void)?

    init() {
        // stdin stays open for second-factor answers; writing after openconnect exits must not kill the app.
        signal(SIGPIPE, SIG_IGN)
    }

    private var process: Process?
    private var stopRequested = false
    private var pendingOutput = ""
    private var recentLines: [String] = []
    private var offeredServerCert: String?
    private var stdinHandle: FileHandle?
    /// Answers already written ahead of the prompts that consume them (the saved Second answer).
    private var queuedAnswers = 0
    /// Lines since the start of the current second-factor block, shown in the prompt dialog.
    private var promptContext: [String] = []

    var isRunningOwnSession: Bool { process != nil }

    /// Connects with `password`, or with the one saved in the Keychain when it's nil.
    func start(password: String? = nil) throws {
        guard process == nil else { return }
        let config = VPNSettings.config
        guard config.isComplete else { throw StartError.notConfigured }
        guard let password = password ?? VPNSettings.password(for: config.username), !password.isEmpty else {
            throw StartError.noPassword
        }
        guard let openconnect = VPNSettings.openconnectPath else { throw StartError.openconnectMissing }

        var arguments = ["-n", openconnect, config.server, "--user=\(config.username)", "--passwd-on-stdin"]
        if !config.serverCert.isEmpty {
            arguments.append("--servercert=\(config.serverCert)")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        process.arguments = arguments
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output

        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async { self?.consume(text) }
        }
        process.terminationHandler = { [weak self] finished in
            // Give the output handler a moment to deliver openconnect's last lines, which usually say why it exited.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.handleExit(of: finished) }
        }

        // Logged without the password; stdin is described, never written out.
        VPNLog.write("start: /usr/bin/sudo \(arguments.joined(separator: " "))")
        VPNLog.write("start: stdin = password + \(config.extraAnswer.isEmpty ? "nothing else (Second answer is empty)" : "second answer \"\(config.extraAnswer)\"")")
        do {
            try process.run()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            VPNLog.write("start: launch failed: \(error.localizedDescription)")
            throw StartError.launchFailed(error.localizedDescription)
        }
        VPNLog.write("start: sudo pid \(process.processIdentifier)")

        var stdin = password + "\n"
        if !config.extraAnswer.isEmpty {
            stdin += config.extraAnswer + "\n"
        }
        input.fileHandleForWriting.write(Data(stdin.utf8))
        // Left open (unlike `echo … | sudo openconnect`) so a second-factor prompt the saved answer doesn't cover
        // can still be answered; closed when openconnect exits.
        stdinHandle = input.fileHandleForWriting
        queuedAnswers = config.extraAnswer.isEmpty ? 0 : 1
        promptContext = []

        self.process = process
        stopRequested = false
        pendingOutput = ""
        recentLines = []
        offeredServerCert = nil
        state = .connecting
    }

    /// Asks openconnect to log off cleanly. sudo relays SIGINT to openconnect, the same as Ctrl-C in Terminal.
    func stop() {
        guard let process, process.isRunning else { return }
        VPNLog.write("stop: requested by user, sending SIGINT")
        stopRequested = true
        state = .disconnecting
        process.interrupt()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak process] in
            if let process, process.isRunning {
                VPNLog.write("stop: still running after 6 s, sending SIGTERM")
                process.terminate()
            }
        }
    }

    /// For app quit: interrupt and wait briefly so the tunnel is not left behind.
    func stopAndWait(timeout: TimeInterval = 3) {
        guard let process, process.isRunning else { return }
        VPNLog.write("stop: app quitting, sending SIGINT")
        stopRequested = true
        process.interrupt()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            usleep(50_000)
        }
        if process.isRunning { process.terminate() }
        VPNLog.flush()
    }

    /// Picks up openconnect sessions started outside the app, so the menu doesn't claim the VPN is off.
    func refreshExternalState() {
        guard process == nil else { return }
        state = Self.isOpenconnectRunning() ? .external : .disconnected
    }

    private func consume(_ text: String) {
        pendingOutput += text
        while let newline = pendingOutput.firstIndex(of: "\n") {
            let line = pendingOutput[..<newline].trimmingCharacters(in: .whitespacesAndNewlines)
            pendingOutput.removeSubrange(...newline)
            guard !line.isEmpty else { continue }
            VPNLog.write("openconnect: \(line)")
            recentLines.append(line)
            if recentLines.count > 8 { recentLines.removeFirst() }
            if let pin = Self.suggestedServerCert(in: line) { offeredServerCert = pin }
            trackSecondFactorPrompt(line)
            // e.g. "Connected as 10.1.2.3, using SSL, with ESP in progress" / "Configured as 10.1.2.3, …".
            // Not hasPrefix: a prompt printed without a newline ("Password1:") gets glued to the front of it.
            if state == .connecting, line.contains("Connected as ") || line.contains("Configured as ") {
                state = .connected
            }
        }
    }

    /// Sends one line to openconnect's stdin. The answer itself isn't logged (it may be a one-time passcode).
    func sendAnswer(_ answer: String) {
        guard let process, process.isRunning, let stdinHandle else { return }
        do {
            try stdinHandle.write(contentsOf: Data((answer + "\n").utf8))
            VPNLog.write("answer sent (\(answer.count) characters)")
        } catch {
            VPNLog.write("answer not sent: \(error.localizedDescription)")
        }
    }

    /// Duo (and similar) print a header, the options, then "Passcode or option (1-N):" on its own line.
    private func trackSecondFactorPrompt(_ line: String) {
        if line.contains("two-factor") || line.hasPrefix("Enter a passcode") {
            if line.contains("two-factor") { promptContext = [] }
            promptContext.append(line)
            return
        }
        if !promptContext.isEmpty, line.range(of: #"^\d+\. "#, options: .regularExpression) != nil {
            promptContext.append(line)
            return
        }
        guard line.contains("Passcode or option") else { return }
        promptContext.append(line)
        if queuedAnswers > 0 {
            queuedAnswers -= 1
            VPNLog.write("prompt: answered with the saved Second answer")
        } else {
            VPNLog.write("prompt: no saved answer left, asking the user")
            onAnswerNeeded?(promptContext.joined(separator: "\n"))
        }
        promptContext = []
    }

    private func handleExit(of finished: Process) {
        guard finished === process else { return }
        try? stdinHandle?.close()
        stdinHandle = nil
        (finished.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        // Prompts like "Password:" have no trailing newline, so they're still in the buffer.
        let unfinished = pendingOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !unfinished.isEmpty {
            VPNLog.write("openconnect (no newline): \(unfinished)")
            recentLines.append(unfinished)
        }
        pendingOutput = ""
        let reason = finished.terminationReason == .uncaughtSignal ? "signal" : "status"
        VPNLog.write("exit: \(reason) \(finished.terminationStatus)\(stopRequested ? " (requested)" : " (unexpected)")")
        process = nil
        let wasRequested = stopRequested
        stopRequested = false
        refreshExternalState()
        guard !wasRequested else { return }
        if let pin = offeredServerCert, let onCertificateRejected {
            VPNLog.write("certificate rejected, server offers \(pin)")
            onCertificateRejected(pin)
        } else {
            let message = exitReason(status: finished.terminationStatus)
            VPNLog.write("notify: \(message.replacingOccurrences(of: "\n", with: " | "))")
            onUnexpectedExit?(message)
        }
    }

    private func exitReason(status: Int32) -> String {
        let log = recentLines.joined(separator: "\n")
        if log.contains("a password is required") {
            return """
                sudo asked for a password. CaffeinateLock needs a NOPASSWD sudoers rule for \
                \(VPNSettings.openconnectPath ?? "openconnect") (see the README).
                """
        }
        let tail = recentLines.suffix(4).joined(separator: "\n")
        return tail.isEmpty ? "openconnect exited with status \(status)." : tail
    }

    enum ServerCertLookup: Equatable {
        /// The system trusts the certificate, so no pin is needed.
        case notNeeded
        /// The certificate isn't trusted by the system; pinning this value makes openconnect accept it.
        case pin(String)
        case failed(String)
    }

    /// Asks the server for its certificate the way openconnect sees it, without root and without opening a tunnel:
    /// `openconnect --non-inter --authenticate` with no password stops at the certificate check (or the login form)
    /// and, when the certificate can't be verified, prints the `--servercert pin-sha256:…` to trust it.
    static func lookUpServerCert(server: String, timeout: TimeInterval = 15) -> ServerCertLookup {
        guard let openconnect = VPNSettings.openconnectPath else { return .failed("openconnect not found.") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: openconnect)
        process.arguments = ["--non-inter", "--authenticate", "--passwd-on-stdin", "--user=caffeinatelock-probe", server]
        let output = Pipe()
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        do { try process.run() } catch { return .failed(error.localizedDescription) }
        // An empty password: openconnect reads stdin before connecting and gives up on EOF.
        input.fileHandleForWriting.write(Data("\n".utf8))
        try? input.fileHandleForWriting.close()

        var data = Data()
        let reader = DispatchQueue(label: "vpn.certlookup")
        let done = DispatchSemaphore(value: 0)
        reader.async {
            data = output.fileHandleForReading.readDataToEndOfFile()
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return .failed("The server didn't answer within \(Int(timeout)) seconds.")
        }
        process.waitUntilExit()

        let text = String(data: data, encoding: .utf8) ?? ""
        if let pin = text.split(separator: "\n").lazy.compactMap({ suggestedServerCert(in: String($0)) }).first {
            return .pin(pin)
        }
        if text.contains("SSL negotiation"), !text.contains("verify failed"), !text.contains("SSL connection failure"),
           !text.contains("Failed to open HTTPS") {
            return .notNeeded
        }
        let tail = text.split(separator: "\n").suffix(3).joined(separator: "\n")
        return .failed(tail.isEmpty ? "openconnect exited with status \(process.terminationStatus)." : tail)
    }

    /// Extracts the server's pin from the lines openconnect prints when it rejects a certificate:
    /// "    --servercert pin-sha256:…" (no pin given) or
    /// "None of the 1 fingerprint(s) specified via --servercert match server's certificate: pin-sha256:…" (wrong pin).
    static func suggestedServerCert(in line: String) -> String? {
        guard line.contains("--servercert") else { return nil }
        return line.split(whereSeparator: \.isWhitespace).last { $0.hasPrefix("pin-sha256:") }.map(String.init)
    }

    private static func isOpenconnectRunning() -> Bool {
        let pgrep = Process()
        pgrep.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        pgrep.arguments = ["-x", "openconnect"]
        pgrep.standardOutput = FileHandle.nullDevice
        pgrep.standardError = FileHandle.nullDevice
        guard (try? pgrep.run()) != nil else { return false }
        pgrep.waitUntilExit()
        return pgrep.terminationStatus == 0
    }
}
