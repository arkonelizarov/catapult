import Foundation
import Security

/// Catapult is about to get a new bundle identifier. To macOS that is another app, and it may not read this Mac's key.
/// So before the renamed copy is installed, this one leaves it a second Keychain item that both may read.
/// Without it every Mac would have to be paired again.
public enum KeyHandover {
    static let account = "This Mac"

    /// `app` must have been verified: it gets to read the key. `keychain` is for trying this out elsewhere.
    public static func leaveKey(of old: String, for new: String, readableBy app: URL, in keychain: SecKeychain? = nil) throws {
        func item(_ service: String) -> [CFString: Any] {
            var item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
            if let keychain { item[kSecMatchSearchList] = [keychain] }
            return item
        }
        func key(_ service: String) -> Data? {
            var found: CFTypeRef?
            let status = SecItemCopyMatching(item(service).merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
            return status == errSecSuccess ? found as? Data : nil
        }
        guard let key = key(old), let access = (Legacy() as any AccessMaker).access(for: app, label: new) else { throw problem }
        // Left by an update that did not finish.
        SecItemDelete(item(new) as CFDictionary)
        var copy: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: new, kSecAttrAccount: account,
                                     kSecAttrLabel: new, kSecValueData: key, kSecAttrAccess: access]
        if let keychain { copy[kSecUseKeychain] = keychain }
        guard SecItemAdd(copy as CFDictionary, nil) == errSecSuccess else { throw problem }
        var check: CFTypeRef?
        guard SecItemCopyMatching(item(new).merging([kSecReturnData: true]) { $1 } as CFDictionary, &check) == errSecSuccess,
              check as? Data == key else { throw problem }
    }

    private static let problem = CatapultError.file("The key could not be left for the renamed Catapult.")
}

private protocol AccessMaker { func access(for app: URL, label: String) -> SecAccess? }

/// These calls are deprecated, but nothing else can say which apps may read an item of the login keychain.
/// Called through a protocol, so that the compiler does not warn every time.
private struct Legacy: AccessMaker {
    @available(macOS, deprecated: 10.15)
    func access(for app: URL, label: String) -> SecAccess? {
        var me: SecTrustedApplication?, other: SecTrustedApplication?, access: SecAccess?
        guard SecTrustedApplicationCreateFromPath(nil, &me) == errSecSuccess, let me,
              SecTrustedApplicationCreateFromPath(app.path, &other) == errSecSuccess, let other,
              SecAccessCreate(label as CFString, [me, other] as CFArray, &access) == errSecSuccess else { return nil }
        return access
    }
}
