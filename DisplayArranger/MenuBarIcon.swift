import AppKit

/// Menu-bar artwork: two white screens, top 16:9 and about twice as wide as the bottom 4:3 screen.
/// The bitmap is not a template image. A black stroke keeps the shape visible on a light menu bar,
/// and the white fill keeps it visible on a dark one. Assets are 18 pt at 1x, 2x, and 3x.
enum MenuBarIcon {
    static let pointSize = NSSize(width: 18, height: 18)

    static let image: NSImage = load()

    private static func load() -> NSImage {
        if let named = NSImage(named: "MenuBarStack") {
            named.size = pointSize
            named.isTemplate = false
            named.accessibilityDescription = Copy.appName
            return named
        }
        return drawFallback()
    }

    /// Same geometry as the asset, used only if the imageset did not load.
    private static func drawFallback() -> NSImage {
        let image = NSImage(size: pointSize, flipped: false) { _ in
            let stroke: CGFloat = 0.85
            func screen(_ rect: NSRect, radius: CGFloat) {
                let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
                NSColor.white.setFill()
                path.fill()
                NSColor.black.setStroke()
                path.lineWidth = stroke
                path.stroke()
            }
            // Y grows upward in this drawing handler. Top screen sits higher.
            screen(NSRect(x: 1, y: 8, width: 16, height: 9), radius: 1.05)
            screen(NSRect(x: 5, y: 1, width: 8, height: 6), radius: 0.9)
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = Copy.appName
        return image
    }
}
