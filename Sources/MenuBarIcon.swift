import Cocoa

/// The planet and four moons, small enough for the menu bar.
enum MenuBarIcon {
    static let size = NSSize(width: 20, height: 18)

    /// Offsets are in points from the planet's centre, y up. Far moons are fainter.
    private static let moons: [(x: CGFloat, y: CGFloat, radius: CGFloat, alpha: CGFloat)] = [
        (-8.2, -1.4, 1.1, 0.6), (-5.9, -3.7, 1.5, 1), (5.2, 3.7, 1.1, 0.6), (7.9, 1.5, 1.7, 1),
    ]

    /// Without a colour, macOS picks black or white to suit the menu bar.
    static func image(tint: NSColor? = nil) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            func disc(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ alpha: CGFloat) {
                (tint ?? .black).withAlphaComponent(alpha).setFill()
                NSBezierPath(ovalIn: NSRect(x: rect.midX + x - radius, y: rect.midY + y - radius,
                                            width: radius * 2, height: radius * 2)).fill()
            }
            disc(0, 0, 4.4, 1)
            for moon in moons { disc(moon.x, moon.y, moon.radius, moon.alpha) }
            return true
        }
        image.isTemplate = tint == nil
        image.accessibilityDescription = "H2T"
        return image
    }
}
