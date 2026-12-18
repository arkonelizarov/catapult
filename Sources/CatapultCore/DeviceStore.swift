import CryptoKit
import Foundation
import Security

/// A Mac, known by its permanent public key.
public struct Device: Codable, Hashable, Sendable {
    public var name: String
    let key: Data

    /// A short fingerprint of the key. It is also announced over Bonjour.
    public var id: String { Self.id(of: key) }

    static func id(of key: Data) -> String {
        SHA256.hash(data: key).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

/// This Mac's permanent key, kept in the Keychain, and the Macs it is paired with, in a file.
public final class DeviceStore: @unchecked Sendable {
    private let lock = NSLock()
    private let file: URL
    private var devices: [Device] = []
    let key: Curve25519.Signing.PrivateKey

    public convenience init(folder: URL, keychainService: String) throws {
        try self.init(folder: folder, key: Self.keychainKey(service: keychainService))
    }

    init(folder: URL, key: Curve25519.Signing.PrivateKey) throws {
        self.key = key
        file = folder.appending(path: "paired.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let data = try Data(contentsOf: file)
        if let known = try? JSONDecoder().decode([Device].self, from: data) { devices = known } else {
            // Damaged: set aside, so that Catapult still starts. The Macs need a new PIN.
            let aside = file.appendingPathExtension("damaged")
            try? FileManager.default.removeItem(at: aside)   // an older one, if any
            try FileManager.default.moveItem(at: file, to: aside)
        }
    }

    private static func keychainKey(service: String) throws -> Curve25519.Signing.PrivateKey {
        let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "This Mac"]
        var found: CFTypeRef?
        let status = SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        if status == errSecSuccess, let data = found as? Data { return try .init(rawRepresentation: data) }
        // Only a missing key is replaced: a new one means pairing every Mac again.
        guard status == errSecItemNotFound else { throw CatapultError.file("Catapult could not read its key from the Keychain.") }
        let key = Curve25519.Signing.PrivateKey()
        let new = item.merging([kSecValueData: key.rawRepresentation, kSecAttrLabel: service]) { $1 }
        guard SecItemAdd(new as CFDictionary, nil) == errSecSuccess else { throw CatapultError.file("Catapult could not save its key in the Keychain.") }
        return key
    }

    public var id: String { Device.id(of: key.publicKey.rawRepresentation) }
    public var paired: [Device] { lock.withLock { devices } }

    public func isPaired(_ id: String) -> Bool { paired.contains { $0.id == id } }

    func isPaired(key: Data) -> Bool { paired.contains { $0.key == key } }

    /// Remembers a Mac, or its new name.
    func pair(_ device: Device) throws { try remember(device) }

    /// Takes the new name of a Mac that is still paired. One that was just forgotten stays forgotten.
    func rename(_ device: Device) throws { try remember(device, onlyKnown: true) }

    private func remember(_ device: Device, onlyKnown: Bool = false) throws {
        try lock.withLock {
            if onlyKnown, !devices.contains(where: { $0.key == device.key }) { throw CatapultError.insecure }
            guard !devices.contains(device) else { return }
            devices.removeAll { $0.key == device.key }
            devices.append(device)
            try save()
        }
    }

    public func forget(_ id: String) throws {
        try lock.withLock {
            devices.removeAll { $0.id == id }
            try save()
        }
    }

    private func save() throws {
        try JSONEncoder().encode(devices).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
