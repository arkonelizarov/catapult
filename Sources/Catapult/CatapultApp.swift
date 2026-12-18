import Combine
import SwiftUI

@main
@MainActor
final class CatapultApp: NSObject, NSApplicationDelegate, NSWindowDelegate, NSDraggingDestination {
    private static let shared = CatapultApp()
    private let model = AppModel()
    private let motion = LogoMotion()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private lazy var panel = Panel(model: model)
    private var watching: AnyCancellable?
    private var outsideClicks: Any?

    static func main() {
        NSApplication.shared.delegate = shared
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApplication.shared.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        motion.onChange = { [item] in item.button?.image = Logo.menuBarImage($0) }
        item.button?.image = Logo.menuBarImage(.init())
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: .leftMouseDown)
        // Files can be dropped on the icon, or held over it until the window opens.
        item.button?.window?.registerForDraggedTypes([.fileURL])
        item.button?.window?.delegate = self
        panel.onClose = { [weak self] in self?.hide() }
        model.onNeedsWindow = { [weak self] in self?.show() }
        watching = model.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.updateIcon() }
        updateIcon()
        let isQuiet = startedQuietly
        model.start()
        // The menu bar places the icon a moment after launch, and the window hangs under it.
        if !isQuiet { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.show() } }
    }

    /// Started by macOS at login or by an update, not by a person: no window then.
    private var startedQuietly: Bool {
        if CommandLine.arguments.contains(Updater.quietly) { return true }
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    /// Opened again from Finder or Spotlight.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        show()
        return false
    }

    private func updateIcon() {
        motion.move(ready: model.hasPeers || model.isMoving, moving: model.isMoving)
        item.button?.setAccessibilityLabel(model.isMoving ? "Catapult: moving files" : model.hasPeers ? "Catapult: ready" : "Catapult: no other Mac")
    }

    // MARK: - Window

    @objc private func toggle() { panel.isVisible ? hide() : show() }

    private func show() {
        guard let icon = item.button?.window?.frame, let screen = item.button?.window?.screen ?? .main else { return }
        panel.open(below: icon, on: screen)
        model.isWindowOpen = true
        item.button?.highlight(true)
        if outsideClicks == nil {
            outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.hide() }
            }
        }
    }

    private func hide() {
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        item.button?.highlight(false)
        model.windowClosed()
    }

    // MARK: - Dropping on the icon

    func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        show()
        return .copy
    }

    func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL], !urls.isEmpty else { return false }
        model.drop(urls)
        show()
        return true
    }
}

/// The window under the menu bar icon. It takes typing without making Catapult the app in front.
final class Panel: NSPanel {
    var onClose: () -> Void = {}
    private var sizing: NSKeyValueObservation?
    private var top = NSPoint.zero

    init(model: AppModel) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        let controller = NSHostingController(rootView: PanelView(model: model).clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5)))
        controller.sizingOptions = .preferredContentSize
        contentViewController = controller
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isReleasedWhenClosed = false
        sizing = controller.observe(\.preferredContentSize) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.fit() }
        }
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onClose() }

    func open(below icon: NSRect, on screen: NSScreen) {
        let width = contentViewController?.preferredContentSize.width ?? 290
        let x = min(max(icon.midX - width / 2, screen.visibleFrame.minX + 8), screen.visibleFrame.maxX - width - 8)
        top = NSPoint(x: x, y: icon.minY - 6)
        fit()
        makeKeyAndOrderFront(nil)
    }

    /// Grows downwards: the top stays where it is.
    private func fit() {
        guard let size = contentViewController?.preferredContentSize, size.width > 0 else { return }
        setFrame(NSRect(x: top.x, y: top.y - size.height, width: size.width, height: size.height), display: true)
        invalidateShadow()
    }
}
