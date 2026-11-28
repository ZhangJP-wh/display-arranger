import AppKit
import Darwin

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// NSApplication.delegate is weak; keep the instance alive for the whole run.
    private static var retained: AppDelegate?
    /// Held for the process lifetime so a second instance exits instead of showing two icons.
    private static var instanceLockFd: Int32 = -1

    static func main() {
        guard claimSoleInstance() else { exit(0) }
        let delegate = AppDelegate()
        retained = delegate
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    private static func claimSoleInstance() -> Bool {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/显示器排列", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("instance.lock").path
        let fd = open(path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { return true }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return false
        }
        instanceLockFd = fd
        return true
    }

    private var statusBar: StatusBarController?
    private var unlockMonitor: UnlockMonitor?
    private let coordinator = ArrangeCoordinator()
    private let loginItems = LoginItemManager()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let bar = StatusBarController(coordinator: coordinator, loginItems: loginItems)
        statusBar = bar
        coordinator.onStatus = { [weak bar] text in
            bar?.setStatus(text)
        }
        loginItems.applyDefaultIfNeeded()
        if AccessibilityPermission.isTrusted && loginItems.needsApproval {
            bar.setStatus(Copy.loginNeedsApproval)
        }
        bar.refreshAppearance()
        presentFirstRunIfNeeded()
        let monitor = UnlockMonitor(coordinator: coordinator)
        monitor.start()
        unlockMonitor = monitor
        AppLog.write("已启动")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppLog.write("正在退出")
    }

    private func presentFirstRunIfNeeded() {
        if AccessibilityPermission.isTrusted {
            if !UserDefaults.standard.bool(forKey: DefaultsKey.didShowClickHelp) {
                GuideWindowController.shared.showWelcome()
                UserDefaults.standard.set(true, forKey: DefaultsKey.didShowClickHelp)
            }
        } else {
            GuideWindowController.shared.showPermission()
            UserDefaults.standard.set(true, forKey: DefaultsKey.didShowClickHelp)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                AccessibilityPermission.prompt()
            }
        }
    }
}
