import Foundation

/// Where settings are kept. Tests use one in memory.
public protocol Settings: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
}
extension UserDefaults: Settings {}

/// Until version 0.3.0 Catapult had another bundle identifier, so to macOS this is a new app without any settings.
/// Takes over what the former one left. Nothing old is removed before the new can be read, and what is cut off
/// is finished at the next start.
public struct FormerName {
    public static let identifier = "com.arkonelizarov.catapult"

    private let settings: any Settings, former: [String: Any]
    private let list: URL, formerList: URL

    /// `former` are the settings under the former name. Both folders may hold a list of paired Macs.
    public init(settings: any Settings, former: [String: Any], folder: URL, formerFolder: URL) {
        (self.settings, self.former) = (settings, former)
        list = folder.appending(path: "paired.json")
        formerList = formerFolder.appending(path: "paired.json")
    }

    /// The former Catapult was used on this Mac, and not everything is taken over yet.
    public var isDue: Bool {
        settings.object(forKey: "tookOver") == nil && (!former.isEmpty || FileManager.default.fileExists(atPath: formerList.path))
    }

    /// Whether the former Catapult opened at login. nil if it did not write that down, as before version 0.2.3.
    public var autoLaunch: Bool? { former["autoLaunch"] as? Bool }

    /// What has been chosen under the new name stays.
    public func takeSettings() {
        guard isDue else { return }
        for key in ["autoUpdate", "shortcut", "folder"] where settings.object(forKey: key) == nil {
            if let value = former[key] { settings.set(value, forKey: key) }
        }
    }

    public func takeList() throws {
        guard isDue, FileManager.default.fileExists(atPath: formerList.path), !FileManager.default.fileExists(atPath: list.path) else { return }
        let data = try Data(contentsOf: formerList)
        try FileManager.default.createDirectory(at: list.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: list, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: list.path)
        guard try Data(contentsOf: list) == data else {
            try? FileManager.default.removeItem(at: list)   // so that the next start tries again
            throw CatapultError.file("The list of paired Macs could not be taken over.")
        }
    }

    /// Call this once everything new has been read. `removeOthers` removes what is not in the folder.
    public func finish(removeOthers: () -> Void) {
        guard isDue else { return }
        for key in ["autoUpdate", "shortcut", "folder"] where former[key] != nil && settings.object(forKey: key) == nil { return }
        guard !FileManager.default.fileExists(atPath: formerList.path) || FileManager.default.fileExists(atPath: list.path) else { return }
        settings.set(true, forKey: "tookOver")
        // What stays behind does no harm: it is not looked at again.
        try? FileManager.default.removeItem(at: formerList)
        let folder = formerList.deletingLastPathComponent()
        if (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true { try? FileManager.default.removeItem(at: folder) }
        removeOthers()
    }
}
