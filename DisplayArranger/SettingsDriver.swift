import AppKit
import ApplicationServices

/// Drives System Settings → Displays → Arrange with Accessibility.
///
/// Universal Control's other Mac is not a Core Graphics display, and the private
/// `com.apple.universalcontrol` write path is closed to ordinary apps. The Arrange
/// sheet is the supported way to move that tile. Labels are matched in Chinese and English.
/// A system update that renames those controls can break this.

final class SettingsSession {
    static let bundleID = "com.apple.systempreferences"
    var startedSettings = false
    var previousFront: NSRunningApplication?
    var savedMouse: CGPoint?
    var mouseMoved = false
    var runningApp: NSRunningApplication?
    var appElement: AXUIElement?
    var window: AXUIElement?
}

enum KeyboardLinkResult: String {
    case alreadyLinked
    case enabled
    case failed
}

final class SettingsDriver {
    private var coverWindows: [NSWindow] = []

    func begin(activate: Bool) -> SettingsSession? {
        let session = SettingsSession()
        session.savedMouse = CGEvent(source: nil)?.location
        let bundle = SettingsSession.bundleID
        let wasRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty
        session.startedSettings = !wasRunning
        session.previousFront = onMainSync { NSWorkspace.shared.frontmostApplication }

        guard let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") else {
            return nil
        }
        onMainSync {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = activate
            configuration.addsToRecentItems = false
            NSWorkspace.shared.open(url, configuration: configuration)
        }
        guard let running = waitForApp(bundle, timeout: 8) else {
            AppLog.write("系统设置没有出现")
            return nil
        }
        session.runningApp = running
        let app = AXUIElementCreateApplication(running.processIdentifier)
        AXUIElementSetMessagingTimeout(app, Float(5))
        session.appElement = app
        session.window = waitForWindow(app, timeout: 8)
        if session.window == nil {
            AppLog.write("系统设置的窗口还没出现")
        }
        // Always bring Settings forward. After a lid close, a parked or
        // inactive window often has no accessibility content, so the "+"
        // menu cannot be found.
        focus(session)
        Thread.sleep(forTimeInterval: 0.6)
        session.window = preferredWindow(of: app) ?? session.window
        return session
    }

    func finish(_ session: SettingsSession, closeSheet: Bool, restoreFocus: Bool) {
        hideCover()
        if closeSheet, let app = session.appElement {
            if !pressDone(in: app) {
                AppLog.write("没有点到「完成」，改按退出键")
                postEscape()
            }
            Thread.sleep(forTimeInterval: 0.45)
        }
        if closeSheet, session.startedSettings {
            quit(session)
        }
        guard restoreFocus else { return }
        if session.mouseMoved, let saved = session.savedMouse {
            CGWarpMouseCursorPosition(saved)
        }
        onMainSync {
            guard let previous = session.previousFront else { return }
            let bundle = previous.bundleIdentifier
            if bundle == SettingsSession.bundleID || bundle == Bundle.main.bundleIdentifier { return }
            previous.activate(options: [.activateAllWindows])
        }
    }

    func focus(_ session: SettingsSession) {
        onMainSync {
            session.runningApp?.activate(options: [.activateAllWindows])
        }
        if let window = session.window {
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
    }

    func findCanvas(in app: AXUIElement) -> AXUIElement? {
        if let view = find(in: app, where: { element in
            self.labels(of: element).contains(where: SettingsLabels.isArrangementCanvas)
        }) {
            return view
        }
        return findArrangeSheet(in: app)
    }

    func findArrangeButton(in app: AXUIElement) -> AXUIElement? {
        var fallback: AXUIElement?
        var button: AXUIElement?
        walk(app) { element in
            let names = self.labels(of: element)
            guard names.contains(where: SettingsLabels.isArrangeControl) else { return false }
            let role = self.role(of: element)
            if role == "AXButton" || role == "AXPopUpButton" || role == "AXMenuButton" {
                button = element
                return true
            }
            if role != "AXStaticText" && role != "AXTextArea" && fallback == nil {
                fallback = element
            }
            return false
        }
        return button ?? fallback
    }

    /// First step of automatic arrange: tick “连接键盘和鼠标至 Ping的Mac mini”
    /// in the Displays “+” menu, so Universal Control is actually connected.
    /// Never chooses the same computer under “镜像鼠标至”.
    func ensureKeyboardLinked(in app: AXUIElement, session: SettingsSession, timeout: TimeInterval = 10) -> KeyboardLinkResult {
        // The arrange sheet hides the "+" menu. Close it first, then inspect
        // the checkbox. If it is already ticked, or the Mac mini is already
        // visible on the page, go straight to arranging — never keep opening
        // and closing the menu.
        if findCanvas(in: resolvedRoot(session, app)) != nil || findCanvas(in: app) != nil {
            AppLog.write("先关掉排列页面，再检查连接菜单")
            if !pressDone(in: app) {
                postEscape()
            }
            Thread.sleep(forTimeInterval: 0.45)
        }

        reopenDisplays(session)
        focus(session)
        Thread.sleep(forTimeInterval: 0.5)
        session.window = preferredWindow(of: app) ?? session.window

        var menuOpens = 0
        let maxMenuOpens = 2
        let deadline = Date().addingTimeInterval(timeout)
        var loggedProcesses = false

        while Date() < deadline, menuOpens < maxMenuOpens {
            let roots = accessibilityRoots(including: app, logProcesses: !loggedProcesses)
            loggedProcesses = true
            guard let add = findAddDisplayControl(among: roots) else {
                AppLog.write("还没看到显示器页的「+」按钮")
                if peerVisible(session: session, app: app) {
                    AppLog.write("页面已经能看到 Mac mini，开始排列")
                    return .alreadyLinked
                }
                Thread.sleep(forTimeInterval: 0.45)
                continue
            }

            menuOpens += 1
            AppLog.write("第\(menuOpens)次点开「+」菜单")
            press(add)
            let item = waitForLinkPeerMenuItem(
                among: accessibilityRoots(including: app, logProcesses: false),
                near: add,
                timeout: 1.2
            )
            if let item {
                if isMenuItemChecked(item) {
                    AppLog.write("「连接键盘和鼠标至 Ping的Mac mini」已经勾选")
                    postEscape()
                    Thread.sleep(forTimeInterval: 0.2)
                    return .alreadyLinked
                }
                if press(item) {
                    AppLog.write("已勾选「连接键盘和鼠标至 Ping的Mac mini」")
                    waitForPeerAfterLinking(session: session, app: app)
                    return .enabled
                }
                AppLog.write("找到了菜单项，但没能勾上")
            } else {
                AppLog.write("「+」菜单已打开，但没有读到「连接键盘和鼠标至 Ping的Mac mini」")
            }
            postEscape()
            Thread.sleep(forTimeInterval: 0.3)

            if peerVisible(session: session, app: app) {
                AppLog.write("页面已经能看到 Mac mini，不再开关菜单，开始排列")
                return .alreadyLinked
            }
        }

        if peerVisible(session: session, app: app) {
            AppLog.write("页面已经能看到 Mac mini，开始排列")
            return .alreadyLinked
        }
        AppLog.write("没有完成「连接键盘和鼠标至 Ping的Mac mini」的检查")
        return .failed
    }

    @discardableResult
    func press(_ element: AXUIElement) -> Bool {
        AXUIElementPerformAction(element, "AXScrollToVisible" as CFString)
        if AXUIElementPerformAction(element, kAXPressAction as CFString) == .success {
            return true
        }
        let box = frame(of: element)
        guard box.width > 2, box.height > 2 else { return false }
        click(at: CGPoint(x: box.midX, y: box.midY))
        return true
    }

    func tiles(in root: AXUIElement) -> [NamedTile] {
        var found: [NamedTile] = []
        walk(root) { element in
            let role = self.role(of: element)
            guard role == "AXImage" || role == "AXButton" else { return false }
            let box = self.frame(of: element)
            guard TileMatching.isTileSize(box) else { return false }
            let text = self.labels(of: element).joined(separator: " ")
            if SettingsLabels.isArrangeControl(text) || SettingsLabels.isDoneControl(text) { return false }
            if text.count > 80 { return false }
            found.append(NamedTile(text: text, frame: box))
            return false
        }
        return found
    }

    func frame(of element: AXUIElement) -> CGRect {
        let origin = pointAttribute(element, kAXPositionAttribute) ?? .zero
        let size = sizeAttribute(element, kAXSizeAttribute) ?? .zero
        return CGRect(origin: origin, size: size)
    }

    func performDrag(_ drag: TileDrag, tileFrame: CGRect, session: SettingsSession, useCover: Bool) {
        onMainSync {
            session.runningApp?.activate(options: [.activateAllWindows])
        }
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            if session.runningApp?.isActive == true { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        if let window = session.window {
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
        Thread.sleep(forTimeInterval: 0.25)
        if useCover, let window = session.window {
            let windowFrame = frame(of: window)
            if windowFrame.width > 20 {
                let delta = CGPoint(x: drag.to.x - drag.from.x, y: drag.to.y - drag.from.y)
                let endTile = tileFrame.offsetBy(dx: delta.x, dy: delta.y)
                let hole = tileFrame.union(endTile).insetBy(dx: -18, dy: -18)
                showCover(over: windowFrame.insetBy(dx: -12, dy: -12), hole: hole)
            }
        }
        session.mouseMoved = true
        postDrag(from: drag.from, to: drag.to)
        if useCover { hideCover() }
        Thread.sleep(forTimeInterval: 0.45)
    }

    func debugDump(_ root: AXUIElement) -> String {
        var lines: [String] = []
        let start: [AXUIElement]
        if role(of: root) == "AXApplication" {
            start = windows(of: root) + [root]
        } else {
            start = [root]
        }
        for item in start {
            walk(item, limit: 2500) { element in
                guard lines.count < 160 else { return true }
                let role = self.role(of: element)
                let names = self.labels(of: element)
                let interesting = role == "AXWindow" || role == "AXSheet" || role == "AXButton"
                    || role == "AXPopUpButton" || role == "AXMenuButton" || role == "AXCheckBox"
                    || role == "AXImage" || role == "AXMenu" || role == "AXMenuItem"
                    || !names.isEmpty
                guard interesting else { return false }
                if (role == "AXMenuItem" || role == "AXMenuBarItem" || role == "AXMenuBar")
                    && !names.contains(where: SettingsLabels.isAddDisplayControl)
                    && !names.contains(where: SettingsLabels.isLinkKeyboardSection)
                    && !names.contains(where: SettingsLabels.isPeerComputer) {
                    return false
                }
                let box = self.frame(of: element)
                let title = names.joined(separator: " | ")
                lines.append("\(role) [\(Int(box.minX)),\(Int(box.minY)) \(Int(box.width))x\(Int(box.height))] \(title)")
                return false
            }
            if lines.count >= 160 { break }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Private

    private func pressDone(in app: AXUIElement) -> Bool {
        if let sheet = findArrangeSheet(in: app), let button = findDoneButton(in: sheet), press(button) {
            return true
        }
        if let button = findDoneButton(in: app), press(button) {
            return true
        }
        return false
    }

    private func findDoneButton(in root: AXUIElement) -> AXUIElement? {
        find(in: root) { element in
            let role = self.role(of: element)
            guard role == "AXButton" || role == "AXMenuButton" else { return false }
            return self.labels(of: element).contains(where: SettingsLabels.isDoneControl)
        }
    }

    private func findArrangeSheet(in app: AXUIElement) -> AXUIElement? {
        find(in: app) { element in
            guard self.role(of: element) == "AXSheet" else { return false }
            return self.subtreeHasArrangeMarker(element)
        }
    }

    private func subtreeHasArrangeMarker(_ root: AXUIElement) -> Bool {
        var found = false
        walk(root, limit: 400) { element in
            let names = self.labels(of: element)
            if names.contains(where: SettingsLabels.isArrangeSheetTitle)
                || names.contains(where: SettingsLabels.isArrangementCanvas)
                || names.contains(where: SettingsLabels.isDoneControl) {
                found = true
                return true
            }
            return false
        }
        return found
    }

    private func find(in root: AXUIElement, where match: (AXUIElement) -> Bool) -> AXUIElement? {
        var found: AXUIElement?
        walk(root) { element in
            if match(element) {
                found = element
                return true
            }
            return false
        }
        return found
    }

    private func walk(_ root: AXUIElement, limit: Int = 3500, _ visit: (AXUIElement) -> Bool) {
        var stack = [root]
        var seenHashes = Set<Int>()
        var seen = 0
        while let node = stack.popLast() {
            let token = Int(CFHash(node))
            if seenHashes.contains(token) { continue }
            seenHashes.insert(token)
            seen += 1
            if seen > limit { return }
            if visit(node) { return }
            let kids = childrenToWalk(of: node)
            if !kids.isEmpty { stack.append(contentsOf: kids) }
        }
    }

    /// Application elements often keep windows in AXWindows, not in AXChildren
    /// (children may be only the menu bar). Popup menus often live in
    /// AXShownChildren of the "+" button.
    private func childrenToWalk(of node: AXUIElement) -> [AXUIElement] {
        var kids = children(of: node)
        kids.append(contentsOf: extraChildren(of: node, attribute: "AXShownChildren"))
        kids.append(contentsOf: extraChildren(of: node, attribute: "AXVisibleChildren"))
        if role(of: node) == "AXApplication" {
            kids.append(contentsOf: windows(of: node))
        }
        return uniquedAX(kids)
    }

    private func extraChildren(of node: AXUIElement, attribute: String) -> [AXUIElement] {
        guard let raw = copyAttribute(node, attribute) else { return [] }
        return axElements(from: raw)
    }

    private func uniquedAX(_ items: [AXUIElement]) -> [AXUIElement] {
        var result: [AXUIElement] = []
        for item in items {
            if !result.contains(where: { CFEqual($0, item) }) {
                result.append(item)
            }
        }
        return result
    }

    private func parent(of element: AXUIElement) -> AXUIElement? {
        guard let raw = copyAttribute(element, kAXParentAttribute) else { return nil }
        guard CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    private func pressableAncestor(of element: AXUIElement) -> AXUIElement? {
        var current: AXUIElement? = element
        for _ in 0..<8 {
            guard let node = current else { return nil }
            let itemRole = role(of: node)
            if itemRole == "AXMenuItem" || itemRole == "AXCheckBox" || itemRole == "AXButton" {
                return node
            }
            current = parent(of: node)
        }
        return nil
    }

    private func reopenDisplays(_ session: SettingsSession) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") else {
            return
        }
        onMainSync {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            configuration.addsToRecentItems = false
            NSWorkspace.shared.open(url, configuration: configuration)
        }
        if let running = session.runningApp {
            let app = AXUIElementCreateApplication(running.processIdentifier)
            session.appElement = app
            session.window = waitForWindow(app, timeout: 3) ?? session.window
        }
    }

    private func resolvedRoot(_ session: SettingsSession, _ app: AXUIElement) -> AXUIElement {
        session.window ?? preferredWindow(of: app) ?? app
    }

    private func accessibilityRoots(including app: AXUIElement, logProcesses: Bool = false) -> [AXUIElement] {
        var roots = [app]
        var seen = Set<pid_t>()
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: SettingsSession.bundleID).first {
            seen.insert(running.processIdentifier)
        }
        for running in NSWorkspace.shared.runningApplications {
            let bid = running.bundleIdentifier ?? ""
            let name = running.localizedName ?? ""
            let match = bid.contains("Displays-Settings")
                || bid.contains("PreferenceDisplays")
                || bid.hasSuffix("DisplaysSettings")
                || name == "Displays"
            guard match, seen.insert(running.processIdentifier).inserted else { continue }
            let element = AXUIElementCreateApplication(running.processIdentifier)
            AXUIElementSetMessagingTimeout(element, Float(5))
            roots.append(element)
            if logProcesses {
                AppLog.write("另外检查进程：\(bid.isEmpty ? name : bid)")
            }
        }
        return roots
    }

    private func peerVisible(session: SettingsSession, app: AXUIElement) -> Bool {
        if pageShowsPeerDisplay(in: resolvedRoot(session, app)) || pageShowsPeerDisplay(in: app) {
            return true
        }
        for root in accessibilityRoots(including: app, logProcesses: false) {
            if pageShowsPeerDisplay(in: root) { return true }
        }
        return false
    }

    private func findAddDisplayControl(among roots: [AXUIElement]) -> AXUIElement? {
        for root in roots {
            if let found = findAddDisplayControl(in: root) { return found }
            for window in windows(of: root) {
                if let found = findAddDisplayControl(in: window) { return found }
            }
        }
        return nil
    }

    private func waitForLinkPeerMenuItem(among roots: [AXUIElement], near add: AXUIElement, timeout: TimeInterval) -> AXUIElement? {
        let end = Date().addingTimeInterval(timeout)
        var last: AXUIElement?
        while Date() < end {
            last = findLinkPeerMenuItem(among: roots, near: add)
            if last != nil { return last }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return last
    }

    private func findLinkPeerMenuItem(among roots: [AXUIElement], near add: AXUIElement? = nil) -> AXUIElement? {
        var search: [AXUIElement] = []
        if let add { search.append(add) }
        for root in roots {
            walk(root, limit: 800) { element in
                if self.role(of: element) == "AXMenu" {
                    search.append(element)
                }
                return false
            }
            search.append(root)
        }
        for item in search {
            if let found = findLinkPeerMenuItem(in: item, near: add) { return found }
        }
        return nil
    }

    private func waitForPeerAfterLinking(session: SettingsSession, app: AXUIElement) {
        let end = Date().addingTimeInterval(8)
        while Date() < end {
            session.window = preferredWindow(of: app) ?? session.window
            if pageShowsPeerDisplay(in: resolvedRoot(session, app)) || pageShowsPeerDisplay(in: app) {
                AppLog.write("勾选后已看到 Mac mini 的屏幕")
                return
            }
            Thread.sleep(forTimeInterval: 0.4)
        }
        AppLog.write("勾选后还没看到 Mac mini 的屏幕，将继续尝试排列")
    }

    private func park(_ window: AXUIElement) {
        let main = CGDisplayBounds(CGMainDisplayID())
        var spot = CGPoint(x: main.minX + 48, y: main.minY + 32)
        guard let value = AXValueCreate(.cgPoint, &spot) else { return }
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
    }

    private func quit(_ session: SettingsSession) {
        onMainSync { session.runningApp?.terminate() }
        Thread.sleep(forTimeInterval: 0.8)
        let still = NSRunningApplication.runningApplications(withBundleIdentifier: SettingsSession.bundleID)
        guard session.startedSettings, !still.isEmpty else { return }
        AppLog.write("系统设置没有自己关掉，现在强制结束它")
        still.forEach { $0.forceTerminate() }
    }

    private func waitForApp(_ bundle: String, timeout: TimeInterval) -> NSRunningApplication? {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first {
                return app
            }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return nil
    }

    private func waitForWindow(_ app: AXUIElement, timeout: TimeInterval) -> AXUIElement? {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if let window = preferredWindow(of: app) { return window }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return nil
    }

    private func preferredWindow(of app: AXUIElement) -> AXUIElement? {
        let all = windows(of: app)
        for window in all {
            let text = labels(of: window).joined(separator: " ")
            if text.contains("显示器") || text.localizedCaseInsensitiveContains("display") {
                return window
            }
        }
        return all.first
    }

    private func postDrag(from start: CGPoint, to end: CGPoint) {
        let source = CGEventSource(stateID: .hidSystemState)
        func post(_ type: CGEventType, _ point: CGPoint) {
            CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }
        CGWarpMouseCursorPosition(start)
        post(.mouseMoved, start)
        Thread.sleep(forTimeInterval: 0.15)
        post(.leftMouseDown, start)
        Thread.sleep(forTimeInterval: 0.16)
        let steps = 24
        for index in 1...steps {
            let t = CGFloat(index) / CGFloat(steps)
            post(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
            Thread.sleep(forTimeInterval: 0.02)
        }
        Thread.sleep(forTimeInterval: 0.2)
        post(.leftMouseUp, end)
    }

    private func click(at point: CGPoint) {
        let source = CGEventSource(stateID: .hidSystemState)
        func post(_ type: CGEventType) {
            CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }
        post(.mouseMoved)
        post(.leftMouseDown)
        post(.leftMouseUp)
    }

    private func postEscape() {
        let source = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false)
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    private func showCover(over frame: CGRect, hole: CGRect) {
        let parts = coverRects(frame, hole: hole)
        onMainSync {
            self.hideCoverOnMain()
            guard !parts.isEmpty else { return }
            let largest = parts.max { $0.width * $0.height < $1.width * $1.height }
            var windows: [NSWindow] = []
            for part in parts {
                let cocoa = self.cocoaRect(fromAX: part)
                let window = NSWindow(contentRect: cocoa, styleMask: .borderless, backing: .buffered, defer: false)
                window.level = .screenSaver
                window.ignoresMouseEvents = true
                window.hasShadow = false
                window.isOpaque = false
                window.backgroundColor = .clear
                window.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
                let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: cocoa.size))
                effect.material = .hudWindow
                effect.blendingMode = .behindWindow
                effect.state = .active
                effect.autoresizingMask = [.width, .height]
                window.contentView = effect
                if let largest, part == largest, part.height > 70, part.width > 80 {
                    let text = NSTextField(wrappingLabelWithString: "\(Copy.coverTitle)\n\(Copy.coverDetail)")
                    text.alignment = .center
                    text.font = .systemFont(ofSize: 14, weight: .medium)
                    text.frame = NSRect(x: 12, y: cocoa.height / 2 - 28, width: cocoa.width - 24, height: 56)
                    effect.addSubview(text)
                }
                window.orderFrontRegardless()
                windows.append(window)
            }
            self.coverWindows = windows
        }
    }

    private func hideCover() {
        onMainSync { self.hideCoverOnMain() }
    }

    private func hideCoverOnMain() {
        coverWindows.forEach { $0.orderOut(nil) }
        coverWindows.removeAll()
    }

    private func coverRects(_ frame: CGRect, hole: CGRect) -> [CGRect] {
        let hole = hole.intersection(frame)
        if hole.isNull || hole.isEmpty { return [frame] }
        var parts: [CGRect] = []
        if hole.minY > frame.minY {
            parts.append(CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: hole.minY - frame.minY))
        }
        if hole.maxY < frame.maxY {
            parts.append(CGRect(x: frame.minX, y: hole.maxY, width: frame.width, height: frame.maxY - hole.maxY))
        }
        if hole.minX > frame.minX {
            parts.append(CGRect(x: frame.minX, y: hole.minY, width: hole.minX - frame.minX, height: hole.height))
        }
        if hole.maxX < frame.maxX {
            parts.append(CGRect(x: hole.maxX, y: hole.minY, width: frame.maxX - hole.maxX, height: hole.height))
        }
        return parts.filter { $0.width > 1 && $0.height > 1 }
    }

    private func cocoaRect(fromAX rect: CGRect) -> NSRect {
        let height = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }

    @discardableResult
    private func onMainSync<T>(_ work: () -> T) -> T {
        if Thread.isMainThread {
            return work()
        }
        return DispatchQueue.main.sync(execute: work)
    }

    private func pageShowsPeerDisplay(in app: AXUIElement) -> Bool {
        let root = preferredWindow(of: app) ?? app
        var found = false
        walk(root) { element in
            let role = self.role(of: element)
            if role == "AXMenu" || role == "AXMenuItem" { return false }
            if self.labels(of: element).contains(where: SettingsLabels.isPeerComputer) {
                found = true
                return true
            }
            return false
        }
        return found
    }

    private func findAddDisplayControl(in app: AXUIElement) -> AXUIElement? {
        let root = preferredWindow(of: app) ?? app
        var labeled: [(element: AXUIElement, frame: CGRect)] = []
        var unlabeledButtons: [(element: AXUIElement, frame: CGRect)] = []
        walk(root) { element in
            let role = self.role(of: element)
            guard role == "AXButton" || role == "AXPopUpButton" || role == "AXMenuButton" else { return false }
            let box = self.frame(of: element)
            guard box.width > 4, box.height > 4, box.width < 160, box.height < 80 else { return false }
            let names = self.labels(of: element)
            if names.contains(where: SettingsLabels.isAddDisplayControl) {
                labeled.append((element, box))
            } else if names.isEmpty || names.allSatisfy({ $0.count <= 2 }) {
                unlabeledButtons.append((element, box))
            }
            return false
        }
        if let window = preferredWindow(of: app) {
            let wf = self.frame(of: window)
            let header = wf.minY + wf.height * 0.6
            let pool = labeled.filter { $0.frame.minY < header }
            if let pick = (pool.isEmpty ? labeled : pool).max(by: { $0.frame.minX < $1.frame.minX }) {
                return pick.element
            }
            // Fallback: a small button just to the right of the display thumbnails.
            if let rightTile = rightmostDisplayTile(in: root) {
                let beside = unlabeledButtons.filter { button in
                    button.frame.minX >= rightTile.maxX - 8
                        && button.frame.minY < rightTile.maxY + 24
                        && button.frame.maxY > rightTile.minY - 24
                        && button.frame.width <= 44
                }.sorted { $0.frame.minX < $1.frame.minX }
                if let first = beside.first {
                    return first.element
                }
            }
        }
        return labeled.first?.element
    }

    private func rightmostDisplayTile(in root: AXUIElement) -> CGRect? {
        var tiles: [CGRect] = []
        walk(root) { element in
            let role = self.role(of: element)
            guard role == "AXImage" || role == "AXButton" || role == "AXStaticText" else { return false }
            let names = self.labels(of: element).joined(separator: " ")
            let looksLikeDisplay = SettingsLabels.isPeerComputer(names)
                || TileClassifier.role(for: names) == .bottom
                || names.contains("内建")
                || names.lowercased().contains("macbook")
            guard looksLikeDisplay else { return false }
            let box = self.frame(of: element)
            if box.width >= 40, box.height >= 24 {
                tiles.append(box)
            }
            return false
        }
        return tiles.max(by: { $0.maxX < $1.maxX })
    }

    private func findLinkPeerMenuItem(in app: AXUIElement, near add: AXUIElement? = nil) -> AXUIElement? {
        var rows: [(element: AXUIElement, text: String, index: Int, isItem: Bool)] = []
        var index = 0
        let addFrame = add.map { frame(of: $0) }
        walk(app) { element in
            let role = self.role(of: element)
            var text = self.labels(of: element).joined(separator: " ")
            if text.isEmpty { return false }
            let compactButton: Bool
            if role == "AXButton", let addFrame {
                let box = self.frame(of: element)
                compactButton = box.height > 4 && box.height < 44 && box.width < 480
                    && box.minY >= addFrame.minY - 12
                    && box.maxX > addFrame.minX - 240
                    && box.minX < addFrame.maxX + 420
            } else {
                compactButton = false
            }
            let looksLikeItem = role == "AXMenuItem" || role == "AXCheckBox" || compactButton
            let pressable = looksLikeItem ? element : self.pressableAncestor(of: element)
            let isItem = looksLikeItem || pressable != nil
            let target = pressable ?? element
            if role == "AXMenuItem" || role == "AXCheckBox" || role == "AXStaticText" || compactButton
                || SettingsLabels.isLinkKeyboardSection(text)
                || SettingsLabels.isMirrorSection(text)
                || SettingsLabels.isPeerComputer(text) {
                rows.append((target, text, index, isItem && (SettingsLabels.isPeerComputer(text) || looksLikeItem)))
                index += 1
            }
            return false
        }

        if rows.contains(where: { SettingsLabels.isLinkKeyboardSection($0.text) || SettingsLabels.isPeerComputer($0.text) }) {
            let preview = rows.map(\.text).prefix(16).joined(separator: " / ")
            AppLog.write("「+」菜单里看到：\(preview)")
        }

        let linkAt = rows.first(where: { SettingsLabels.isLinkKeyboardSection($0.text) })?.index
        let mirrorAt = rows.first(where: { SettingsLabels.isMirrorSection($0.text) })?.index
        let peers = rows.filter { $0.isItem && SettingsLabels.isPeerComputer($0.text) }
        let chosen = peers.filter { row in
            if let linkAt, row.index < linkAt { return false }
            if let mirrorAt, row.index >= mirrorAt { return false }
            return true
        }
        if let pick = chosen.first {
            AppLog.write("将勾选菜单项：\(pick.text)")
            return pick.element
        }
        if linkAt == nil, let pick = peers.first, mirrorAt == nil || pick.index < (mirrorAt ?? Int.max) {
            AppLog.write("未看到分组标题，改用菜单里第一台电脑：\(pick.text)")
            return pick.element
        }
        return nil
    }

    private func isMenuItemChecked(_ element: AXUIElement) -> Bool {
        if let mark = copyAttribute(element, kAXMenuItemMarkCharAttribute) as? String {
            let trimmed = mark.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return true }
        }
        if let number = copyAttribute(element, kAXValueAttribute) as? NSNumber {
            return number.intValue != 0
        }
        if let text = copyAttribute(element, kAXValueAttribute) as? String {
            let folded = text.lowercased()
            if text.contains("✓") || text.contains("✔") || folded == "1" || folded == "on" {
                return true
            }
        }
        let joined = labels(of: element).joined(separator: " ")
        if joined.contains("✓") || joined.contains("已选择") || joined.contains("已勾选") { return true }
        let lowered = joined.lowercased()
        return lowered.contains("checked") || lowered.contains("selected")
    }

    private func copyAttribute(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private func children(of element: AXUIElement) -> [AXUIElement] {
        guard let raw = copyAttribute(element, kAXChildrenAttribute) else { return [] }
        return axElements(from: raw)
    }

    private func windows(of app: AXUIElement) -> [AXUIElement] {
        guard let raw = copyAttribute(app, kAXWindowsAttribute) else { return [] }
        return axElements(from: raw)
    }

    private func axElements(from raw: CFTypeRef) -> [AXUIElement] {
        guard CFGetTypeID(raw) == CFArrayGetTypeID() else { return [] }
        let array = raw as! [AnyObject]
        return array.compactMap { item in
            guard CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
            return (item as! AXUIElement)
        }
    }

    private func role(of element: AXUIElement) -> String {
        (copyAttribute(element, kAXRoleAttribute) as? String) ?? ""
    }

    private func labels(of element: AXUIElement) -> [String] {
        let keys = [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute, kAXIdentifierAttribute]
        var seen: [String] = []
        for key in keys {
            guard let text = copyAttribute(element, key) as? String else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !seen.contains(trimmed) { seen.append(trimmed) }
        }
        return seen
    }

    private func pointAttribute(_ element: AXUIElement, _ key: String) -> CGPoint? {
        guard let raw = copyAttribute(element, key), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(raw as! AXValue, .cgPoint, &point) else { return nil }
        return point
    }

    private func sizeAttribute(_ element: AXUIElement, _ key: String) -> CGSize? {
        guard let raw = copyAttribute(element, key), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(raw as! AXValue, .cgSize, &size) else { return nil }
        return size
    }
}
