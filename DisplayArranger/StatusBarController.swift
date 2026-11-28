import AppKit

final class StatusBarController: NSObject {
    private var statusItem: NSStatusItem!
    private let coordinator: ArrangeCoordinator
    private let loginItems: LoginItemManager
    private var statusText: String
    private var trustTimer: Timer?
    private var wasTrusted: Bool
    private var clickWork: DispatchWorkItem?
    /// Status bar buttons often report clickCount as 1 even for a real double-click.
    private var lastLeftClickAt: TimeInterval = 0

    init(coordinator: ArrangeCoordinator, loginItems: LoginItemManager) {
        self.coordinator = coordinator
        self.loginItems = loginItems
        wasTrusted = AccessibilityPermission.isTrusted
        statusText = wasTrusted ? Copy.ready : Copy.needPermission
        super.init()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = MenuBarIcon.image
            button.imageScaling = .scaleProportionallyDown
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(handleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityLabel(Copy.appName)
        }
        refreshAppearance()
        trustTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] timer in
            self?.refreshTrust()
            if AccessibilityPermission.isTrusted {
                timer.invalidate()
            }
        }
    }

    func setStatus(_ text: String) {
        statusText = text
    }

    func refreshAppearance() {
        let trusted = AccessibilityPermission.isTrusted
        statusItem.button?.toolTip = trusted ? Copy.menuTip : Copy.menuTipNeedsPermission
    }

    @objc private func handleClick(_ sender: Any?) {
        let event = NSApp.currentEvent
        let secondary = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if secondary {
            clickWork?.cancel()
            clickWork = nil
            lastLeftClickAt = 0
            showMenu()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let interval = NSEvent.doubleClickInterval
        let eventCount = event?.clickCount ?? 0
        let isDouble = eventCount >= 2 || (lastLeftClickAt > 0 && (now - lastLeftClickAt) <= interval)
        lastLeftClickAt = now
        let intervalText = String(format: "%.2f", interval)
        AppLog.write("菜单栏点击 clickCount=\(eventCount) 间隔阈值=\(intervalText)秒 判定连点=\(isDouble)")
        if isDouble {
            clickWork?.cancel()
            clickWork = nil
            lastLeftClickAt = 0
            AppLog.write("连点两下图标，开始自动排列")
            coordinator.arrangeNow()
            return
        }
        clickWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.clickWork = nil
            AppLog.write("点了一下图标，开始自动排列")
            self?.coordinator.arrangeNow()
        }
        clickWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let status = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        if loginItems.needsApproval {
            let extra = NSMenuItem(title: Copy.loginNeedsApproval, action: nil, keyEquivalent: "")
            extra.isEnabled = false
            menu.addItem(extra)
        }
        menu.addItem(.separator())

        menu.addItem(item(Copy.openArrange, #selector(openArrange)))
        let arrange = item(Copy.arrangeNow, #selector(arrangeNow))
        arrange.isEnabled = AccessibilityPermission.isTrusted
        menu.addItem(arrange)
        menu.addItem(item(Copy.wakeMini, #selector(wakeMini)))
        menu.addItem(.separator())

        let auto = item(Copy.autoArrange, #selector(toggleAuto))
        auto.state = coordinator.autoArrangeEnabled ? .on : .off
        menu.addItem(auto)

        if loginItems.needsApproval {
            menu.addItem(item(Copy.loginItemApprove, #selector(approveLogin)))
        } else {
            let login = item(Copy.loginItem, #selector(toggleLogin))
            login.state = loginItems.isEnabled ? .on : .off
            menu.addItem(login)
        }
        menu.addItem(.separator())

        if AccessibilityPermission.isTrusted {
            let allowed = item(Copy.accessibilityOn, nil)
            allowed.isEnabled = false
            menu.addItem(allowed)
        } else {
            menu.addItem(item(Copy.allowAccessibility, #selector(openAccessibility)))
        }
        menu.addItem(.separator())
        menu.addItem(item(Copy.howToUse, #selector(showHelp)))
        menu.addItem(item(Copy.quit, #selector(quit)))

        guard let button = statusItem.button else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
    }

    private func item(_ title: String, _ action: Selector?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func refreshTrust() {
        let trusted = AccessibilityPermission.isTrusted
        guard trusted, !wasTrusted else { return }
        wasTrusted = true
        if statusText == Copy.needPermission {
            setStatus(Copy.ready)
        }
        refreshAppearance()
        GuideWindowController.shared.noteTrusted()
    }

    @objc private func openArrange() {
        coordinator.openArrangePage()
    }

    @objc private func arrangeNow() {
        coordinator.arrangeNow()
    }

    @objc private func wakeMini() {
        coordinator.wakeMini()
    }

    @objc private func toggleAuto() {
        coordinator.autoArrangeEnabled.toggle()
        setStatus(coordinator.autoArrangeEnabled ? Copy.ready : Copy.autoOff)
    }

    @objc private func toggleLogin() {
        do {
            try loginItems.setEnabled(!loginItems.isEnabled)
            setStatus(loginItems.isEnabled ? Copy.loginOn : Copy.loginOff)
        } catch {
            setStatus(Copy.loginFailed)
            AppLog.write("开机启动切换失败 \(error.localizedDescription)")
        }
    }

    @objc private func approveLogin() {
        loginItems.openSettings()
    }

    @objc private func openAccessibility() {
        GuideWindowController.shared.showPermission()
        SystemSettingsLinks.openAccessibility()
    }

    @objc private func showHelp() {
        if AccessibilityPermission.isTrusted {
            GuideWindowController.shared.showWelcome()
        } else {
            GuideWindowController.shared.showPermission()
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
