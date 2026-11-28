import AppKit
import Darwin
import ServiceManagement

final class LoginItemManager {
    private let agentLabel = "local.displayarranger.air.keepalive"

    var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    var needsApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    func applyDefaultIfNeeded() {
        if UserDefaults.standard.bool(forKey: DefaultsKey.loginItemUserDisabled) {
            removeKeepAliveAgent()
            return
        }
        switch SMAppService.mainApp.status {
        case .enabled:
            UserDefaults.standard.set(true, forKey: DefaultsKey.didApplyDefaultLoginItem)
            syncKeepAliveAgent()
        case .requiresApproval:
            UserDefaults.standard.set(true, forKey: DefaultsKey.didApplyDefaultLoginItem)
            AppLog.write("开机启动已登记，还等你在系统设置里允许")
        case .notRegistered, .notFound:
            guard !UserDefaults.standard.bool(forKey: DefaultsKey.didApplyDefaultLoginItem) else {
                syncKeepAliveAgent()
                return
            }
            do {
                try SMAppService.mainApp.register()
                UserDefaults.standard.set(true, forKey: DefaultsKey.didApplyDefaultLoginItem)
                AppLog.write("已打开开机自动启动")
                syncKeepAliveAgent()
            } catch {
                AppLog.write("开机启动还没加上：\(error.localizedDescription)")
            }
        @unknown default:
            break
        }
    }

    func setEnabled(_ enabled: Bool) throws {
        if enabled {
            UserDefaults.standard.set(false, forKey: DefaultsKey.loginItemUserDisabled)
            try SMAppService.mainApp.register()
            UserDefaults.standard.set(true, forKey: DefaultsKey.didApplyDefaultLoginItem)
            syncKeepAliveAgent()
        } else {
            UserDefaults.standard.set(true, forKey: DefaultsKey.loginItemUserDisabled)
            try SMAppService.mainApp.unregister()
            removeKeepAliveAgent()
        }
    }

    func openSettings() {
        SystemSettingsLinks.openLoginItems()
    }

    /// If the process is killed (for example during sleep) rather than quit from
    /// the menu, launchd starts it again. A normal Quit exits 0, so it stays off
    /// until the next login. macOS may list this as a second background item.
    private func syncKeepAliveAgent() {
        guard isEnabled else { return }
        guard let executable = Bundle.main.executablePath, !executable.isEmpty else { return }
        let plistURL = agentPlistURL()
        do {
            try FileManager.default.createDirectory(
                at: plistURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let contents: [String: Any] = [
                "Label": agentLabel,
                "ProgramArguments": [executable],
                "RunAtLoad": true,
                "KeepAlive": ["SuccessfulExit": false],
                "LimitLoadToSessionType": "Aqua",
                "ProcessType": "Interactive"
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: contents, format: .xml, options: 0)
            try data.write(to: plistURL, options: .atomic)
        } catch {
            AppLog.write("守护项没有写成功：\(error.localizedDescription)")
            return
        }
        let domain = "gui/\(getuid())"
        _ = launchctl(["bootout", "\(domain)/\(agentLabel)"])
        let status = launchctl(["bootstrap", domain, plistURL.path])
        if status == 0 {
            AppLog.write("已打开进程守护，异常退出后会再启动")
        } else {
            AppLog.write("守护项没有加载成功（\(status)）")
        }
    }

    private func removeKeepAliveAgent() {
        let domain = "gui/\(getuid())"
        _ = launchctl(["bootout", "\(domain)/\(agentLabel)"])
        let plistURL = agentPlistURL()
        try? FileManager.default.removeItem(at: plistURL)
    }

    private func agentPlistURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(agentLabel).plist")
    }

    @discardableResult
    private func launchctl(_ arguments: [String]) -> Int32 {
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
            AppLog.write("launchctl 失败：\(error.localizedDescription)")
            return -1
        }
    }
}
