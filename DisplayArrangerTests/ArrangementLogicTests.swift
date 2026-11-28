import CoreGraphics
import XCTest

final class ArrangementLogicTests: XCTestCase {
    func testDeskNames() {
        XCTAssertEqual(TileClassifier.role(for: "Ping的Mac mini"), .top)
        XCTAssertEqual(TileClassifier.role(for: "Redmi 27 NU"), .top)
        XCTAssertEqual(TileClassifier.role(for: "Zhangjp的MacBook Air"), .bottom)
        XCTAssertEqual(TileClassifier.role(for: "内建显示器"), .bottom)
        XCTAssertEqual(TileClassifier.role(for: "Built-in Display"), .bottom)
        XCTAssertEqual(TileClassifier.role(for: "内建视网膜显示器"), .bottom)
        XCTAssertNil(TileClassifier.role(for: "helping hands"))
    }

    func testArrangeButtonLabels() {
        XCTAssertTrue(SettingsLabels.isArrangeControl("排列..."))
        XCTAssertTrue(SettingsLabels.isArrangeControl("排列…"))
        XCTAssertTrue(SettingsLabels.isArrangeControl("排列"))
        XCTAssertTrue(SettingsLabels.isArrangeControl("Arrange..."))
        XCTAssertTrue(SettingsLabels.isArrangeControl("Arrange…"))
        XCTAssertFalse(SettingsLabels.isArrangeControl("排列显示器"))
        XCTAssertFalse(SettingsLabels.isArrangeControl("拖移显示器以排列其位置。按住 Option 键可以镜像。"))
        XCTAssertTrue(SettingsLabels.isArrangeSheetTitle("排列显示器"))
        XCTAssertTrue(SettingsLabels.isArrangeSheetTitle("Arrange Displays"))
        XCTAssertTrue(SettingsLabels.isDoneControl("完成"))
        XCTAssertTrue(SettingsLabels.isDoneControl("Done"))
        XCTAssertFalse(SettingsLabels.isDoneControl("完成排列显示器"))
        XCTAssertTrue(SettingsLabels.isArrangementCanvas("Arrangement View"))
        XCTAssertTrue(SettingsLabels.isArrangementCanvas("排列视图"))
        XCTAssertTrue(SettingsLabels.isAddDisplayControl("+"))
        XCTAssertTrue(SettingsLabels.isAddDisplayControl("添加显示器"))
        XCTAssertTrue(SettingsLabels.isLinkKeyboardSection("连接键盘和鼠标至"))
        XCTAssertTrue(SettingsLabels.isLinkKeyboardSection("Link Keyboard and Mouse to"))
        XCTAssertFalse(SettingsLabels.isLinkKeyboardSection("镜像鼠标至"))
        XCTAssertTrue(SettingsLabels.isMirrorSection("镜像鼠标至"))
        XCTAssertTrue(SettingsLabels.isMirrorSection("镜像显示器至"))
        XCTAssertTrue(SettingsLabels.isMirrorSection("镜像或扩展至"))
        XCTAssertFalse(SettingsLabels.isMirrorSection("连接键盘和鼠标至"))
        XCTAssertTrue(SettingsLabels.isPeerComputer("Ping的Mac mini"))
        XCTAssertTrue(SettingsLabels.isPeerComputer("Redmi 27 NU"))
        XCTAssertFalse(SettingsLabels.isPeerComputer("张吉平的iPad"))
        XCTAssertFalse(SettingsLabels.isPeerComputer("Zhangjp的MacBook Air"))
    }

    func testNamedPairIgnoresExtraTile() {
        let redmi = NamedTile(text: "Redmi 27 NU", frame: CGRect(x: 0, y: 0, width: 200, height: 110))
        let builtIn = NamedTile(text: "内建显示器", frame: CGRect(x: 40, y: 140, width: 120, height: 75))
        let extra = NamedTile(text: "音箱", frame: CGRect(x: 260, y: 0, width: 90, height: 60))
        let pair = TileMatching.selectPair(from: [builtIn, extra, redmi])
        XCTAssertEqual(pair?.top.text, "Redmi 27 NU")
        XCTAssertEqual(pair?.bottom.text, "内建显示器")
    }

    func testComputerNames() {
        let mini = NamedTile(text: "Ping的Mac mini", frame: CGRect(x: 0, y: 0, width: 220, height: 120))
        let air = NamedTile(text: "Zhangjp的MacBook Air", frame: CGRect(x: 30, y: 140, width: 130, height: 80))
        let pair = TileMatching.selectPair(from: [air, mini])
        XCTAssertEqual(pair?.top.text, "Ping的Mac mini")
        XCTAssertEqual(pair?.bottom.text, "Zhangjp的MacBook Air")
    }

    func testUnknownCompanionOfBuiltInBecomesTop() {
        let builtIn = NamedTile(text: "内建显示器", frame: CGRect(x: 20, y: 80, width: 120, height: 70))
        let other = NamedTile(text: "客厅", frame: CGRect(x: 0, y: 0, width: 200, height: 110))
        let pair = TileMatching.selectPair(from: [builtIn, other])
        XCTAssertEqual(pair?.top.text, "客厅")
        XCTAssertEqual(pair?.bottom.text, "内建显示器")
    }

    func testLargerUnnamedTileIsTop() {
        let large = NamedTile(text: "", frame: CGRect(x: 0, y: 0, width: 220, height: 120))
        let small = NamedTile(text: "", frame: CGRect(x: 40, y: 140, width: 100, height: 60))
        let pair = TileMatching.selectPair(from: [small, large])
        XCTAssertEqual(pair?.top.frame.width, 220)
        XCTAssertEqual(pair?.bottom.frame.width, 100)
    }

    func testSimilarUnnamedTilesAreNotGuessed() {
        let a = NamedTile(text: "", frame: CGRect(x: 0, y: 0, width: 110, height: 64))
        let b = NamedTile(text: "", frame: CGRect(x: 120, y: 0, width: 100, height: 60))
        XCTAssertNil(TileMatching.selectPair(from: [a, b]))
    }

    func testAlreadyStacked() {
        let top = CGRect(x: 60, y: 40, width: 180, height: 100)
        let bottom = CGRect(x: 105, y: 138, width: 90, height: 60)
        let plan = ArrangementPlanner.plan(top: top, bottom: bottom, bounds: CGRect(x: 0, y: 0, width: 800, height: 600))
        XCTAssertTrue(plan.alreadyCorrect)
        XCTAssertNil(plan.drag)
        XCTAssertFalse(plan.unplaceable)
    }

    func testSmallCenterOffsetStillCorrect() {
        let top = CGRect(x: 60, y: 40, width: 180, height: 100)
        let bottom = CGRect(x: 107, y: 138, width: 90, height: 60)
        XCTAssertTrue(ArrangementPlanner.isCorrect(top: top, bottom: bottom))
    }

    func testVisibleCenterOffsetNeedsDrag() {
        let top = CGRect(x: 60, y: 40, width: 180, height: 100)
        let bottom = CGRect(x: 120, y: 138, width: 90, height: 60)
        XCTAssertFalse(ArrangementPlanner.isCorrect(top: top, bottom: bottom))
        let plan = ArrangementPlanner.plan(top: top, bottom: bottom, bounds: CGRect(x: 0, y: 0, width: 800, height: 600))
        XCTAssertFalse(plan.alreadyCorrect)
        XCTAssertEqual(plan.drag?.which, .top)
        XCTAssertEqual(plan.drag?.to.x ?? -1, 165, accuracy: 0.01)
    }

    func testLargeCenterOffsetNeedsDrag() {
        let top = CGRect(x: 60, y: 40, width: 180, height: 100)
        let bottom = CGRect(x: 150, y: 138, width: 90, height: 60)
        XCTAssertFalse(ArrangementPlanner.isCorrect(top: top, bottom: bottom))
    }

    func testSideBySideDragsTopAboveBottom() {
        let bottom = CGRect(x: 100, y: 220, width: 90, height: 60)
        let top = CGRect(x: 300, y: 220, width: 180, height: 100)
        let plan = ArrangementPlanner.plan(top: top, bottom: bottom, bounds: CGRect(x: 0, y: 0, width: 800, height: 600))
        XCTAssertFalse(plan.alreadyCorrect)
        XCTAssertEqual(plan.drag?.which, .top)
        XCTAssertEqual(plan.drag?.from.x ?? -1, 390, accuracy: 0.01)
        XCTAssertEqual(plan.drag?.from.y ?? -1, 270, accuracy: 0.01)
        XCTAssertEqual(plan.drag?.to.x ?? -1, 145, accuracy: 0.01)
        XCTAssertEqual(plan.drag?.to.y ?? -1, 174, accuracy: 0.01)
    }

    func testNoRoomAboveMovesBottomInstead() {
        let bottom = CGRect(x: 100, y: 10, width: 80, height: 50)
        let top = CGRect(x: 300, y: 10, width: 140, height: 80)
        let plan = ArrangementPlanner.plan(top: top, bottom: bottom, bounds: CGRect(x: 0, y: 0, width: 500, height: 160))
        XCTAssertEqual(plan.drag?.which, .bottom)
        XCTAssertEqual(plan.drag?.to.x ?? -1, 370, accuracy: 0.01)
        XCTAssertEqual(plan.drag?.to.y ?? -1, 111, accuracy: 0.01)
    }

    func testLargeGapIsNotCorrect() {
        let top = CGRect(x: 60, y: 40, width: 180, height: 100)
        let bottom = CGRect(x: 105, y: 200, width: 90, height: 60)
        XCTAssertFalse(ArrangementPlanner.isCorrect(top: top, bottom: bottom))
    }

    func testLinkMenuPicksPeerInReverseWalkOrder() {
        // Exact order from the 1.0.5 Air log: the menu was listed from the bottom up.
        let rows = [
            LinkMenuRow(text: "张吉平的iPad menuAction:", walkIndex: 0, isItem: true),
            LinkMenuRow(text: "Ping的Mac mini menuAction:", walkIndex: 1, isItem: true),
            LinkMenuRow(text: "镜像或扩展至", walkIndex: 2, isItem: false),
            LinkMenuRow(text: "Ping的Mac mini menuAction:", walkIndex: 3, isItem: true),
            LinkMenuRow(text: "连接键盘和鼠标至", walkIndex: 4, isItem: false)
        ]
        XCTAssertEqual(LinkMenuPicker.choose(rows)?.walkIndex, 3)
    }

    func testLinkMenuPicksPeerInVisualOrder() {
        let rows = [
            LinkMenuRow(text: "连接键盘和鼠标至", walkIndex: 0, isItem: false),
            LinkMenuRow(text: "Ping的Mac mini", walkIndex: 1, isItem: true),
            LinkMenuRow(text: "镜像鼠标至", walkIndex: 2, isItem: false),
            LinkMenuRow(text: "Ping的Mac mini", walkIndex: 3, isItem: true),
            LinkMenuRow(text: "张吉平的iPad", walkIndex: 4, isItem: true)
        ]
        XCTAssertEqual(LinkMenuPicker.choose(rows)?.walkIndex, 1)
    }

    func testLinkMenuPrefersScreenYOverWalkIndex() {
        let rows = [
            LinkMenuRow(text: "张吉平的iPad", walkIndex: 0, isItem: true, midY: 90),
            LinkMenuRow(text: "Ping的Mac mini", walkIndex: 1, isItem: true, midY: 70),
            LinkMenuRow(text: "镜像或扩展至", walkIndex: 2, isItem: false, midY: 50),
            LinkMenuRow(text: "Ping的Mac mini", walkIndex: 3, isItem: true, midY: 30),
            LinkMenuRow(text: "连接键盘和鼠标至", walkIndex: 4, isItem: false, midY: 10)
        ]
        XCTAssertEqual(LinkMenuPicker.choose(rows)?.walkIndex, 3)
    }

    func testLinkMenuIgnoresWindowMenuWithoutSection() {
        let rows = [
            LinkMenuRow(text: "硬件支持", walkIndex: 0, isItem: true),
            LinkMenuRow(text: "MacBook Air技术规格", walkIndex: 1, isItem: true),
            LinkMenuRow(text: "移到“张吉平的iPad”", walkIndex: 2, isItem: true)
        ]
        XCTAssertNil(LinkMenuPicker.choose(rows))
    }

    func testLinkMenuCombinedTitleIsChosen() {
        let rows = [
            LinkMenuRow(text: "连接键盘和鼠标至 Ping的Mac mini", walkIndex: 0, isItem: true),
            LinkMenuRow(text: "镜像鼠标至", walkIndex: 1, isItem: false),
            LinkMenuRow(text: "Ping的Mac mini", walkIndex: 2, isItem: true)
        ]
        XCTAssertEqual(LinkMenuPicker.choose(rows)?.walkIndex, 0)
    }
}
