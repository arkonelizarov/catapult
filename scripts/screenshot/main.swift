// Usage: screenshot FOLDER. Draws the window in its states, and the logo. Nothing appears on the screen.
import AppKit
import SwiftUI

func bitmap(_ size: NSSize, _ draw: () -> Void) -> NSBitmapImageRep {
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    image.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return image
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    let folder = URL(filePath: CommandLine.arguments[1])
    func save(_ image: NSBitmapImageRep, _ name: String) {
        try! image.representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
    }

    @MainActor func shoot(_ model: AppModel, dark: Bool = false, hovered: FooterItem? = nil) -> NSBitmapImageRep {
        let view = NSHostingView(rootView: PanelView(model: model, hovered: hovered).environment(\.controlActiveState, .key))
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        view.frame = NSRect(origin: .zero, size: view.fittingSize)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let shot = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: shot)
        let margin = 40.0, rect = NSRect(origin: NSPoint(x: margin, y: margin), size: view.bounds.size)
        return bitmap(NSSize(width: rect.width + 2 * margin, height: rect.height + 2 * margin)) {
            let shape = NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12), context = NSGraphicsContext.current!.cgContext
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: NSColor.black.withAlphaComponent(0.3).cgColor)
            NSColor.white.set()
            shape.fill()
            context.restoreGState()
            context.saveGState()
            shape.addClip()
            shot.draw(in: rect)
            context.restoreGState()
        }
    }

    let air = Row(id: "1", name: "MacBook Air", caption: "Drop files here"), mini = Row(id: "2", name: "Mac mini", caption: "Drop files here")
    func transfer(_ state: Transfer.State, _ moved: Int64) -> Row {
        var transfer = Transfer(id: UUID(), peerID: "2", peerName: "Mac mini", isIncoming: false, title: "Holiday photos", total: 100, moved: moved)
        transfer.state = state
        return Row(id: "2", name: "Mac mini", isPaired: true, transfers: [transfer])
    }
    let sending = shoot(AppModel([air, transfer(.moving, 62)]))
    save(sending, "screenshot.png")
    @MainActor func off() -> AppModel {
        let model = AppModel([air])
        (model.autoLaunch, model.autoUpdate, model.shortcut) = (false, false, nil)
        return model
    }
    @MainActor func special(problem: String? = nil, note: String? = nil) -> AppModel {
        let model = AppModel(problem == nil ? [air] : [])
        (model.problem, model.updateNote) = (problem, note)
        return model
    }
    let names = ["MacBook Air", "Mac mini", "Mac Studio", "iMac in the kitchen", "MacBook Pro"]
    let many = names.enumerated().map { $1 == "Mac mini" ? transfer(.moving, 62) : Row(id: $1, name: $1, caption: "Drop files here") }
    let shots = [
        shoot(AppModel([])), shoot(AppModel([air, mini])), sending, shoot(AppModel(many)), shoot(AppModel([air])), shoot(AppModel([transfer(.done, 100)])),
        shoot(AppModel([transfer(.waiting, 0), air])), shoot(AppModel([air], pairRequest: PairRequest(name: "Mac mini"))),
        shoot(AppModel([mini], pinShown: PINShown(name: "Mac mini", pin: "4821"))),
        shoot(AppModel([air], pinAsked: PINAsked(name: "Mac mini", isRetry: false))),
        shoot(AppModel([], isNetworkDenied: true)),
        shoot(AppModel([air, mini], message: "Allow Catapult in System Settings → General → Login Items.")),
        shoot(AppModel([air, transfer(.moving, 62)]), dark: true),
        shoot(AppModel([air], pairRequest: PairRequest(name: "Mac mini")), dark: true),
        shoot(AppModel([transfer(.moving, 62)]), dark: true), shoot(AppModel(Array(many.prefix(3)))),
        shoot(off()), shoot(off(), dark: true),
        shoot(AppModel([air], message: "Turn on Auto-launch to receive files after a restart. Pair your Macs again: this Mac has a new key. "
                + "If macOS asks, allow the local network again, so that Catapult finds your Macs.")),
        shoot(special(note: "Move Catapult to Applications to update"), hovered: .update), shoot(off(), hovered: .shortcut),
        shoot(special(problem: "Catapult could not read its key from the Keychain. Quit Catapult and open it again.")),
        shoot(AppModel([transfer(.done, 100)]), dark: true),
    ]
    precondition(Set(shots.map(\.size.height)).count == 1, "The window must not change its size.")
    let columns = 4, lines = (shots.count + 3) / 4, cell = shots[0].size
    save(bitmap(NSSize(width: cell.width * CGFloat(columns), height: cell.height * CGFloat(lines))) {
        NSColor(white: 0.93, alpha: 1).set()
        NSRect(x: 0, y: 0, width: cell.width * CGFloat(columns), height: cell.height * CGFloat(lines)).fill()
        for (i, shot) in shots.enumerated() {
            shot.draw(in: NSRect(x: cell.width * CGFloat(i % columns), y: cell.height * CGFloat(lines - 1 - i / columns), width: cell.width, height: cell.height),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        }
    }, "states.png")
    save(bitmap(NSSize(width: 128, height: 128)) { Logo.drawAppIcon(in: CGRect(x: 0, y: 0, width: 128, height: 128)) }, "icon.png")
    var svg = ""
    Logo.outline(.ready).applyWithBlock { step in
        let count = [.moveToPoint: 1, .addLineToPoint: 1, .addQuadCurveToPoint: 2, .addCurveToPoint: 3][step.pointee.type] ?? 0
        let letter = [.moveToPoint: "M", .addLineToPoint: "L", .addQuadCurveToPoint: "Q", .addCurveToPoint: "C"][step.pointee.type] ?? "Z"
        svg += letter + (0..<count).map { String(format: "%.2f %.2f", step.pointee.points[$0].x, 100 - step.pointee.points[$0].y) }.joined(separator: " ")
    }
    try! "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 100 100\"><path d=\"\(svg)\"/></svg>\n"
        .write(to: folder.appending(path: "logo.svg"), atomically: true, encoding: .utf8)
    let poses: [Logo.Pose] = [.init(), .init(file: -70), .ready, .moving, .init(file: 75)]
    save(bitmap(NSSize(width: 600, height: 150)) {
        NSColor.white.set()
        NSRect(x: 0, y: 0, width: 600, height: 150).fill()
        for (i, pose) in poses.enumerated() {
            Logo.draw(pose, in: CGRect(x: 20 + 118 * i, y: 45, width: 90, height: 90), color: .black)
            Logo.draw(pose, in: CGRect(x: 55 + 118 * i, y: 12, width: 19, height: 19), color: .black)
        }
    }, "logo-motion.png")
}
