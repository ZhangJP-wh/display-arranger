import AppKit

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// NSApplication.delegate is weak; keep the instance alive for the whole run.
    private static var retained: AppDelegate?

    static func main() {
        let delegate = AppDelegate()
        retained = delegate
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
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
