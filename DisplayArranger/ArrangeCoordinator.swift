import AppKit

final class ArrangeCoordinator {
    private enum Mode {
        case automatic
        case manual
        case wakeOnly
    }

    private let queue = DispatchQueue(label: "local.displayarranger.arrange", qos: .userInitiated)
    private let driver = SettingsDriver()
    private let lock = NSLock()
    private var token = 0
    private var busy = false
    private var stop = false
    private var userArranging = false
    private var lastSuccess = Date.distantPast
    private var retryUntil = Date.distantPast

    var onStatus: ((String) -> Void)?

    var autoArrangeEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: DefaultsKey.autoArrange) == nil { return true }
            return UserDefaults.standard.bool(forKey: DefaultsKey.autoArrange)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: DefaultsKey.autoArrange)
        }
    }

    func arrangeAfterUnlock() {
        guard autoArrangeEnabled else { return }
        lock.lock()
        // Do not let a leftover "user is arranging manually" flag block unlock.
        // Opening the arrange page used to leave that flag on, and a missed
        // lock notice would then skip the next unlock entirely.
        userArranging = false
        let skip = busy || Date().timeIntervalSince(lastSuccess) < Timing.successEchoCooldown
        lock.unlock()
        if skip {
            AppLog.write("这次解锁不重复排列")
            return
        }
        enqueue(.automatic)
    }

    func arrangeNow() {
        lock.lock()
        userArranging = false
        lock.unlock()
        enqueue(.automatic)
    }

    func openArrangePage() {
        lock.lock()
        userArranging = true
        lock.unlock()
        DispatchQueue.main.async {
            GuideWindowController.shared.close()
        }
        enqueue(.manual)
    }

    func wakeMini() {
        enqueue(.wakeOnly)
    }

    func noteLocked() {
        lock.lock()
        userArranging = false
        lastSuccess = .distantPast
        stop = true
        openRetryWindow()
        lock.unlock()
        setPendingArrange(true)
        AppLog.write("屏幕已锁，停下正在做的排列")
    }

    func noteGoingToSleep() {
        lock.lock()
        userArranging = false
        lastSuccess = .distantPast
        stop = true
        openRetryWindow()
        lock.unlock()
        setPendingArrange(true)
        AppLog.write("电脑即将睡眠，记下醒来后要再排列")
    }

    func noteUnlocked() {
        lock.lock()
        userArranging = false
        openRetryWindow()
        lock.unlock()
        setPendingArrange(true)
    }

    func shouldArrangeOnLaunch() -> Bool {
        guard autoArrangeEnabled, pendingArrange else { return false }
        return !SessionLock.isLocked()
    }

    func shouldRetryAfterScreenChange() -> Bool {
        guard autoArrangeEnabled, !SessionLock.isLocked() else { return false }
        lock.lock()
        defer { lock.unlock() }
        if busy { return false }
        if Date().timeIntervalSince(lastSuccess) < Timing.successEchoCooldown { return false }
        return Date() < retryUntil
    }

    private func enqueue(_ mode: Mode) {
        lock.lock()
        token += 1
        let mine = token
        stop = false
        busy = true
        lock.unlock()
        queue.async {
            self.execute(mode, token: mine)
        }
    }

    private func execute(_ mode: Mode, token mine: Int) {
        var session: SettingsSession?
        var finalReported = false
        defer {
            let replaced = wasReplaced(mine)
            let halted = shouldStop(mine)
            if let session {
                let closeSheet = mode == .automatic || replaced || halted
                driver.finish(session, closeSheet: closeSheet, restoreFocus: closeSheet)
            }
            lock.lock()
            if token == mine { busy = false }
            lock.unlock()
            if !finalReported && !replaced {
                report(Copy.ready)
            }
        }

        guard !shouldStop(mine) else { return }

        if mode == .wakeOnly {
            finalReported = runWakeOnly(token: mine)
            return
        }

        guard AccessibilityPermission.isTrusted else {
            finalReported = true
            report(Copy.needPermission)
            if mode == .manual {
                lock.lock()
                userArranging = false
                lock.unlock()
                DispatchQueue.main.async {
                    GuideWindowController.shared.showPermission()
                }
            }
            return
        }

        if mode == .automatic, SessionLock.isLocked() {
            finalReported = true
            report(Copy.stillLocked)
            return
        }

        if !prepareMini(token: mine) { return }

        if mode == .manual {
            report(Copy.openingPage)
        }

        guard let opened = driver.begin(activate: true) else {
            finalReported = true
            report(Copy.settingsDidNotOpen)
            if mode == .manual {
                lock.lock()
                userArranging = false
                lock.unlock()
            }
            return
        }
        session = opened
        guard opened.appElement != nil else {
            finalReported = true
            report(Copy.settingsDidNotOpen)
            if mode == .manual {
                lock.lock()
                userArranging = false
                lock.unlock()
            }
            return
        }

        if mode == .manual {
            finalReported = runManual(session: opened, token: mine)
        } else {
            finalReported = runAutomatic(session: opened, token: mine)
        }
    }

    private func runManual(session: SettingsSession, token mine: Int) -> Bool {
        guard let app = session.appElement else { return false }
        report(Copy.linkingPeer)
        let link = driver.ensureKeyboardLinked(in: app, session: session)
        AppLog.write("连接键盘和鼠标：\(link.rawValue)")
        if link == .enabled {
            if !sleep(2.0, token: mine) { return false }
        }
        let deadline = Date().addingTimeInterval(12)
        var presses = 0
        while Date() < deadline {
            if shouldStop(mine) { return false }
            if driver.findCanvas(in: app) != nil {
                driver.focus(session)
                report(Copy.arrangePageOpened)
                return true
            }
            if presses < 3, let button = driver.findArrangeButton(in: app) {
                driver.press(button)
                presses += 1
                if !sleep(0.8, token: mine) { return false }
                continue
            }
            if !sleep(0.4, token: mine) { return false }
        }
        driver.focus(session)
        lock.lock()
        userArranging = false
        lock.unlock()
        report(Copy.arrangeButtonMissingManual)
        AppLog.write(driver.debugDump(app))
        return true
    }

    private func runAutomatic(session: SettingsSession, token mine: Int) -> Bool {
        guard let app = session.appElement else { return false }
        let deadline = Date().addingTimeInterval(Timing.reconnectBudget)
        var presses = 0
        var lastNames: [String] = []
        report(Copy.linkingPeer)
        var link = driver.ensureKeyboardLinked(in: app, session: session)
        AppLog.write("连接键盘和鼠标：\(link.rawValue)")
        while link == .failed, Date() < deadline {
            if shouldStop(mine) { return false }
            if SessionLock.isLocked() {
                report(Copy.stillLocked)
                return true
            }
            if !sleep(Timing.pollInterval, token: mine) { return false }
            report(Copy.linkingPeer)
            link = driver.ensureKeyboardLinked(in: app, session: session, timeout: 12)
            AppLog.write("连接键盘和鼠标：\(link.rawValue)")
        }
        if link == .failed {
            report(Copy.peerNotFound)
            AppLog.write(driver.debugDump(app))
            return true
        }
        if link == .enabled {
            if !sleep(2.0, token: mine) { return false }
        }
        report(Copy.waitingForPeer)
        while Date() < deadline {

            if shouldStop(mine) { return false }
            if SessionLock.isLocked() {
                report(Copy.stillLocked)
                return true
            }
            if let canvas = driver.findCanvas(in: app) {
                let tiles = driver.tiles(in: canvas)
                lastNames = tiles.map(\.text).filter { !$0.isEmpty }
                if let pair = TileMatching.selectPair(from: tiles) {
                    let bounds = driver.frame(of: canvas)
                    let plan = ArrangementPlanner.plan(top: pair.top.frame, bottom: pair.bottom.frame, bounds: bounds)
                    if plan.alreadyCorrect {
                        markSuccess()
                        report(Copy.alreadyCorrect)
                        return true
                    }
                    guard let drag = plan.drag else {
                        report(Copy.dragFailed)
                        AppLog.write(driver.debugDump(app))
                        return true
                    }
                    report(Copy.arranging)
                    let tile = drag.which == .top ? pair.top.frame : pair.bottom.frame
                    driver.performDrag(drag, tileFrame: tile, session: session, useCover: true)
                    if placed(in: app) {
                        markSuccess()
                        report(Copy.placed)
                        return true
                    }
                    if let again = refreshedPair(in: app) {
                        let retry = ArrangementPlanner.plan(
                            top: again.top,
                            bottom: again.bottom,
                            bounds: bounds,
                            overlap: 14
                        )
                        if retry.alreadyCorrect {
                            markSuccess()
                            report(Copy.placed)
                            return true
                        }
                        if let drag2 = retry.drag {
                            let tile2 = drag2.which == .top ? again.top : again.bottom
                            driver.performDrag(drag2, tileFrame: tile2, session: session, useCover: false)
                            if placed(in: app) {
                                markSuccess()
                                report(Copy.placed)
                                return true
                            }
                        }
                    }
                    report(Copy.dragFailed)
                    AppLog.write(driver.debugDump(app))
                    return true
                }
            } else if presses < 3, let button = driver.findArrangeButton(in: app) {
                driver.press(button)
                presses += 1
                if !sleep(1.0, token: mine) { return false }
                continue
            }
            if !sleep(Timing.pollInterval, token: mine) { return false }
        }
        if presses == 0 {
            report(Copy.peerNotFound)
        } else if lastNames.isEmpty {
            report(Copy.tilesMissing)
        } else {
            report(Copy.tilesNotMatched(lastNames))
        }
        AppLog.write(driver.debugDump(app))
        return true
    }

    private func placed(in app: AXUIElement) -> Bool {
        guard let pair = refreshedPair(in: app) else { return false }
        return ArrangementPlanner.isCorrect(top: pair.top, bottom: pair.bottom)
    }

    private func refreshedPair(in app: AXUIElement) -> (top: CGRect, bottom: CGRect)? {
        guard let canvas = driver.findCanvas(in: app) else { return nil }
        guard let pair = TileMatching.selectPair(from: driver.tiles(in: canvas)) else { return nil }
        return (pair.top.frame, pair.bottom.frame)
    }

    private func markSuccess() {
        lock.lock()
        lastSuccess = Date()
        retryUntil = .distantPast
        lock.unlock()
        setPendingArrange(false)
    }

    private var pendingArrange: Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.pendingUnlockArrange)
    }

    private func setPendingArrange(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: DefaultsKey.pendingUnlockArrange)
    }

    private func openRetryWindow() {
        retryUntil = Date().addingTimeInterval(Timing.peerRetryWindow)
    }

    private func shouldStop(_ mine: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return stop || token != mine
    }

    private func wasReplaced(_ mine: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return token != mine
    }

    private func runWakeOnly(token mine: Int) -> Bool {
        report(Copy.wakingMini)
        let sent = WakeOnLan.sendMagicPackets()
        logWake(sent)
        let alreadyUp = WakeOnLan.isMiniReachable()
        if alreadyUp {
            AppLog.write("Mac mini 已经能连上，发出唤醒信号后不再等待。")
            report(sent.didSend ? Copy.wakeSent : Copy.wakeNotSent)
            return true
        }
        if !sent.didSend {
            report(Copy.wakeNotSent)
            return true
        }
        AppLog.write("还没连上 Mac mini，已发出唤醒信号，正在等待它醒来…")
        switch waitForMini(token: mine) {
        case .cancelled:
            return false
        case .reachable:
            AppLog.write("等待结束后，Mac mini 已经能连上。")
            report(Copy.wakeSucceeded)
            return true
        case .stillUnreachable:
            AppLog.write("等待结束，仍未连上 Mac mini。")
            report(Copy.wakeSent)
            return true
        }
    }

    /// Send a wake packet first. Wait only when the mini is not already reachable.
    /// Returns false if this session was cancelled.
    private func prepareMini(token mine: Int) -> Bool {
        let sent = WakeOnLan.sendMagicPackets()
        logWake(sent)
        let alreadyUp = WakeOnLan.isMiniReachable()
        if alreadyUp {
            AppLog.write("Mac mini 已经能连上，发出唤醒信号后不再等待。")
            return !shouldStop(mine)
        }
        if !sent.didSend {
            AppLog.write("没有发出唤醒信号，继续后面的排列步骤。")
            return !shouldStop(mine)
        }
        report(Copy.wakingMini)
        AppLog.write("还没连上 Mac mini，已发出唤醒信号，正在等待它醒来…")
        switch waitForMini(token: mine) {
        case .cancelled:
            return false
        case .reachable:
            AppLog.write("等待结束后，Mac mini 已经能连上。")
            return true
        case .stillUnreachable:
            AppLog.write("等待结束，仍未连上 Mac mini，继续后面的步骤。")
            return !shouldStop(mine)
        }
    }

    private enum WakeWait {
        case reachable
        case stillUnreachable
        case cancelled
    }

    private func waitForMini(token mine: Int) -> WakeWait {
        let deadline = Date().addingTimeInterval(Timing.wakeWaitBudget)
        var lastResend = Date()
        while Date() < deadline {
            if shouldStop(mine) { return .cancelled }
            if !sleep(Timing.wakePingInterval, token: mine) { return .cancelled }
            if WakeOnLan.isMiniReachable() { return .reachable }
            if Date().timeIntervalSince(lastResend) >= 5 {
                let resent = WakeOnLan.sendMagicPackets()
                AppLog.write("再次发出唤醒信号。成功 \(resent.packetsSent)/\(resent.packetsAttempted)。")
                lastResend = Date()
            }
        }
        return .stillUnreachable
    }

    private func logWake(_ result: WakeSendResult) {
        AppLog.write(result.logLine)
        for error in result.errors {
            AppLog.write("唤醒发送失败：\(error)")
        }
    }

    /// Returns false when the wait was cut short.
    private func sleep(_ seconds: TimeInterval, token mine: Int) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if shouldStop(mine) { return false }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return true
    }

    private func report(_ text: String) {
        AppLog.write(text)
        let handler = onStatus
        if Thread.isMainThread {
            handler?(text)
        } else {
            DispatchQueue.main.async { handler?(text) }
        }
    }
}
