import CryptoKit
import Foundation
import Network
import Testing
@testable import CatapultCore

/// Two complete Macs on localhost, each with its own key, folder and pairing.
private final class Mac: @unchecked Sendable {
    let root: URL, inboxFolder: URL, store: DeviceStore, node: Node
    var events: AsyncStream<TransferEvent>.Iterator
    private let lock = NSLock()
    private var answers: [String?] = []
    private(set) var asked = 0

    init(_ name: String, freeSpace: Int64? = nil) throws {
        root = FileManager.default.temporaryDirectory.appending(path: "catapult-test-" + UUID().uuidString)
        inboxFolder = root.appending(path: "inbox")
        try FileManager.default.createDirectory(at: inboxFolder, withIntermediateDirectories: true)
        store = try DeviceStore(folder: root.appending(path: "store"), key: .init())
        let folder = inboxFolder
        nonisolated(unsafe) var next: @Sendable () async -> String? = { nil }
        node = Node(store: store, name: name, inbox: {
            var inbox = Inbox(folder: folder)
            if let freeSpace { inbox.freeSpace = { _ in freeSpace } }
            return inbox
        }, askPIN: { _, _ in await next() })
        events = node.events.makeAsyncIterator()
        next = { [weak self] in
            // The PIN appears on the other Mac a moment before or after the question.
            for _ in 0..<500 {
                if let self, let answer = self.takeAnswer() { return answer }
                try? await Task.sleep(for: .milliseconds(10))
            }
            return nil
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func takeAnswer() -> String?? {
        lock.withLock { answers.isEmpty ? nil : { asked += 1; return .some(answers.removeFirst()) }() }
    }
    func type(_ pins: String?...) { lock.withLock { answers += pins } }

    func peer(port: UInt16) -> Peer { Peer(id: store.id, name: "Receiver", port: port) }

    func file(_ path: String, _ data: Data) throws -> URL {
        let url = root.appending(path: "outbox").appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    var inboxNames: [String] { (try? FileManager.default.contentsOfDirectory(atPath: inboxFolder.path).sorted()) ?? [] }
    func received(_ path: String) throws -> Data { try Data(contentsOf: inboxFolder.appending(path: path)) }

    /// Waits until another Mac wants to pair.
    func request() async -> UUID? {
        while let event = await events.next() { if case .wantsToPair = event.step { return event.transfer } }
        return nil
    }

    /// Lets the other Mac pair and waits for the next PIN.
    func pin() async -> String? {
        while let event = await events.next() {
            if case .wantsToPair = event.step { await node.answer(event.transfer, allow: true) }
            if case .showPIN(let pin) = event.step { return pin }
            if case .failed = event.step { return nil }
        }
        return nil
    }

    /// Waits until the current transfer is over.
    func end() async -> Result<[URL], CatapultError> {
        while let event = await events.next() {
            if case .finished(let urls) = event.step { return .success(urls) }
            if case .failed(let error) = event.step { return .failure(error) }
        }
        return .failure(.interrupted)
    }

    /// Waits until some bytes have moved.
    func moving() async -> UUID? {
        while let event = await events.next() {
            if case .progress = event.step { return event.transfer }
            if case .failed = event.step { return nil }
        }
        return nil
    }
}

private func introduce(_ a: Mac, _ b: Mac) throws {
    try a.store.pair(Device(name: "B", key: b.store.key.publicKey.rawRepresentation))
    try b.store.pair(Device(name: "A", key: a.store.key.publicKey.rawRepresentation))
}

private func random(_ count: Int) -> Data {
    var data = Data(count: count)
    data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, count) }
    return data
}

/// A large file made of random data, with its hash.
private func bigFile(_ mac: Mac, megabytes: Int) throws -> (URL, SHA256.Digest) {
    let url = try mac.file("big.bin", Data())
    let handle = try FileHandle(forWritingTo: url)
    var hash = SHA256()
    for _ in 0..<megabytes / 16 {
        let block = random(16 << 20)
        hash.update(data: block)
        try handle.write(contentsOf: block)
    }
    try handle.close()
    return (url, hash.finalize())
}

private func hash(_ url: URL) throws -> SHA256.Digest {
    let handle = try FileHandle(forReadingFrom: url)
    var hash = SHA256()
    while let data = try handle.read(upToCount: 16 << 20), !data.isEmpty { hash.update(data: data) }
    return hash.finalize()
}

@Suite(.serialized, .timeLimit(.minutes(2))) struct TransferTests {
    @Test func pairsOnceAndSendsAFolder() async throws {
        let a = try Mac("A"), b = try Mac("B")
        let port = try await b.node.startLocal()
        let nested = random(3_000_000)
        _ = try a.file("Trip/photos/one.bin", nested)
        _ = try a.file("Trip/empty.txt", Data())
        _ = try a.file("Trip/Ünïcode – файл 🎯.txt", Data("привет".utf8))
        let tool = try a.file("Trip/run.sh", Data("#!/bin/sh\n".utf8))
        chmod(tool.path, 0o755)
        let old = Date(timeIntervalSince1970: 1_000_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: tool.path)
        let trip = a.root.appending(path: "outbox/Trip")
        try FileManager.default.createDirectory(at: trip.appending(path: "nothing here"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: trip.appending(path: "link").path, withDestinationPath: "photos/one.bin")

        await a.node.send([trip], to: b.peer(port: port))
        a.type(await b.pin())
        #expect(try await b.end().get().map(\.lastPathComponent) == ["Trip"])
        _ = try await a.end().get()

        #expect(try b.received("Trip/photos/one.bin") == nested)
        #expect(try b.received("Trip/link") == nested)
        #expect(try b.received("Trip/empty.txt").isEmpty)
        #expect(try b.received("Trip/Ünïcode – файл 🎯.txt") == Data("привет".utf8))
        let copy = b.inboxFolder.appending(path: "Trip/run.sh").path
        #expect(FileManager.default.isExecutableFile(atPath: copy))
        #expect(try FileManager.default.attributesOfItem(atPath: copy)[.modificationDate] as? Date == old)
        #expect(try FileManager.default.contentsOfDirectory(atPath: b.inboxFolder.path + "/Trip/nothing here").isEmpty)

        // The second time no PIN is asked, and what is already there is kept.
        await a.node.send([trip], to: b.peer(port: port))
        _ = try await a.end().get()
        _ = try await b.end().get()
        #expect(a.asked == 1)
        #expect(b.inboxNames == ["Trip", "Trip 2"])
    }

    @Test func sendsALargeFile() async throws {
        let a = try Mac("A"), b = try Mac("B")
        try introduce(a, b)
        let port = try await b.node.startLocal()
        let (url, digest) = try bigFile(a, megabytes: 1024)
        let start = ContinuousClock.now
        await a.node.send([url], to: b.peer(port: port))
        _ = try await a.end().get()
        let time = ContinuousClock.now - start
        print("1 GB in \(time), \(Int(1024 / (Double(time.components.seconds) + Double(time.components.attoseconds) / 1e18))) MB/s")
        _ = try await b.end().get()
        #expect(try hash(b.inboxFolder.appending(path: "big.bin")) == digest)
    }

    @Test func sendsManySmallFiles() async throws {
        let a = try Mac("A"), b = try Mac("B")
        try introduce(a, b)
        let port = try await b.node.startLocal()
        for i in 0..<3000 { _ = try a.file("many/\(i % 30)/\(i).txt", Data("\(i)".utf8)) }
        await a.node.send([a.root.appending(path: "outbox/many")], to: b.peer(port: port))
        _ = try await b.end().get()
        #expect(try b.received("many/29/2999.txt") == Data("2999".utf8))
    }

    @Test(arguments: [true, false]) func cancelLeavesNothing(bySender: Bool) async throws {
        let a = try Mac("A"), b = try Mac("B")
        try introduce(a, b)
        let port = try await b.node.startLocal()
        let (url, _) = try bigFile(a, megabytes: 1024)
        await a.node.send([url], to: b.peer(port: port))
        let one = bySender ? a : b, other = bySender ? b : a
        await one.node.cancel(try #require(await one.moving()))
        #expect(await one.end() == .failure(.cancelled))
        #expect(await other.end() == .failure(.interrupted))
        #expect(b.inboxNames.isEmpty)
        // Both still work.
        await a.node.send([try a.file("after.txt", Data("ok".utf8))], to: b.peer(port: port))
        _ = try await b.end().get()
        #expect(try b.received("after.txt") == Data("ok".utf8))
    }

    @Test func wrongPINSendsNothing() async throws {
        let a = try Mac("A"), b = try Mac("B")
        let port = try await b.node.startLocal()
        let url = try a.file("secret.txt", Data("secret".utf8))
        for _ in 0..<3 {
            await a.node.send([url], to: b.peer(port: port))
            let pin = try #require(await b.pin())
            let wrong = pin == "000000" ? "111111" : "000000"
            a.type(wrong, wrong, wrong)
            #expect(await a.end() == .failure(.wrongPIN))
            #expect(await b.end() == .failure(.wrongPIN))
        }
        #expect(a.store.paired.isEmpty && b.store.paired.isEmpty && b.inboxNames.isEmpty)
        // After that, guessing is paused.
        await a.node.send([url], to: b.peer(port: port))
        #expect(await a.end() == .failure(.refused(CatapultError.pairingPaused.localizedDescription)))
    }

    @Test func aTypoCanBeCorrected() async throws {
        let a = try Mac("A"), b = try Mac("B")
        let port = try await b.node.startLocal()
        await a.node.send([try a.file("x.txt", Data("x".utf8))], to: b.peer(port: port))
        let pin = try #require(await b.pin())
        a.type(pin == "000000" ? "111111" : "000000", pin)
        _ = try await b.end().get()
        #expect(b.inboxNames == ["x.txt"])
        #expect(a.store.isPaired(b.store.id) && b.store.isPaired(a.store.id))
    }

    @Test func closingThePINQuestionCancels() async throws {
        let a = try Mac("A"), b = try Mac("B")
        let port = try await b.node.startLocal()
        a.type(nil)
        await a.node.send([try a.file("x.txt", Data("x".utf8))], to: b.peer(port: port))
        _ = await b.pin()
        #expect(await a.end() == .failure(.cancelled))
        #expect(await b.end() == .failure(.interrupted))
    }

    private func greet(_ mac: Mac, port: UInt16) async throws -> (wire: Wire, channel: SecureChannel) {
        let wire = Wire(NWConnection(host: "127.0.0.1", port: .init(rawValue: port)!, using: .tcp))
        try await wire.open()
        return (wire, try await Handshake(store: mac.store, name: "A").greet(wire, isSender: true).channel)
    }

    /// Hanging up at any moment is a try like a wrong PIN: after three, pairing is paused.
    @Test(arguments: ["unanswered", "PIN shown", "one guess"]) func brokenOffTriesCount(moment: String) async throws {
        let b = try Mac("B")
        let port = try await b.node.startLocal()
        for _ in 0..<3 {
            let (wire, channel) = try await greet(try Mac("A"), port: port)   // a new identity each time does not help
            if moment == "unanswered" { _ = try #require(await b.request()) } else {
                _ = try #require(await b.pin())
                #expect(try await channel.receive(.reply, as: Reply.self).problem == nil)
                if moment == "one guess" {
                    try await channel.send(.pin, try PINExchange(pin: "000000", session: Data()).share)
                    #expect(try await channel.receive(.pin).count == 64)
                }
            }
            wire.close()
            #expect(await b.end() == .failure(.interrupted))
        }
        let (wire, channel) = try await greet(try Mac("A"), port: port)
        #expect(try await channel.receive(.reply, as: Reply.self).problem == CatapultError.pairingPaused.localizedDescription)
        wire.close()
    }

    @Test func nobodyPairsWithoutAYes() async throws {
        let a = try Mac("A"), b = try Mac("B")
        let port = try await b.node.startLocal()
        await a.node.send([try a.file("x.txt", Data("x".utf8))], to: b.peer(port: port))
        await b.node.answer(try #require(await b.request()), allow: false)
        #expect(await a.end() == .failure(.refused(CatapultError.declined.localizedDescription)))
        #expect(await b.end() == .failure(.cancelled))
        #expect(a.asked == 0 && a.store.paired.isEmpty && b.store.paired.isEmpty && b.inboxNames.isEmpty)
        // A guess sent before the answer ends the try.
        let (wire, channel) = try await greet(a, port: port)
        _ = try #require(await b.request())
        try await channel.send(.pin, Data(count: 32))
        #expect(await b.end() == .failure(.cancelled))
        wire.close()
    }

    /// Many silent connections neither pile up nor stop Macs for good.
    @Test func silentConnectionsAreLimited() async throws {
        let a = try Mac("A"), b = try Mac("B")
        try introduce(a, b)
        let port = try await b.node.startLocal()
        var wires: [Wire] = []
        for _ in 0..<40 {
            let wire = Wire(NWConnection(host: "127.0.0.1", port: .init(rawValue: port)!, using: .tcp))
            try await wire.open()
            wires.append(wire)
        }
        var refused = 0
        for wire in wires.dropFirst(16) { do { _ = try await withTimeout(.seconds(3)) { try await wire.read(5 + 32) } } catch { refused += 1 } }
        #expect(refused == 24)
        wires.forEach { $0.close() }
        try await Task.sleep(for: .milliseconds(300))
        await a.node.send([try a.file("x.txt", Data("x".utf8))], to: b.peer(port: port))
        _ = try await b.end().get()
        #expect(b.inboxNames == ["x.txt"])
    }

    @Test func marksWhatArrivesForGatekeeper() async throws {
        let a = try Mac("A"), b = try Mac("B")
        try introduce(a, b)
        let port = try await b.node.startLocal()
        let tool = try a.file("App.app/Contents/MacOS/App", Data("#!/bin/sh\n".utf8))
        chmod(tool.path, 0o555)
        await a.node.send([a.root.appending(path: "outbox/App.app")], to: b.peer(port: port))
        _ = try await b.end().get()
        for path in ["App.app", "App.app/Contents/MacOS/App"] {
            #expect(getxattr(b.inboxFolder.appending(path: path).path, "com.apple.quarantine", nil, 0, 0, 0) > 0)
        }
    }

    @Test func leavesOutLinksToTheOutside() async throws {
        let a = try Mac("A"), b = try Mac("B")
        try introduce(a, b)
        let port = try await b.node.startLocal()
        _ = try a.file("Trip/in/a.txt", Data("a".utf8))
        let trip = a.root.appending(path: "outbox/Trip").path
        for (name, target) in [("in/good", "../in/a.txt"), ("in/absolute", "/etc/hosts"), ("in/up", "../../x"), ("in/hidden", "good/../../..")] {
            try FileManager.default.createSymbolicLink(atPath: trip + "/" + name, withDestinationPath: target)
        }
        await a.node.send([URL(filePath: trip)], to: b.peer(port: port))
        var leftOut = 0
        while let event = await a.events.next() {
            if case .leftOut(let links) = event.step { leftOut = links }
            if case .finished = event.step { break }
            if case .failed(let error) = event.step { throw error }
        }
        _ = try await b.end().get()
        #expect(leftOut == 3)
        #expect(try FileManager.default.contentsOfDirectory(atPath: b.inboxFolder.path + "/Trip/in").sorted() == ["a.txt", "good"])
    }

    /// The receiving Mac does not rely on the sender for that.
    @Test(arguments: ["/etc/hosts", "../../x", "a/../../../x", ""]) func refusesLinksToTheOutside(target: String) async throws {
        let a = try Mac("A"), b = try Mac("B")
        try introduce(a, b)
        let port = try await b.node.startLocal()
        let (wire, channel) = try await greet(a, port: port)
        try await channel.send(.begin, json: Begin(title: "x", files: 0, bytes: 0))
        _ = try await channel.receive(.reply)
        try await channel.send(.entry, json: Entry(path: "Trip", kind: .folder))
        try await channel.send(.entry, json: Entry(path: "Trip/link", kind: .link, target: target))
        #expect(try await channel.receive(.reply, as: Reply.self).problem != nil)
        wire.close()
        #expect(await b.end() == .failure(.badData))
        #expect(b.inboxNames.isEmpty)
    }

    /// An impostor cannot get files by saying that no PIN is needed.
    @Test func anImpostorGetsNothing() async throws {
        let a = try Mac("A"), b = try Mac("B"), impostor = try Mac("B")
        try introduce(a, b)
        try impostor.store.pair(Device(name: "A", key: a.store.key.publicKey.rawRepresentation))
        let port = try await impostor.node.startLocal()
        let url = try a.file("secret.txt", Data("secret".utf8))
        // It announces itself as B…
        await a.node.send([url], to: b.peer(port: port))
        #expect(await a.end() == .failure(.insecure))
        _ = await impostor.end()
        // …or as itself, claiming to be paired: then the PIN is asked.
        await a.node.send([url], to: impostor.peer(port: port))
        a.type(nil)
        _ = await impostor.pin()
        #expect(await a.end() == .failure(.cancelled))
        #expect(impostor.inboxNames.isEmpty)
    }

    @Test func saysWhyTheOtherMacRefused() async throws {
        let a = try Mac("A"), b = try Mac("B", freeSpace: 10)
        try introduce(a, b)
        let port = try await b.node.startLocal()
        await a.node.send([try a.file("x.bin", random(5000))], to: b.peer(port: port))
        #expect(await a.end() == .failure(.refused(CatapultError.noSpace.localizedDescription)))
        #expect(await b.end() == .failure(.noSpace))
        #expect(b.inboxNames.isEmpty)
    }

    @Test func sameNamesBothArrive() async throws {
        let a = try Mac("A"), b = try Mac("B")
        try introduce(a, b)
        let port = try await b.node.startLocal()
        let urls = [try a.file("1/a.txt", Data("1".utf8)), try a.file("2/a.txt", Data("2".utf8))]
        await a.node.send(urls, to: b.peer(port: port))
        _ = try await b.end().get()
        #expect(b.inboxNames == ["a 2.txt", "a.txt"])
    }

    @Test(arguments: ["../evil", "/evil", "a/../../evil", "", ".", "a//b"]) func refusesUnsafePaths(path: String) async throws {
        let a = try Mac("A"), b = try Mac("B")
        try introduce(a, b)
        let port = try await b.node.startLocal()
        let wire = Wire(NWConnection(host: "127.0.0.1", port: .init(rawValue: port)!, using: .tcp))
        try await wire.open()
        let channel = try await Handshake(store: a.store, name: "A").greet(wire, isSender: true).channel
        try await channel.send(.begin, json: Begin(title: "x", files: 0, bytes: 0))
        _ = try await channel.receive(.reply)
        try await channel.send(.entry, json: Entry(path: path, kind: .folder))
        #expect(try await channel.receive(.reply, as: Reply.self).problem != nil)
        wire.close()
        #expect(await b.end() == .failure(.unsafePath(path)))
        #expect(b.inboxNames.isEmpty && !FileManager.default.fileExists(atPath: b.root.appending(path: "evil").path))
    }

    /// A link to a folder outside, then a file "through" it.
    @Test func doesNotWriteThroughLinks() async throws {
        let a = try Mac("A"), b = try Mac("B")
        try introduce(a, b)
        let port = try await b.node.startLocal()
        let wire = Wire(NWConnection(host: "127.0.0.1", port: .init(rawValue: port)!, using: .tcp))
        try await wire.open()
        let channel = try await Handshake(store: a.store, name: "A").greet(wire, isSender: true).channel
        try await channel.send(.begin, json: Begin(title: "x", files: 1, bytes: 1))
        _ = try await channel.receive(.reply)
        try await channel.send(.entry, json: Entry(path: "out", kind: .link, target: b.root.path))
        try await channel.send(.entry, json: Entry(path: "out/evil", kind: .file, size: 1))
        _ = try? await channel.receive(.reply)
        wire.close()
        _ = await b.end()
        #expect(b.inboxNames.isEmpty && !FileManager.default.fileExists(atPath: b.root.appending(path: "evil").path))
    }

    /// Every item must lie in a folder that came in the same delivery, not in a link or in nothing.
    @Test(arguments: [Entry.Kind.link, .folder, .file]) func acceptsOnlyItemsInReceivedFolders(kind: Entry.Kind) async throws {
        let a = try Mac("A"), b = try Mac("B")
        try introduce(a, b)
        let port = try await b.node.startLocal()
        let before = try FileManager.default.contentsOfDirectory(atPath: b.root.path).sorted()
        let (wire, channel) = try await greet(a, port: port)
        try await channel.send(.begin, json: Begin(title: "T", files: 0, bytes: 0))
        _ = try await channel.receive(.reply)
        for folder in ["T", "T/d", "T/d/e"] { try await channel.send(.entry, json: Entry(path: folder, kind: .folder)) }
        try await channel.send(.entry, json: Entry(path: "T/d/e/up", kind: .link, target: "../.."))
        if kind == .link {
            try? await channel.send(.entry, json: Entry(path: "T/d/e/up/x", kind: .link, target: "../../.."))
            try? await channel.send(.entry, json: Entry(path: "T/x/outside", kind: .link, target: "a"))
        } else {
            try? await channel.send(.entry, json: Entry(path: "T/d/e/up/x", kind: kind))
        }
        try? await channel.send(.end)
        _ = try? await channel.receive(.reply)
        wire.close()
        #expect(await b.end() == .failure(.badData))
        #expect(b.inboxNames.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: b.root.path).sorted() == before)
    }

    @Test func givesUpWhenNobodyAnswers() async throws {
        let a = try Mac("A"), b = try Mac("B")
        await a.node.send([try a.file("x", Data("x".utf8))], to: b.peer(port: 1))
        #expect(await a.end() == .failure(.timedOut))
    }
}

@Suite struct PINExchangeTests {
    /// Computed with an independent implementation (Python integers).
    @Test(arguments: [
        ("ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff", "1e5942dd97c756040d27755f1e5b11349cd47d796c45d07052f7e5b11541c349"),
        ("6e340b9cffb37a989ca544e6bb780a2c78901d3fb33738768511a30617afa01d", "2f69a232b3f34a8b26594e95a9a4a5934d05af6f79d8624b77cca8d266b3fd3b"),
        ("4bf5122f344554c53bde2ebb8cd2b7e3d1600ad631c385a5d7cce23c7785459a", "23b305f79d025b3cb633fbe7ee41fbaf832a96b935186eaf31db1e06aa89b84c"),
        ("dbc1b4c900ffe48d575b5da5c638040125f65db0fe3e24494b76ea986457d986", "074ef62b9225b194fd56c260857cc36e88a771ec7a2df68f22e97eb90b073974"),
        ("084fed08b978af4d7d196a7446a86b58009e636b611db16211b65a9aadff29c5", "f0f03e43ca8c9c98f913ffa45a6c6fcac82e57bd370f2f6c552212f556b52722"),
    ]) func mapsToTheCurve(input: String, point: String) {
        let bytes = Data(stride(from: 0, to: 64, by: 2).map { UInt8(input.dropFirst($0).prefix(2), radix: 16)! })
        let result = Field.elligator2(bytes)
        #expect(result.map { String(format: "%02x", $0) }.joined() == point)
        #expect(Field.isOnCurve(Field(result)))
    }

    @Test func agreesOnlyOnTheSamePINAndSession() throws {
        let session = Data("one".utf8)
        func keys(_ a: String, _ b: String, _ other: Data) throws -> Bool {
            let x = try PINExchange(pin: a, session: session), y = try PINExchange(pin: b, session: other)
            return try x.key(with: y.share, senderShare: x.share, receiverShare: y.share, session: session)
                == y.key(with: x.share, senderShare: x.share, receiverShare: y.share, session: other)
        }
        #expect(try keys("1234", "1234", session))
        #expect(try !keys("1234", "1235", session))
        #expect(try !keys("1234", "1234", Data("two".utf8)))
    }

    @Test func refusesATrivialShare() throws {
        let exchange = try PINExchange(pin: "1234", session: Data())
        #expect(throws: CatapultError.insecure) {
            try exchange.key(with: Data(count: 32), senderShare: exchange.share, receiverShare: Data(count: 32), session: Data())
        }
    }
}

@Suite struct StoreTests {
    @Test func remembersPairedMacs() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "catapult-store-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let key = Curve25519.Signing.PrivateKey()
        let first = try DeviceStore(folder: folder, key: key), friend = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        try first.pair(Device(name: "Old", key: friend))
        try first.pair(Device(name: "New", key: friend))
        let second = try DeviceStore(folder: folder, key: key)
        #expect(second.id == first.id && second.paired.map(\.name) == ["New"])
        let mode = try FileManager.default.attributesOfItem(atPath: folder.appending(path: "paired.json").path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        try second.forget(Device.id(of: friend))
        #expect(try DeviceStore(folder: folder, key: key).paired.isEmpty)
    }
}
