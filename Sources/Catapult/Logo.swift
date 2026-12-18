import AppKit

/// The Catapult logo: a file flying through a hoop. The hoop is empty while no other Mac is near, holds the file when
/// one is, and files fly through it while they move. Shared by the app icon and the menu bar.
enum Logo {
    /// Everything in between is drawn too, so the logo can move smoothly.
    struct Pose: Equatable {
        var file: CGFloat = -away    // how far the file is from its place in the hoop, in hundredths of the logo
        var hoop: CGFloat = 1        // how wide the hoop is open

        static let away: CGFloat = 112    // out of sight, on either side
        static let ready = Pose(file: 0)
        static let moving = Pose(file: 34, hoop: 1.3)
    }

    /// Fits the logo into the square `rect`, in the current context. Small sizes get a simpler file and wider gaps.
    static func draw(_ pose: Pose, in rect: CGRect, color: NSColor) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.clip(to: rect)
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / 100, y: rect.height / 100)
        context.setFillColor(color.cgColor)
        context.addPath(outline(pose, isSmall: rect.width < 24))
        context.fillPath()
        context.restoreGState()
    }

    /// The logo in a square of 100 by 100, y pointing up.
    static func outline(_ pose: Pose, isSmall: Bool = false) -> CGPath {
        let gap: CGFloat = isSmall ? 6 : 4.4, middle: CGFloat = 44, line: CGFloat = isSmall ? 12.5 : 12
        let width = 19 * pose.hoop
        let oval = CGPath(ellipseIn: CGRect(x: middle - width, y: 6.5, width: 2 * width, height: 87), transform: nil)
        func band(_ width: CGFloat) -> CGPath { oval.copy(strokingWithWidth: width, lineCap: .butt, lineJoin: .round, miterLimit: 10) }
        let page = CGRect(x: pose.file, y: 30, width: 100, height: 40)
        let halo = CGPath(roundedRect: page.insetBy(dx: -gap, dy: -gap), cornerWidth: 10, cornerHeight: 10, transform: nil)
        let back = CGPath(rect: CGRect(x: -200, y: -50, width: 200 + middle, height: 200), transform: nil)
        // The hoop lies over the back of the file and under its front, with an even gap around whatever is on top.
        let outline = CGMutablePath()
        outline.addPath((isSmall ? simpleFile(page) : file(page)).subtracting(band(line + 2 * gap).intersection(back)))
        outline.addPath(band(line).subtracting(halo.subtracting(back)))
        return outline
    }

    /// A page on its side with a folded corner in front.
    private static func file(_ page: CGRect) -> CGPath {
        let fold: CGFloat = 15.5, gap: CGFloat = 3.6, path = CGMutablePath()
        let corner = CGPoint(x: page.maxX - fold, y: page.maxY - fold)
        add(to: path, [(page.minX, page.minY, 6.5), (page.maxX, page.minY, 6.5), (page.maxX, corner.y, 0.8), (corner.x, corner.y, 0.8),
                       (corner.x, page.maxY, 0.8), (page.minX, page.maxY, 6.5)])
        add(to: path, [(corner.x + gap, corner.y + gap, 1), (page.maxX - 0.5, corner.y + gap, 1.4), (corner.x + gap, page.maxY - 0.5, 1.4)])
        return path
    }

    /// The same page with its corner cut off, for the menu bar.
    private static func simpleFile(_ page: CGRect) -> CGPath {
        let path = CGMutablePath()
        add(to: path, [(page.minX, page.minY, 7), (page.maxX, page.minY, 7), (page.maxX, page.maxY - 16, 3), (page.maxX - 16, page.maxY, 3),
                       (page.minX, page.maxY, 7)])
        return path
    }

    /// A closed shape with a radius for every corner.
    private static func add(to path: CGMutablePath, _ corners: [(x: CGFloat, y: CGFloat, radius: CGFloat)]) {
        let points = corners.map { CGPoint(x: $0.x, y: $0.y) }, last = points[points.count - 1]
        path.move(to: CGPoint(x: (last.x + points[0].x) / 2, y: (last.y + points[0].y) / 2))
        for (i, corner) in corners.enumerated() {
            path.addArc(tangent1End: points[i], tangent2End: points[(i + 1) % points.count], radius: corner.radius)
        }
        path.closeSubpath()
    }

    /// A template image, so macOS tints it for light and dark menu bars.
    static func menuBarImage(_ pose: Pose) -> NSImage {
        let image = NSImage(size: NSSize(width: 19, height: 19), flipped: false) { bounds in
            draw(pose, in: bounds, color: .black)
            return true
        }
        image.isTemplate = true
        return image
    }

    static let lime = NSColor(srgbRed: 208 / 255, green: 1, blue: 0, alpha: 1)

    /// App icon on Apple's 1024 grid (824 pt body).
    static func drawAppIcon(in bounds: CGRect) {
        let unit = bounds.width / 1024
        let body = bounds.insetBy(dx: 100 * unit, dy: 100 * unit)
        lime.set()
        NSBezierPath(roundedRect: body, xRadius: 185 * unit, yRadius: 185 * unit).fill()
        draw(.ready, in: body.insetBy(dx: 92 * unit, dy: 92 * unit), color: .black)
    }
}
