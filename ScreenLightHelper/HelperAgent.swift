import Darwin
import Foundation

/// Keeps 「点亮屏幕」 running in the logged-in session on the Mac mini.
enum HelperAgent {
    static let label = "local.displayarranger.screenlight"

    static func install() {
        guard let executable = Bundle.main.executablePath, !executable.isEmpty else {
            HelperLog.write("没有找到自己的程序，没法设成一直开着。")
            return
        }
        let plistURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
        do {
            try FileManager.default.createDirectory(
                at: plistURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let contents: [String: Any] = [
                "Label": label,
                "ProgramArguments": [executable, "--listen"],
                "RunAtLoad": true,
                "KeepAlive": true,
                "LimitLoadToSessionType": "Aqua",
                "ProcessType": "Interactive"
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: contents, format: .xml, options: 0)
            try data.write(to: plistURL, options: .atomic)
        } catch {
            HelperLog.write("没能写成开机就运行：\(error.localizedDescription)")
            return
        }
        let domain = "gui/\(getuid())"
        _ = launchctl(["bootout", "\(domain)/\(label)"])
        let status = launchctl(["bootstrap", domain, plistURL.path])
        if status == 0 {
            HelperLog.write("已经设成登录后一直开着。点亮屏幕会留在这台 Mac mini 上。")
        } else {
            HelperLog.write("登录项没有加载成功（\(status)）。可以再打开一次「点亮屏幕」。")
        }
    }

    @discardableResult
    private static func launchctl(_ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            HelperLog.write("launchctl 失败：\(error.localizedDescription)")
            return -1
        }
    }
}
