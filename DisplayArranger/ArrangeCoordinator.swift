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
    private var linkBudget = LinkAttemptBudget()
    private var activeMode: Mode?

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
        let exhausted = linkBudget.gaveUp
        if exhausted {
            linkBudget.closeRetryWindow()
        }
        lock.unlock()
        if skip {
            AppLog.write("这次解锁不重复排列")
            return
        }
        if exhausted {
            AppLog.write("这次已经勾选过 3 次都没成功，解锁后不再继续尝试，直到再点一下图标或重新打开这个工具。")
            return
        }
        enqueue(.automatic)
    }

    func arrangeNow() {
        lock.lock()
        userArranging = false
        linkBudget.beginUserSession()
        lock.unlock()
        enqueue(.automatic)
    }

    func openArrangePage() {
        lock.lock()
        userArranging = true
        linkBudget.beginUserSession()
        lock.unlock()
        DispatchQueue.main.async {
            GuideWindowController.shared.close()
        }
        enqueue(.manual)
    }

    func wakeMini() {
        lock.lock()
        let alreadyWaking = busy && activeMode == .wakeOnly
        lock.unlock()
        if alreadyWaking {
            report(Copy.lightingInProgress)
            return
        }
        enqueue(.wakeOnly)
    }

    func noteLocked() {
        lock.lock()
        userArranging = false
        lastSuccess = .distantPast
        stop = true
        linkBudget.openRetryWindow(duration: Timing.peerRetryWindow)
        lock.unlock()
        setPendingArrange(true)
        AppLog.write("屏幕已锁，停下正在做的排列")
    }

    func noteGoingToSleep() {
        lock.lock()
        userArranging = false
        lastSuccess = .distantPast
        stop = true
        linkBudget.openRetryWindow(duration: Timing.peerRetryWindow)
        lock.unlock()
        setPendingArrange(true)
        AppLog.write("电脑即将睡眠，记下醒来后要再排列")
    }

    func noteUnlocked() {
        lock.lock()
        userArranging = false
        linkBudget.openRetryWindow(duration: Timing.peerRetryWindow)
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
        return linkBudget.shouldRetryAfterScreenChange()
    }

    private func enqueue(_ mode: Mode) {
        lock.lock()
        token += 1
        let mine = token
        stop = false
        busy = true
        activeMode = mode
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
        switch attemptKeyboardLink(in: app, session: session, token: mine) {
        case .cancelled:
            return false
        case .exhausted:
            AppLog.write("这次已经勾选过 3 次都没成功，打开排列页面时不再勾选。")
        case .finished(let link):
            if link == .enabled {
                if !sleep(2.0, token: mine) { return false }
            }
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
        lock.lock()
        let canLink = linkBudget.hasRemainingRounds
        let alreadyGaveUp = linkBudget.gaveUp
        let alreadyLinkedOk = linkBudget.succeeded
        lock.unlock()
        if alreadyGaveUp {
            report(Copy.linkAttemptsExhausted)
            return true
        }
        var link: KeyboardLinkResult = alreadyLinkedOk ? .alreadyLinked : .failed
        if canLink {
            report(Copy.linkingPeer)
            var linkTimeout: TimeInterval = 10
            linkLoop: while true {
                switch attemptKeyboardLink(in: app, session: session, token: mine, timeout: linkTimeout) {
                case .cancelled:
                    return false
                case .exhausted:
                    report(Copy.linkAttemptsExhausted)
                    return true
                case .finished(let result):
                    if result != .failed {
                        link = result
                        break linkLoop
                    }
                    lock.lock()
                    let canRetry = linkBudget.hasRemainingRounds
                    lock.unlock()
                    if !canRetry {
                        report(Copy.linkAttemptsExhausted)
                        return true
                    }
                    if shouldStop(mine) { return false }
                    if SessionLock.isLocked() {
                        report(Copy.stillLocked)
                        return true
                    }
                    if !sleep(Timing.pollInterval, token: mine) { return false }
                    report(Copy.linkingPeer)
                    linkTimeout = 12
                }
            }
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
        linkBudget.closeRetryWindow()
        lock.unlock()
        setPendingArrange(false)
    }

    private var pendingArrange: Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.pendingUnlockArrange)
    }

    private func setPendingArrange(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: DefaultsKey.pendingUnlockArrange)
    }

    private enum LinkRound {
        case cancelled
        case exhausted
        case finished(KeyboardLinkResult)
    }

    /// One round is one call to `ensureKeyboardLinked`. Inner menu opens inside
    /// that call do not count as extra rounds.
    private func attemptKeyboardLink(
        in app: AXUIElement,
        session: SettingsSession,
        token mine: Int,
        timeout: TimeInterval = 10
    ) -> LinkRound {
        lock.lock()
        if stop || token != mine {
            lock.unlock()
            return .cancelled
        }
        let started = linkBudget.startRound()
        let used = linkBudget.roundsUsed
        lock.unlock()
        guard started else { return .exhausted }
        AppLog.write("开始第 \(used)/\(LinkAttemptBudget.maxRounds) 次勾选「连接键盘和鼠标」。")
        let link = driver.ensureKeyboardLinked(in: app, session: session, timeout: timeout)
        AppLog.write("连接键盘和鼠标：\(link.rawValue)")
        lock.lock()
        if token != mine {
            lock.unlock()
            return .cancelled
        }
        if link == .failed {
            linkBudget.recordFailure()
            if linkBudget.gaveUp {
                AppLog.write("已经勾选 3 次都没有成功，这次先停在这里。下次请再点一下图标，或重新打开这个工具。")
            }
        } else {
            linkBudget.recordSuccess()
        }
        lock.unlock()
        return .finished(link)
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
            AppLog.write("Mac mini 已经能连上，发出唤醒信号后去点亮屏幕。")
            report(Copy.alreadyAwakeLighting)
            return lightMiniScreen(token: mine)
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
            report(Copy.wokeAndLighting)
            return lightMiniScreen(token: mine)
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
            AppLog.write("Mac mini 已经能连上，发出唤醒信号后去点亮屏幕。")
            report(Copy.alreadyAwakeLighting)
            guard lightMiniScreen(token: mine) else { return false }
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
            report(Copy.wokeAndLighting)
            guard lightMiniScreen(token: mine) else { return false }
            return !shouldStop(mine)
        case .stillUnreachable:
            AppLog.write("等待结束，仍未连上 Mac mini，继续后面的步骤。")
            return !shouldStop(mine)
        }
    }

    /// Ask the Mini helper to turn the panel on. A miss does not stop arranging.
    /// Returns false only when a newer click cancelled this attempt.
    private func lightMiniScreen(token mine: Int) -> Bool {
        let result = ScreenLight.request { shouldStop(mine) }
        switch result {
        case .acknowledged:
            report(Copy.lightSucceeded)
            AppLog.write("Mac mini 已收到点亮屏幕的请求。")
            return true
        case .noResponse:
            report(Copy.lightFailed)
            AppLog.write("点亮请求没有得到回应，继续后面的步骤。")
            return true
        case .noRoute:
            report(Copy.lightFailed)
            AppLog.write("没有找到家里的网络接口，点亮请求没有发出，继续后面的步骤。")
            return true
        case .cancelled:
            AppLog.write("点亮被新的一次操作打断。")
            return false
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
