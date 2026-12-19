import Foundation

/// What the user has chosen. A setting that cannot be read counts as not chosen, and the others stay.
public struct Choices {
    private let settings: any Settings
    public init(_ settings: any Settings) { self.settings = settings }

    public var autoUpdate: Bool {
        get { settings.object(forKey: "autoUpdate") as? Bool ?? true }
        nonmutating set { settings.set(newValue, forKey: "autoUpdate") }
    }

    /// Where received files go.
    public var folder: URL {
        get {
            guard let path = settings.object(forKey: "folder") as? String, path.hasPrefix("/") else { return .homeDirectory.appending(path: "Catapult") }
            return URL(filePath: path)
        }
        nonmutating set { settings.set(newValue.path, forKey: "folder") }
    }

    /// nil if it is turned off, which is kept as empty data.
    public func shortcut<Shortcut: Decodable>(standard: Shortcut) -> Shortcut? {
        guard let data = settings.object(forKey: "shortcut") as? Data else { return standard }
        return data.isEmpty ? nil : (try? JSONDecoder().decode(Shortcut.self, from: data)) ?? standard
    }

    public func setShortcut(_ new: (some Encodable)?) {
        settings.set(new.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: "shortcut")
    }
}
