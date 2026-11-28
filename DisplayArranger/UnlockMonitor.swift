import AppKit

/// Unlock is `com.apple.screenIsUnlocked` on the distributed notification center.
/// It is not a documented API, but it is the signal macOS actually posts when the
/// lock screen goes away. Delivery is immediate so a background app still hears it.
/// After a long sleep that notice is sometimes missing, so a wake is checked too,
/// and ignored while the screen is still locked.
final class UnlockMonitor: NSObject {
    private let coordinator: ArrangeCoordinator
    private var pending: DispatchWorkItem?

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
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(didWake(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        AppLog.write("开始听解锁通知")
    }

    @objc private func screenUnlocked(_ notification: Notification) {
        AppLog.write("收到解锁通知")
        schedule()
    }

    @objc private func screenLocked(_ notification: Notification) {
        AppLog.write("收到锁屏通知")
        pending?.cancel()
        pending = nil
        coordinator.noteLocked()
    }

    @objc private func didWake(_ notification: Notification) {
        AppLog.write("电脑已唤醒")
        DispatchQueue.main.asyncAfter(deadline: .now() + Timing.wakeRecheck) { [weak self] in
            guard let self else { return }
            if SessionLock.isLocked() {
                AppLog.write("唤醒后屏幕仍锁着，等解锁再排列")
                return
            }
            AppLog.write("唤醒后屏幕没有锁，按解锁来排列")
            self.schedule()
        }
    }

    private func schedule() {
        guard coordinator.autoArrangeEnabled else { return }
        if pending != nil { return }
        let work = DispatchWorkItem { [weak self] in
            self?.pending = nil
            self?.coordinator.arrangeAfterUnlock()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Timing.unlockSettle, execute: work)
    }
}
