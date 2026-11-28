import AppKit

/// Unlock is `com.apple.screenIsUnlocked` on the distributed notification center.
/// It is not a documented API, but it is the signal macOS actually posts when the
/// lock screen goes away. Delivery is immediate so a background app still hears it.
/// After a long sleep that notice is sometimes missing, so a wake is checked too,
/// and ignored while the screen is still locked. Screen-parameter changes are used
/// to retry once Universal Control brings the other display back.
final class UnlockMonitor: NSObject {
    private let coordinator: ArrangeCoordinator
    private var pending: DispatchWorkItem?
    private var cycleStart: Date?

    init(coordinator: ArrangeCoordinator) {
        self.coordinator = coordinator
    }

    func start() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(
            self,
            selector: #selector(screenUnlocked(_:)),
            name: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
        center.addObserver(
            self,
            selector: #selector(screenLocked(_:)),
            name: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(
            self,
            selector: #selector(didWake(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        workspace.addObserver(
            self,
            selector: #selector(didWake(_:)),
            name: NSWorkspace.screensDidWakeNotification,
            object: nil
        )
        workspace.addObserver(
            self,
            selector: #selector(willSleep(_:)),
            name: NSWorkspace.willSleepNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        AppLog.write("开始听解锁通知")
        if coordinator.shouldArrangeOnLaunch() {
            AppLog.write("启动时发现上次还没排完，按解锁来排列")
            coordinator.noteUnlocked()
            schedule(reason: "启动补排")
        }
    }

    @objc private func screenUnlocked(_ notification: Notification) {
        AppLog.write("收到解锁通知")
        coordinator.noteUnlocked()
        schedule(reason: "解锁")
    }

    @objc private func screenLocked(_ notification: Notification) {
        AppLog.write("收到锁屏通知")
        cancelPending()
        cycleStart = nil
        coordinator.noteLocked()
    }

    @objc private func willSleep(_ notification: Notification) {
        AppLog.write("电脑准备睡眠")
        cancelPending()
        cycleStart = nil
        coordinator.noteGoingToSleep()
    }

    @objc private func didWake(_ notification: Notification) {
        let name = notification.name.rawValue
        AppLog.write("电脑已唤醒（\(name)）")
        DispatchQueue.main.asyncAfter(deadline: .now() + Timing.wakeRecheck) { [weak self] in
            guard let self else { return }
            if SessionLock.isLocked() {
                AppLog.write("唤醒后屏幕仍锁着，等解锁再排列")
                return
            }
            AppLog.write("唤醒后屏幕没有锁，按解锁来排列")
            self.coordinator.noteUnlocked()
            self.schedule(reason: "唤醒")
        }
    }

    @objc private func screensChanged(_ notification: Notification) {
        guard coordinator.shouldRetryAfterScreenChange() else { return }
        if SessionLock.isLocked() { return }
        AppLog.write("屏幕有变化，再试一次自动排列")
        schedule(reason: "屏幕变化")
    }

    /// Coalesce unlock, wake, and display-change into one attempt after things settle.
    private func schedule(reason: String) {
        guard coordinator.autoArrangeEnabled else { return }
        if cycleStart == nil { cycleStart = Date() }
        let elapsed = Date().timeIntervalSince(cycleStart ?? Date())
        let remainingCap = Timing.unlockCoalesceCap - elapsed
        let delay = max(0, min(Timing.unlockSettle, remainingCap))
        cancelPending()
        let work = DispatchWorkItem { [weak self] in
            self?.pending = nil
            self?.coordinator.arrangeAfterUnlock()
        }
        pending = work
        AppLog.write("将在\(Int(delay.rounded()))秒后尝试排列（\(reason)）")
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func cancelPending() {
        pending?.cancel()
        pending = nil
    }
}
