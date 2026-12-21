import Foundation

/// Appends timestamped lines to ~/Library/Logs/CaffeinateLock/vpn.log (Console.app shows it under Log Reports).
/// Holds openconnect's output and the app's own VPN events. Never pass it the password or anything sent on stdin.
enum VPNLog {
    static let url: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/CaffeinateLock/vpn.log")

    /// Past this size the log is moved to vpn.log.1 (one old copy kept).
    private static let maxBytes = 2_000_000
    private static let queue = DispatchQueue(label: "CaffeinateLock.VPNLog")
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    static func write(_ message: String) {
        let line = "\(formatter.string(from: Date())) \(message)\n"
        queue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > maxBytes {
                let old = url.appendingPathExtension("1")
                try? fm.removeItem(at: old)
                try? fm.moveItem(at: url, to: old)
            }
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }

    /// Blocks until queued lines are on disk (used at quit).
    static func flush() {
        queue.sync {}
    }
}
