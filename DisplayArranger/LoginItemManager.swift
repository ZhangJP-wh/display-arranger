import AppKit
import ServiceManagement

final class LoginItemManager {
    var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    var needsApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    func applyDefaultIfNeeded() {
        if UserDefaults.standard.bool(forKey: DefaultsKey.loginItemUserDisabled) { return }
        switch SMAppService.mainApp.status {
        case .enabled:
            UserDefaults.standard.set(true, forKey: DefaultsKey.didApplyDefaultLoginItem)
        case .requiresApproval:
            UserDefaults.standard.set(true, forKey: DefaultsKey.didApplyDefaultLoginItem)
            AppLog.write("开机启动已登记，还等你在系统设置里允许")
        case .notRegistered, .notFound:
            guard !UserDefaults.standard.bool(forKey: DefaultsKey.didApplyDefaultLoginItem) else { return }
            do {
                try SMAppService.mainApp.register()
                UserDefaults.standard.set(true, forKey: DefaultsKey.didApplyDefaultLoginItem)
                AppLog.write("已打开开机自动启动")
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
        } else {
            UserDefaults.standard.set(true, forKey: DefaultsKey.loginItemUserDisabled)
            try SMAppService.mainApp.unregister()
        }
    }

    func openSettings() {
        SystemSettingsLinks.openLoginItems()
    }
}
