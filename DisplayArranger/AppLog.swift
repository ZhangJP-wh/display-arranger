import Foundation

enum AppLog {
    private static let url: URL = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/显示器排列.log")
    }()

    static func write(_ message: String) {
        NSLog("显示器排列: %@", message)
        let line = "[\(stamp())] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        let manager = FileManager.default
        if !manager.fileExists(atPath: url.path) {
            manager.createFile(atPath: url.path, contents: data)
            return
        }
        if let attrs = try? manager.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? NSNumber,
           size.intValue > 500_000 {
            try? manager.removeItem(at: url)
            manager.createFile(atPath: url.path, contents: data)
            return
        }
        do {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch {
            // Logging must not stop the app.
        }
    }

    private static func stamp() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: Date())
    }
}
