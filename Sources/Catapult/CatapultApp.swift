import CatapultCore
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
    private var keys: Any?

    static func main() {
        // Before anything is taken over from it.
        quitOtherCopies()
        NSApplication.shared.delegate = shared
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApplication.shared.run()
    }

    /// A copy in another folder, or with the former identifier, counts as another app, so macOS would let both run.
    private static func quitOtherCopies() {
        let own = Bundle.main.bundleIdentifier.map { NSRunningApplication.runningApplications(withBundleIdentifier: $0) } ?? []
        let earlier = Copies.toQuit(own.map(\.processIdentifier))
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: FormerName.identifier)
            + own.filter({ earlier.contains($0.processIdentifier) }) {
            app.terminate()
            // Five seconds to end by itself, then one more after it was forced to.
            for tenth in 0..<60 where kill(app.processIdentifier, 0) == 0 {
                if tenth == 50 { app.forceTerminate() }
                usleep(100_000)
            }
        }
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
        // Escape first leaves the PIN, and only then closes the window.
        panel.onEscape = { [weak self] in
            guard let self else { return }
            if model.pinAsked != nil { model.enter(nil) } else { hide() }
        }
        NSApp.mainMenu = menu()
        model.onNeedsWindow = { [weak self] in self?.show() }
        model.onQuestion = { [weak self] in self?.show(takingKeys: false) }
        model.close = { [weak self] in self?.hide() }
        model.listener.onPress = { [weak self] in self?.toggle() }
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

    /// Never seen, because Catapult has no menu bar of its own, but it makes ⌘W and ⌘Q work in the window.
    private func menu() -> NSMenu {
        let app = NSMenu(), main = NSMenu()
        app.addItem(withTitle: "Close", action: #selector(hide), keyEquivalent: "w").target = self
        app.addItem(withTitle: "Quit Catapult", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let item = NSMenuItem()
        item.submenu = app
        main.addItem(item)
        return main
    }

    // MARK: - Window

    @objc private func toggle() { panel.isVisible ? hide() : show() }

    private func show(takingKeys: Bool = true) {
        guard !panel.isVisible else { return panel.bring(takingKeys: takingKeys) }
        guard let icon = item.button?.window?.frame, let screen = item.button?.window?.screen ?? .main else { return }
        panel.open(below: icon, on: screen, takingKeys: takingKeys)
        model.isWindowOpen = true
        if keys == nil {
            keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.model.touch()
                    return event.type == .keyDown && self?.record(event) == true
                } ? nil : event
            }
        }
    }

    @objc private func hide() {
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        model.windowClosed()
    }

    /// Takes the keys for a new shortcut. Escape leaves it as it was, Delete turns it off.
    private func record(_ event: NSEvent) -> Bool {
        guard model.isRecording else { return false }
        switch event.keyCode {
        case 53: model.isRecording = false
        case 51: model.use(nil)
        default: if let new = Shortcut(event) { model.use(new) } else { NSSound.beep() }
        }
        return true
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

/// The window under the menu bar icon. It stays over other windows until it is closed, so files can be brought from
/// anywhere, and it can be moved. It takes typing without making Catapult the app in front.
final class Panel: NSPanel {
    var onEscape: () -> Void = {}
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
        level = .floating
        isMovableByWindowBackground = true
        // Panels hide by default when another app comes to the front.
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        sizing = controller.observe(\.preferredContentSize) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.fit() }
        }
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape() }

    func bring(takingKeys: Bool) { takingKeys ? makeKeyAndOrderFront(nil) : orderFrontRegardless() }

    func open(below icon: NSRect, on screen: NSScreen, takingKeys: Bool) {
        let width = contentViewController?.preferredContentSize.width ?? 360
        let x = min(max(icon.midX - width / 2, screen.visibleFrame.minX + 8), screen.visibleFrame.maxX - width - 8)
        top = NSPoint(x: x, y: min(icon.minY, screen.visibleFrame.maxY) - 6)
        fit()
        bring(takingKeys: takingKeys)
    }

    /// Grows downwards: the top stays where it is.
    private func fit() {
        guard let size = contentViewController?.preferredContentSize, size.width > 0 else { return }
        if isVisible { top = NSPoint(x: frame.minX, y: frame.maxY) }
        setFrame(NSRect(x: top.x, y: top.y - size.height, width: size.width, height: size.height), display: true)
        invalidateShadow()
    }
}
