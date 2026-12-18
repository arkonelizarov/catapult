import Foundation
import Network

/// Another Mac on the network with Catapult open.
public struct Peer: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    let endpoint: NWEndpoint

    public init(id: String, name: String, host: String = "127.0.0.1", port: UInt16 = 0) {
        self.init(id: id, name: name, endpoint: .hostPort(host: .init(host), port: .init(rawValue: port)!))
    }

    init(id: String, name: String, endpoint: NWEndpoint) {
        self.id = id
        self.name = name
        self.endpoint = endpoint
    }
}

/// Something happened to a transfer.
public struct TransferEvent: Sendable {
    public enum Step: Sendable {
        /// Show this PIN until the next event of this transfer.
        case showPIN(String)
        case paired
        case started(title: String, files: Int, bytes: Int64)
        case progress(Int64)
        case finished([URL])
        case failed(CatapultError)
    }

    public let transfer: UUID
    public let peerID: String
    public let peerName: String
    public let isIncoming: Bool
    public let step: Step
}

/// This Mac on the network: finds the others, sends to them and receives from them.
public actor Node {
    public static let service = "_catapult._tcp"

    public enum Discovery: Sendable { case peers([Peer]), notAllowed }

    /// Each stream is for one reader.
    public nonisolated let events: AsyncStream<TransferEvent>
    public nonisolated let discovery: AsyncStream<Discovery>
    private let emit: AsyncStream<TransferEvent>.Continuation
    private let emitDiscovery: AsyncStream<Discovery>.Continuation

    private let store: DeviceStore
    private let name: String
    private let inbox: @Sendable () -> Inbox
    private let askPIN: @Sendable (_ peer: Device, _ attempt: Int) async -> String?

    private var listener: NWListener?
    private var browser: NWBrowser?
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var isPairing = false
    private var failedPairings = 0
    private var pairingPausedUntil = ContinuousClock.now

    public init(store: DeviceStore, name: String, folder: @escaping @Sendable () -> URL,
                askPIN: @escaping @Sendable (_ peer: Device, _ attempt: Int) async -> String?) {
        self.init(store: store, name: name, inbox: { Inbox(folder: folder()) }, askPIN: askPIN)
    }

    init(store: DeviceStore, name: String, inbox: @escaping @Sendable () -> Inbox,
         askPIN: @escaping @Sendable (_ peer: Device, _ attempt: Int) async -> String?) {
        self.store = store
        self.name = name
        self.inbox = inbox
        self.askPIN = askPIN
        (events, emit) = AsyncStream.makeStream()
        (discovery, emitDiscovery) = AsyncStream.makeStream()
    }

    // MARK: - Network

    /// Starts receiving and looking for other Macs. Starts again by itself if the network drops it.
    public func start() {
        Inbox.clean(inbox().folder)
        startListener()
        startBrowser()
    }

    private func startListener() {
        listener?.cancel()
        guard let listener = try? NWListener(using: Wire.parameters(peerToPeer: true)) else { return retry { await $0.startListener() } }
        listener.service = .init(name: name, type: Self.service, txtRecord: NWTXTRecord(["id": store.id]))
        listener.newConnectionHandler = { [weak self] connection in Task { await self?.accept(connection) } }
        listener.stateUpdateHandler = { [weak self] state in
            if case .failed = state { Task { await self?.retry { await $0.startListener() } } }
        }
        listener.start(queue: Wire.queue)
        self.listener = listener
    }

    private func startBrowser() {
        browser?.cancel()
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.service, domain: nil), using: parameters)
        let ownID = store.id, output = emitDiscovery
        browser.browseResultsChangedHandler = { results, _ in
            var peers: [String: Peer] = [:]
            for result in results {
                guard case .service(let name, _, _, _) = result.endpoint, case .bonjour(let record) = result.metadata,
                      let id = record["id"], id != ownID else { continue }
                peers[id] = Peer(id: id, name: Handshake.clean(name), endpoint: result.endpoint)
            }
            output.yield(.peers(peers.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }))
        }
        browser.stateUpdateHandler = { [weak self] state in
            switch state {
            case .waiting(.dns(let code)) where code == -65570: output.yield(.notAllowed)   // kDNSServiceErr_PolicyDenied
            case .failed: Task { await self?.retry { await $0.startBrowser() } }
            default: break
            }
        }
        browser.start(queue: Wire.queue)
        self.browser = browser
    }

    private func retry(_ action: @escaping @Sendable (Node) async -> Void) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if let self { await action(self) }
        }
    }

    /// Receives on this Mac only, without Bonjour. For tests.
    func startLocal() async throws -> UInt16 {
        let parameters = Wire.parameters(peerToPeer: false)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in Task { await self?.accept(connection) } }
        self.listener = listener
        let (states, output) = AsyncStream<NWListener.State>.makeStream()
        listener.stateUpdateHandler = { output.yield($0) }
        listener.start(queue: Wire.queue)
        for await state in states {
            if case .ready = state { return listener.port!.rawValue }
            if case .failed(let error) = state { throw error }
        }
        throw CatapultError.interrupted
    }

    public func stop() {
        listener?.cancel()
        browser?.cancel()
        tasks.values.forEach { $0.cancel() }
    }

    // MARK: - Transfers

    /// Follow it in `events`.
    @discardableResult
    public func send(_ urls: [URL], to peer: Peer) -> UUID {
        let id = UUID()
        run(id, peer.id, peer.name, isIncoming: false) { [store, name, askPIN] report in
            let wire = Wire(NWConnection(to: peer.endpoint, using: Wire.parameters(peerToPeer: true)))
            defer { wire.close() }
            // Listed before connecting, so that an unreadable file shows up at once.
            let outbox = try Outbox(urls)
            let handshake = Handshake(store: store, name: name)
            let greeting = try await withTimeout(.seconds(12)) {
                try await wire.open()
                return try await handshake.greet(wire, isSender: true)
            }
            guard greeting.peer.id == peer.id else { throw CatapultError.insecure }
            if greeting.needsPIN {
                // Also says so if the other Mac has paused pairing.
                if let problem = try await withTimeout(.seconds(12), { try await greeting.channel.receive(.reply, as: Reply.self) }).problem {
                    throw CatapultError.refused(problem)
                }
                try await handshake.enterPIN(greeting, ask: askPIN)
                report(.paired)
            } else { try store.pair(greeting.peer) }
            report(.started(title: outbox.begin.title, files: outbox.begin.files, bytes: outbox.begin.bytes))
            let meter = Meter(total: outbox.begin.bytes) { report(.progress($0)) }
            try await outbox.send(over: greeting.channel) { meter.update($0) }
            return []
        }
        return id
    }

    private func accept(_ connection: NWConnection) async {
        let wire = Wire(connection)
        let handshake = Handshake(store: store, name: name)
        // Silent until the other side has shown who it is.
        guard let greeting = try? await withTimeout(.seconds(12), {
            try await wire.open()
            return try await handshake.greet(wire, isSender: false)
        }) else { return wire.close() }

        run(UUID(), greeting.peer.id, greeting.peer.name, isIncoming: true) { [store, inbox] report in
            defer { wire.close() }
            let channel = greeting.channel
            if greeting.needsPIN {
                guard await self.beginPairing() else {
                    try? await channel.send(.reply, json: Reply(problem: CatapultError.pairingPaused.localizedDescription))
                    try? await withTimeout(.seconds(5)) { _ = try await channel.receive() }
                    throw CatapultError.pairingPaused
                }
                do {
                    try await channel.send(.reply, json: Reply(problem: nil))
                    let pin = Handshake.newPIN()
                    report(.showPIN(pin))
                    try await withTimeout(.seconds(180)) { try await handshake.checkPIN(greeting, pin: pin) }
                    await self.endPairing(isWrong: false)
                } catch {
                    await self.endPairing(isWrong: error as? CatapultError == .wrongPIN)
                    throw error
                }
                report(.paired)
            } else { try store.pair(greeting.peer) }
            let meter = Meter { report(.progress($0)) }
            return try await inbox().receive(from: channel, began: {
                meter.total = $0.bytes
                report(.started(title: Handshake.clean($0.title), files: $0.files, bytes: $0.bytes))
            }, progress: { meter.update($0) })
        }
    }

    public func cancel(_ transfer: UUID) { tasks[transfer]?.cancel() }

    private func run(_ id: UUID, _ peerID: String, _ peerName: String, isIncoming: Bool,
                     _ body: @escaping @Sendable (_ report: @escaping @Sendable (TransferEvent.Step) -> Void) async throws -> [URL]) {
        let emit = emit
        let report: @Sendable (TransferEvent.Step) -> Void = {
            emit.yield(TransferEvent(transfer: id, peerID: peerID, peerName: peerName, isIncoming: isIncoming, step: $0))
        }
        tasks[id] = Task {
            // The Mac does not fall asleep in the middle of a transfer.
            let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Sending files between Macs")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do { report(.finished(try await body(report))) } catch {
                report(.failed(Task.isCancelled ? .cancelled : error as? CatapultError ?? .file(error.localizedDescription)))
            }
            tasks[id] = nil
        }
    }

    // MARK: - Pairing

    /// One at a time, and after three failed pairings in a row a minute's pause, so that PINs cannot be guessed.
    private func beginPairing() -> Bool {
        guard !isPairing, ContinuousClock.now >= pairingPausedUntil else { return false }
        isPairing = true
        return true
    }

    private func endPairing(isWrong: Bool) {
        isPairing = false
        failedPairings = isWrong ? failedPairings + 1 : 0
        if failedPairings >= 3 {
            pairingPausedUntil = .now + .seconds(60)
            failedPairings = 0
        }
    }
}

/// Passes on progress at most 20 times a second, and always the end.
private final class Meter: @unchecked Sendable {
    var total: Int64
    private var last = ContinuousClock.now - .seconds(1)
    private let report: @Sendable (Int64) -> Void

    init(total: Int64 = 0, report: @escaping @Sendable (Int64) -> Void) {
        self.total = total
        self.report = report
    }

    func update(_ bytes: Int64) {
        let now = ContinuousClock.now
        guard bytes >= total || now - last > .milliseconds(50) else { return }
        last = now
        report(bytes)
    }
}
