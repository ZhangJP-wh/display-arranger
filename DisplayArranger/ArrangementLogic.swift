import CoreGraphics
import Foundation

/// Geometry and label matching for the Arrange Displays sheet.
///
/// Coordinates are Accessibility / CGEvent points: origin at the top-left, Y grows downward.
/// The wanted layout is the larger peer display centered on top of the built-in display, edges touching.

enum TileRole: Equatable {
    case top
    case bottom
}

enum TileClassifier {
    /// Top is Ping's Mac mini / Redmi. Bottom is this MacBook Air's built-in display.
    static func role(for text: String) -> TileRole? {
        let folded = fold(text)
        if folded.isEmpty { return nil }
        let top = folded.contains("redmi")
            || folded.contains("macmini")
            || folded.contains("ping的")
            || folded.hasPrefix("ping")
        let bottom = folded.contains("内建")
            || folded.contains("builtin")
            || folded.contains("macbook")
            || folded.contains("zhangjp")
        if top && !bottom { return .top }
        if bottom && !top { return .bottom }
        return nil
    }

    static func fold(_ raw: String) -> String {
        raw.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "–", with: "")
            .replacingOccurrences(of: "—", with: "")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "’", with: "")
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "zh-Hans"))
    }
}

enum SettingsLabels {
    static func isArrangeControl(_ raw: String) -> Bool {
        let name = normalize(raw)
        if name.isEmpty || name.count > 20 { return false }
        if name.contains("显示器") || name.lowercased().contains("display") { return false }
        if name == "排列" || name == "排列..." { return true }
        let lower = name.lowercased()
        return lower == "arrange" || lower == "arrange..."
    }

    static func isDoneControl(_ raw: String) -> Bool {
        let name = normalize(raw)
        return name == "完成" || name.lowercased() == "done"
    }

    static func isArrangementCanvas(_ raw: String) -> Bool {
        let folded = normalize(raw).replacingOccurrences(of: " ", with: "").lowercased()
        return folded == "arrangementview" || folded == "排列视图"
    }

    static func isArrangeSheetTitle(_ raw: String) -> Bool {
        let name = normalize(raw).lowercased()
        return name.contains("排列显示器") || name.contains("arrange display")
    }

    static func isAddDisplayControl(_ raw: String) -> Bool {
        let name = normalize(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        if name == "+" || name == "＋" || name == "Add" { return true }
        let folded = name.replacingOccurrences(of: " ", with: "").lowercased()
        if folded.isEmpty { return false }
        if folded == "添加" { return true }
        return folded.contains("添加显示器")
            || folded.contains("添加显示屏")
            || folded.contains("adddisplay")
    }

    /// Section header in the Displays “+” menu: “连接键盘和鼠标至”.
    static func isLinkKeyboardSection(_ raw: String) -> Bool {
        let folded = normalize(raw).replacingOccurrences(of: " ", with: "").lowercased()
        if folded.contains("镜像") || folded.contains("mirror") { return false }
        if folded.contains("连接键盘和鼠标") || folded.contains("连接键盘") { return true }
        return folded.contains("keyboard") && folded.contains("mouse")
    }

    /// Section header “镜像鼠标至” / “镜像显示器至”. Must not be chosen.
    static func isMirrorSection(_ raw: String) -> Bool {
        let folded = normalize(raw).replacingOccurrences(of: " ", with: "").lowercased()
        if folded.contains("键盘") || folded.contains("keyboard") { return false }
        return folded.contains("镜像鼠标")
            || folded.contains("镜像显示器")
            || folded.contains("镜像")
            || folded.contains("mirrordisplay")
            || folded.contains("mirrormouse")
            || folded.contains("mirror")
    }

    static func isPeerComputer(_ raw: String) -> Bool {
        let folded = TileClassifier.fold(raw)
        if folded.contains("ipad") { return false }
        return folded.contains("redmi")
            || folded.contains("macmini")
            || folded.contains("ping的")
            || folded.hasPrefix("ping")
    }

    static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "…", with: "...")
            .replacingOccurrences(of: "⋯", with: "...")
            .replacingOccurrences(of: "．．．", with: "...")
            .replacingOccurrences(of: "。。。", with: "...")
    }
}


/// One row in the Displays “+” menu, used to pick the computer under
/// “连接键盘和鼠标至” and never the same name under a mirror section.
struct LinkMenuRow: Equatable {
    var text: String
    var walkIndex: Int
    var isItem: Bool
    var midY: CGFloat?

    init(text: String, walkIndex: Int, isItem: Bool, midY: CGFloat? = nil) {
        self.text = text
        self.walkIndex = walkIndex
        self.isItem = isItem
        self.midY = midY
    }
}

enum LinkMenuPicker {
    /// Accessibility often lists this menu from the bottom up, so the section
    /// titles arrive in reverse. Prefer on-screen top-to-bottom order when
    /// Y positions are available; otherwise reverse the walk if the link
    /// header appears after the mirror header.
    static func inVisualOrder(_ rows: [LinkMenuRow]) -> [LinkMenuRow] {
        let ys = rows.compactMap(\.midY)
        if ys.count >= 3, let minY = ys.min(), let maxY = ys.max(), maxY - minY > 8 {
            return rows.sorted { a, b in
                let ya = a.midY ?? CGFloat.greatestFiniteMagnitude
                let yb = b.midY ?? CGFloat.greatestFiniteMagnitude
                if abs(ya - yb) > 2 { return ya < yb }
                return a.walkIndex < b.walkIndex
            }
        }
        if let link = rows.first(where: { SettingsLabels.isLinkKeyboardSection($0.text) })?.walkIndex,
           let mirror = rows.first(where: { SettingsLabels.isMirrorSection($0.text) })?.walkIndex,
           link > mirror {
            return rows.sorted { $0.walkIndex > $1.walkIndex }
        }
        return rows.sorted { $0.walkIndex < $1.walkIndex }
    }

    static func choose(_ rows: [LinkMenuRow]) -> LinkMenuRow? {
        let usable = rows.filter { row in
            SettingsLabels.isLinkKeyboardSection(row.text)
                || SettingsLabels.isMirrorSection(row.text)
                || (row.isItem && SettingsLabels.isPeerComputer(row.text))
        }
        guard usable.contains(where: { SettingsLabels.isLinkKeyboardSection($0.text) }) else {
            return nil
        }
        let ordered = inVisualOrder(usable)
        guard let linkAt = ordered.firstIndex(where: { SettingsLabels.isLinkKeyboardSection($0.text) }) else {
            return nil
        }
        let linkRow = ordered[linkAt]
        if linkRow.isItem, SettingsLabels.isPeerComputer(linkRow.text) {
            return linkRow
        }
        let end = ordered.firstIndex(where: { SettingsLabels.isMirrorSection($0.text) }) ?? ordered.count
        guard linkAt + 1 < end else { return nil }
        return ordered[(linkAt + 1)..<end].first { $0.isItem && SettingsLabels.isPeerComputer($0.text) }
    }
}

struct NamedTile: Equatable {
    var text: String
    var frame: CGRect
}

enum TileMatching {
    static func candidates(from tiles: [NamedTile]) -> [NamedTile] {
        dedupe(tiles.filter { isTileSize($0.frame) })
    }

    static func selectPair(from tiles: [NamedTile]) -> (top: NamedTile, bottom: NamedTile)? {
        let unique = candidates(from: tiles)
        let tops = unique.filter { TileClassifier.role(for: $0.text) == .top }
        let bottoms = unique.filter { TileClassifier.role(for: $0.text) == .bottom }

        if tops.count == 1, bottoms.count == 1 {
            return (tops[0], bottoms[0])
        }
        if unique.count == 2, bottoms.count == 1, tops.isEmpty, let bottom = bottoms.first,
           let top = unique.first(where: { $0 != bottom }) {
            return (top, bottom)
        }
        if unique.count == 2, tops.count == 1, bottoms.isEmpty, let top = tops.first,
           let bottom = unique.first(where: { $0 != top }) {
            return (top, bottom)
        }
        if unique.count == 2, tops.isEmpty, bottoms.isEmpty {
            let sorted = unique.sorted { area($0.frame) > area($1.frame) }
            if area(sorted[0].frame) > area(sorted[1].frame) * 1.25 {
                return (sorted[0], sorted[1])
            }
        }
        return nil
    }

    static func isTileSize(_ frame: CGRect) -> Bool {
        guard frame.width >= 48, frame.height >= 32 else { return false }
        guard frame.width < 900, frame.height < 700 else { return false }
        let ratio = frame.width / frame.height
        return ratio > 1.05 && ratio < 4
    }

    private static func dedupe(_ tiles: [NamedTile]) -> [NamedTile] {
        var kept: [NamedTile] = []
        for tile in tiles {
            if let index = kept.firstIndex(where: { framesClose($0.frame, tile.frame) }) {
                if tile.text.count > kept[index].text.count {
                    kept[index] = tile
                }
            } else {
                kept.append(tile)
            }
        }
        return kept
    }

    private static func framesClose(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) < 4
            && abs(lhs.minY - rhs.minY) < 4
            && abs(lhs.width - rhs.width) < 4
            && abs(lhs.height - rhs.height) < 4
    }

    private static func area(_ frame: CGRect) -> CGFloat {
        frame.width * frame.height
    }
}

struct TileDrag: Equatable {
    enum Which: Equatable {
        case top
        case bottom
    }

    var which: Which
    var from: CGPoint
    var to: CGPoint
}

struct ArrangementPlan: Equatable {
    var drag: TileDrag?
    var alreadyCorrect: Bool
    var unplaceable: Bool
}

enum ArrangementPlanner {
    /// Top tile centered above the bottom tile, with a few points of overlap so the sheet snaps them together.
    static func isCorrect(top: CGRect, bottom: CGRect, tolerance: CGFloat = 12) -> Bool {
        guard top.midY + tolerance < bottom.midY else { return false }
        // A crooked stack is obvious at a glance, so keep mid-X alignment tight.
        let centerSlop: CGFloat = 6
        guard abs(top.midX - bottom.midX) <= centerSlop else { return false }
        let gap = bottom.minY - top.maxY
        guard gap >= -tolerance && gap <= tolerance else { return false }
        let overlapX = min(top.maxX, bottom.maxX) - max(top.minX, bottom.minX)
        guard overlapX >= min(top.width, bottom.width) * 0.45 else { return false }
        return true
    }

    static func plan(
        top: CGRect,
        bottom: CGRect,
        bounds: CGRect,
        overlap: CGFloat = 4,
        tolerance: CGFloat = 12
    ) -> ArrangementPlan {
        if isCorrect(top: top, bottom: bottom, tolerance: tolerance) {
            return ArrangementPlan(drag: nil, alreadyCorrect: true, unplaceable: false)
        }

        let inner = usableBounds(bounds)
        let topTarget = CGPoint(x: bottom.midX, y: bottom.minY - top.height / 2 + overlap)
        let bottomTarget = CGPoint(x: top.midX, y: top.maxY + bottom.height / 2 - overlap)
        let topDrag = TileDrag(which: .top, from: center(top), to: clamp(topTarget, inner))
        let bottomDrag = TileDrag(which: .bottom, from: center(bottom), to: clamp(bottomTarget, inner))

        // Prefer moving the other computer's tile. That is the Universal Control display.
        if travel(topDrag) >= 2, contains(inner, topTarget) {
            return ArrangementPlan(drag: topDrag, alreadyCorrect: false, unplaceable: false)
        }
        if travel(bottomDrag) >= 2, contains(inner, bottomTarget) {
            return ArrangementPlan(drag: bottomDrag, alreadyCorrect: false, unplaceable: false)
        }
        let best = travel(topDrag) >= travel(bottomDrag) ? topDrag : bottomDrag
        if travel(best) >= 2 {
            return ArrangementPlan(drag: best, alreadyCorrect: false, unplaceable: false)
        }
        return ArrangementPlan(drag: nil, alreadyCorrect: false, unplaceable: true)
    }

    private static func center(_ rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX, y: rect.midY)
    }

    private static func travel(_ drag: TileDrag) -> CGFloat {
        let dx = drag.to.x - drag.from.x
        let dy = drag.to.y - drag.from.y
        return (dx * dx + dy * dy).squareRoot()
    }

    private static func usableBounds(_ bounds: CGRect) -> CGRect? {
        guard bounds.width > 50, bounds.height > 50 else { return nil }
        let inner = bounds.insetBy(dx: 8, dy: 8)
        guard inner.width > 20, inner.height > 20 else { return nil }
        return inner
    }

    private static func contains(_ bounds: CGRect?, _ point: CGPoint) -> Bool {
        guard let bounds else { return true }
        return point.x >= bounds.minX && point.x <= bounds.maxX
            && point.y >= bounds.minY && point.y <= bounds.maxY
    }

    private static func clamp(_ point: CGPoint, _ bounds: CGRect?) -> CGPoint {
        guard let bounds else { return point }
        return CGPoint(
            x: min(max(point.x, bounds.minX), bounds.maxX),
            y: min(max(point.y, bounds.minY), bounds.maxY)
        )
    }
}
