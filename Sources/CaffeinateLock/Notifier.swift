import Foundation

/// Posts a macOS notification through osascript, which needs no notification entitlement or permission prompt.
enum Notifier {
    static func post(title: String, message: String) {
        let script = "display notification \(appleScriptString(message)) with title \(appleScriptString(title)) sound name \"Basso\""
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    private static func appleScriptString(_ s: String) -> String {
        let escaped = s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
