import Foundation

enum DefaultsKey {
    static let didShowClickHelp = "didShowClickHelp"
    static let autoArrange = "autoArrangeEnabled"
    static let loginItemUserDisabled = "loginItemUserDisabled"
    static let didApplyDefaultLoginItem = "didApplyDefaultLoginItem"
    static let pendingUnlockArrange = "pendingUnlockArrange"
}

enum Timing {
    static let unlockSettle: TimeInterval = 3
    static let wakeRecheck: TimeInterval = 8
    static let reconnectBudget: TimeInterval = 60
    static let pollInterval: TimeInterval = 4
    static let successEchoCooldown: TimeInterval = 20
    /// After an unlock, keep retrying if Universal Control shows up later.
    static let peerRetryWindow: TimeInterval = 180
    /// Do not keep postponing the first attempt forever if screens keep changing.
    static let unlockCoalesceCap: TimeInterval = 20
    /// How long to wait for Mac mini to appear after a wake signal, if it is not already reachable.
    static let wakeWaitBudget: TimeInterval = 25
    /// Pause between reachability checks while waiting for the mini to wake.
    static let wakePingInterval: TimeInterval = 1.5
}

enum Copy {
    static let appName = "显示器排列"

    static let menuTip = "点一下或连点两下，都会先试着唤醒 Mac mini，再检查是否已连接，然后自动排列。右键可以手动唤醒，或看更多选项。"
    static let menuTipNeedsPermission = "还不能自动排列。点一下查看怎么允许。"

    static let ready = "解锁后会自动排列。"
    static let autoOff = "解锁后不会自动排列。需要时，点一下图标，或在图标上点右键，选「现在排列」。"
    static let needPermission = "还不能排列，请先允许辅助功能。"
    static let linkingPeer = "正在连接键盘和鼠标到 Mac mini…"
    static let waitingForPeer = "正在等另一台电脑连上…"
    static let arranging = "正在排列屏幕…"
    static let openingPage = "正在打开排列页面…"
    static let arrangePageOpened = "排列页面已打开，可以自己拖动。"
    static let arrangeButtonMissingManual = "已打开「显示器」。还没看到「排列...」。请确认另一台电脑已解锁并靠近，再点一次图标。"
    static let alreadyCorrect = "位置本来就是对的。"
    static let placed = "已经排好：大屏幕在上，小屏幕在下，并且左右居中。"
    static let dragFailed = "没有自动排好。请点菜单栏图标，自己拖一下。"
    static let peerNotFound = "没有看到 Mac mini 的屏幕。请确认它已开机、已解锁，两台电脑靠近，并且「显示器」里已勾选「连接键盘和鼠标至 Ping的Mac mini」。"
    static let linkAttemptsExhausted = "没有连上 Mac mini，这次先停在这里。需要时再点一下图标试试。"
    static let tilesMissing = "打开了排列页面，但没有看到两块屏幕。"
    static let settingsDidNotOpen = "没有打开「系统设置」。请再点一次试试。"
    static let stillLocked = "屏幕还锁着，这次先不排列。"
    static let loginOn = "已打开开机自动启动。"
    static let loginOff = "已关闭开机自动启动。"
    static let loginFailed = "开机启动没有改成功。请先把应用放进「应用程序」，再试一次。"
    static let loginNeedsApproval = "开机启动还要你允许一下。请点「去允许开机自动启动」。"
    static let permissionGranted = "已经允许。之后解锁这台电脑，会自动排列屏幕。"

    static let wakeMini = "唤醒 Mac mini"
    static let wakingMini = "正在唤醒 Mac mini…"
    static let wakeSent = "已经发出唤醒信号。"
    static let wakeSucceeded = "Mac mini 已经醒了。"
    static let alreadyAwakeLighting = "Mac mini 已经是醒着的，正在点亮屏幕。"
    static let wokeAndLighting = "Mac mini 已经醒了，正在点亮屏幕。"
    static let lightingInProgress = LightFeedback.inProgress
    static let lightSucceeded = LightFeedback.succeeded
    static let lightFailed = LightFeedback.failed
    static let wakeNotSent = "没有发出唤醒信号。请确认这台电脑已经连上家里的网络。"

    static let openArrange = "打开排列页面"
    static let arrangeNow = "现在排列"
    static let autoArrange = "解锁后自动排列"
    static let loginItem = "开机自动启动"
    static let loginItemApprove = "去允许开机自动启动"
    static let allowAccessibility = "去允许辅助功能"
    static let accessibilityOn = "辅助功能：已允许"
    static let howToUse = "怎么使用"
    static let quit = "退出"

    static let guidePermissionTitle = "需要你允许一件事"
    static let guideWelcomeTitle = "图标在屏幕最上方"
    static let openAccessibilitySettings = "打开辅助功能设置"
    static let iAllowedIt = "我已经打开了"
    static let later = "稍后"
    static let gotIt = "知道了"
    static let permissionStillMissing = "系统还没有允许。请在「设备控制和数据访问」或「辅助功能」里打开「显示器排列」的开关。如果开关看起来已经开着，请先关掉再打开；还不行的话，用列表下面的减号删掉它，再重新打开开关。"

    static let coverTitle = "正在排列屏幕…"
    static let coverDetail = "请稍等，鼠标会自己动一下"

    static let permissionBody = """
    这个小工具会在你解锁电脑之后，自动把两块屏幕排好。

    上面是 Ping 的 Mac mini（Redmi 大屏幕）。
    下面是这台 MacBook Air 自己的屏幕，并且左右居中对齐。

    它要替你打开「系统设置」并拖动屏幕，所以需要「辅助功能」权限。辅助功能就是允许这个小工具帮你点按钮。

    请这样做：
    1. 点「打开辅助功能设置」。
    2. 在「设备控制和数据访问」或「辅助功能」列表里找到「显示器排列」，把开关打开。如果名字是 DisplayArranger，也是它。
    3. 回到这个窗口，点「我已经打开了」。

    以后怎么用：
    点一下或连点两下菜单栏图标，都会先试着唤醒 Mac mini，再检查是否已勾选「连接键盘和鼠标至 Ping的Mac mini」，再自动排一次。
    在图标上点右键，可以唤醒 Mac mini、打开排列页面自己拖、马上自动排一次、开关开机启动，或者退出。

    图标在屏幕最上方：两块白色的小屏幕叠在一起，上面那块更宽。浅色菜单栏上能看到一圈深色边。
    """

    static let welcomeBody = """
    「显示器排列」已经在菜单栏里了。图标在屏幕最上方：两块白色的小屏幕叠在一起，上面那块更宽。

    点一下或连点两下图标：先试着唤醒 Mac mini，再检查是否已勾选「连接键盘和鼠标至 Ping的Mac mini」，再自动排好。

    在图标上点右键：
    · 打开排列页面：先试着唤醒并连上另一台电脑，再打开页面给你自己拖
    · 现在排列：先试着唤醒，再马上自动排好
    · 唤醒 Mac mini：发出唤醒信号。醒着的时候，或刚被叫醒之后，还会请它把屏幕点亮。
    · 解锁后自动排列：解锁之后自己排
    · 开机自动启动
    · 退出

    自动排好的样子：Mac mini 的大屏幕在上面，这台 Air 的小屏幕在下面，左右完全居中。
    """

    static func tilesNotMatched(_ names: [String]) -> String {
        "没有对上两块屏幕。这次看到：\(names.joined(separator: "、"))。"
    }
}
