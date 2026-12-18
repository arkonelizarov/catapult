import CryptoKit
import Foundation
import Security

/// This Mac's permanent key, in the login keychain.
public enum MacKey {
    /// Makes a new key if there is none. `replacesUnreadable` also replaces one that this app may not read: the former
    /// Catapult may have left one that is of no use. `keychain` is for trying this out elsewhere.
    static func load(service: String, replacesUnreadable: Bool = false, in keychain: SecKeychain? = nil) throws -> (key: Curve25519.Signing.PrivateKey, isNew: Bool) {
        let item = item(service, in: keychain)
        var found: CFTypeRef?
        let status = SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        if status == errSecSuccess, let data = found as? Data, let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data) { return (key, false) }
        // Otherwise only a missing key is replaced, because a new one means pairing every Mac again. A locked keychain
        // also refuses, but that passes.
        if status != errSecItemNotFound {
            guard replacesUnreadable, (Legacy() as any LockReader).isUnlocked(keychain), SecItemDelete(item as CFDictionary) == errSecSuccess else {
                throw CatapultError.file("Catapult could not read its key from the Keychain.")
            }
        }
        let key = Curve25519.Signing.PrivateKey()
        var new = self.item(service, in: nil).merging([kSecValueData: key.rawRepresentation, kSecAttrLabel: service]) { $1 }
        if let keychain { new[kSecUseKeychain] = keychain }
        guard SecItemAdd(new as CFDictionary, nil) == errSecSuccess else { throw CatapultError.file("Catapult could not save its key in the Keychain.") }
        return (key, true)
    }

    /// Does not read it, so macOS has nothing to ask. False if it could not be removed.
    @discardableResult
    public static func remove(service: String, in keychain: SecKeychain? = nil) -> Bool {
        SecItemDelete(item(service, in: keychain) as CFDictionary) == errSecSuccess
    }

    private static func item(_ service: String, in keychain: SecKeychain?) -> [CFString: Any] {
        var item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "This Mac"]
        if let keychain { item[kSecMatchSearchList] = [keychain] }
        return item
    }
}

private protocol LockReader { func isUnlocked(_ keychain: SecKeychain?) -> Bool }

/// Deprecated, but nothing else tells a locked login keychain from a refusal. Called through a protocol, so that the
/// compiler does not warn every time.
private struct Legacy: LockReader {
    @available(macOS, deprecated: 10.10)
    func isUnlocked(_ keychain: SecKeychain?) -> Bool {
        var status: SecKeychainStatus = 0
        return SecKeychainGetStatus(keychain, &status) == errSecSuccess && status & kSecUnlockStateStatus != 0
    }
}
