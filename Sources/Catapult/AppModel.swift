import AppKit
import CatapultCore
import ServiceManagement
import SystemConfiguration

struct PairRequest: Equatable { let transfer: UUID; let name: String }
struct PINShown: Equatable { let transfer: UUID; let name: String; let pin: String }
struct PINAsked: Equatable { let id = UUID(); let peerID: String; let name: String; let isRetry: Bool }

@MainActor
final class AppModel: ObservableObject {
    @Published private var peers: [Peer] = []
    @Published private var transfers: [Transfer] = []
    @Published private(set) var pairRequest: PairRequest?
    @Published private(set) var pinShown: PINShown?
    @Published private(set) var pinAsked: PINAsked?
    /// Dropped on the menu bar icon while there are several Macs to choose from.
    @Published private(set) var waiting: [URL] = []
    @Published var message: String?
    /// macOS does not let Catapult use the local network.
    @Published private(set) var isNetworkDenied = false
    @Published private(set) var updateNote: String?
    /// On from the first start. After that it shows what macOS says, because it can also be turned off in System Settings.
    @Published var autoLaunch = true {
        didSet { if autoLaunch != oldValue { updateLoginItem() } }
    }
    /// Install new versions by itself. Turning it on checks at once.
    @Published var autoUpdate: Bool {
        didSet {
            UserDefaults.standard.set(autoUpdate, forKey: "autoUpdate")
            if autoUpdate, !oldValue { Task { await updater.check() } }
        }
    }

    /// Opens the window without taking the keyboard from the app in front.
    var onNeedsWindow: () -> Void = {}
    var isWindowOpen = false { didSet { if isWindowOpen { readLoginItem() } } }

    private var store: DeviceStore?
    private var node: Node?
    private var answer: CheckedContinuation<String?, Never>?
    private let updater: Updater

    init() {
        autoUpdate = UserDefaults.standard.object(forKey: "autoUpdate") as? Bool ?? true
        func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
        updater = Updater(repository: info("CatapultUpdateRepository"), team: info("CatapultTeam"))
    }

    func start() {
        if UserDefaults.standard.bool(forKey: "started") {
            readLoginItem()
        } else {
            UserDefaults.standard.set(true, forKey: "started")
            updateLoginItem()
        }
        updater.onNote = { [weak self] in self?.updateNote = $0 }
        updater.start(isEnabled: { [weak self] in self?.autoUpdate ?? false },
                      canRestart: { [weak self] in self.map { !$0.isBusy && !$0.isWindowOpen } ?? false })
        do {
            let folder = URL.applicationSupportDirectory.appending(path: "Catapult")
            let store = try DeviceStore(folder: folder, keychainService: Bundle.main.bundleIdentifier ?? "Catapult")
            let name = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Mac"
            let node = Node(store: store, name: name, folder: { Self.folder }, askPIN: { [weak self] peer, attempt in
                await self?.askPIN(peer, isRetry: attempt > 1)
            })
            self.store = store
            self.node = node
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            Task { await node.start() }
            Task { [weak self] in for await event in node.events { self?.handle(event) } }
            Task { [weak self] in for await found in node.discovery { self?.handle(found) } }
        } catch { message = error.localizedDescription }
    }

    // MARK: - What the window shows

    var rows: [Row] {
        var known = peers.map { (id: $0.id, name: $0.name) }
        for transfer in transfers where !known.contains(where: { $0.id == transfer.peerID }) { known.append((transfer.peerID, transfer.peerName)) }
        return known.map { mac in
            Row(id: mac.id, name: mac.name, isPaired: store?.isPaired(mac.id) ?? false, transfers: transfers.filter { $0.peerID == mac.id })
        }
    }

    var hasPeers: Bool { !peers.isEmpty }
    var isBusy: Bool { transfers.contains(where: \.isActive) }
    var isMoving: Bool { transfers.contains { $0.state == .moving } }

    /// What is finished has been seen once the window closes.
    func windowClosed() {
        isWindowOpen = false
        transfers.removeAll { !$0.isActive }
        waiting = []
        message = nil
    }

    // MARK: - Sending

    func send(_ urls: [URL], to id: String) {
        guard let node, let peer = peers.first(where: { $0.id == id }) else { return message = "That Mac is not nearby any more." }
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        message = nil
        waiting = []
        transfers.removeAll { $0.peerID == id && !$0.isActive }
        Task { await node.send(files, to: peer) }
    }

    /// Dropped on the menu bar icon. With one Mac around there is nothing to choose.
    func drop(_ urls: [URL]) {
        if peers.count == 1 { send(urls, to: peers[0].id) } else { waiting = urls }
    }

    func choose(_ row: Row) {
        if !waiting.isEmpty { return send(waiting, to: row.id) }
        let panel = NSOpenPanel()
        panel.message = "Send to \(row.name)"
        panel.prompt = "Send"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        send(panel.urls, to: row.id)
        onNeedsWindow()
    }

    func cancel(_ row: Row) {
        for transfer in transfers where transfer.peerID == row.id && transfer.isActive {
            Task { await node?.cancel(transfer.id) }
        }
        if pinAsked?.peerID == row.id { enter(nil) }
    }

    func isPaired(_ row: Row) -> Bool { store?.isPaired(row.id) ?? false }

    func unpair(_ row: Row) {
        do { try store?.forget(row.id) } catch { message = error.localizedDescription }
        objectWillChange.send()
    }

    // MARK: - PIN

    /// The answer to a Mac that wants to pair.
    func answer(_ request: PairRequest, allow: Bool) {
        pairRequest = nil
        Task { await node?.answer(request.transfer, allow: allow) }
    }

    private func askPIN(_ peer: Device, isRetry: Bool) async -> String? {
        enter(nil)
        return await withCheckedContinuation {
            answer = $0
            pinAsked = PINAsked(peerID: peer.id, name: peer.name, isRetry: isRetry)
            onNeedsWindow()
        }
    }

    func enter(_ pin: String?) {
        pinAsked = nil
        answer?.resume(returning: pin)
        answer = nil
    }

    // MARK: - Received files

    nonisolated static var folder: URL {
        UserDefaults.standard.string(forKey: "folder").map { URL(filePath: $0) } ?? .homeDirectory.appending(path: "Catapult")
    }

    func openFolder() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Self.folder)
    }

    func changeFolder() {
        let panel = NSOpenPanel()
        panel.message = "Choose where received files go"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { UserDefaults.standard.set(url.path, forKey: "folder") }
    }

    func reveal(_ urls: [URL]) { NSWorkspace.shared.activateFileViewerSelecting(urls) }

    // MARK: - News from the network

    private func handle(_ found: Node.Discovery) {
        switch found {
        case .peers(let new):
            peers = new
            isNetworkDenied = false
        case .notAllowed: isNetworkDenied = true
        }
    }

    private func handle(_ event: TransferEvent) {
        if pinShown?.transfer == event.transfer { pinShown = nil }
        if pairRequest?.transfer == event.transfer { pairRequest = nil }
        var transfer = transfers.first { $0.id == event.transfer }
            ?? Transfer(id: event.transfer, peerID: event.peerID, peerName: event.peerName, isIncoming: event.isIncoming)
        switch event.step {
        case .showPIN(let pin):
            pinShown = PINShown(transfer: event.transfer, name: event.peerName, pin: pin)
            onNeedsWindow()
        case .wantsToPair:
            pairRequest = PairRequest(transfer: event.transfer, name: event.peerName)
            onNeedsWindow()
        case .waiting: transfer.state = .waiting
        case .paired: break
        case .leftOut(let links): transfer.leftOut = links
        case .started(let title, _, let bytes):
            transfer.title = title
            transfer.total = bytes
            transfer.state = .moving
        case .progress(let bytes): transfer.moved = bytes
        case .finished(let urls):
            transfer.state = .done
            transfer.received = urls
            if event.isIncoming { NSSound(named: "Glass")?.play() }
        case .failed(.cancelled):
            transfers.removeAll { $0.id == event.transfer }
            return
        case .failed(let error): transfer.state = .failed(error.localizedDescription)
        }
        if !event.isIncoming, !transfer.isActive || transfer.state == .moving, pinAsked?.peerID == event.peerID { enter(nil) }
        transfers.removeAll { $0.id == event.transfer || ($0.peerID == event.peerID && !$0.isActive) }
        transfers.append(transfer)
    }

    private func readLoginItem() {
        let isOn = SMAppService.mainApp.status == .enabled
        if autoLaunch != isOn { autoLaunch = isOn }
    }

    /// Makes macOS do what the icon says, and then the icon say what is true.
    private func updateLoginItem() {
        let service = SMAppService.mainApp, isWanted = autoLaunch
        guard isWanted != (service.status == .enabled) else { return }
        do {
            if isWanted { try service.register() } else { try service.unregister() }
        } catch { NSLog("Catapult could not change the login item: %@", error.localizedDescription) }
        guard isWanted != (service.status == .enabled) else { return }
        // Once turned off in System Settings, it can only be allowed again there.
        message = isWanted ? "Allow Catapult in System Settings → General → Login Items." : "Could not turn Auto-launch off."
        // After this change is done, so that the window notices the second one.
        Task { readLoginItem() }
    }
}
