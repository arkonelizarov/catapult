import Foundation

extension Data {
    /// Collects an answer from the network and stops as soon as it is longer than it may be.
    public init<Bytes: AsyncSequence>(_ bytes: Bytes, limit: Int) async throws where Bytes.Element == UInt8 {
        self.init()
        for try await byte in bytes {
            guard count < limit else { throw CatapultError.file("The answer is too long.") }
            append(byte)
        }
    }
}

/// The newest release, as GitHub describes it.
public struct Release: Equatable, Sendable {
    public let version: Version
    public let zip: URL
    public let size: Int
    /// Catapult is about 1 MB. Anything far larger is not Catapult.
    public static let maxSize = 50_000_000

    public init(json: Data) throws {
        struct Asset: Decodable { let name: String; let size: Int; let browser_download_url: URL }
        struct Body: Decodable { let tag_name: String; let assets: [Asset] }
        let body = try JSONDecoder().decode(Body.self, from: json)
        guard let version = Version(body.tag_name), let asset = body.assets.first(where: { $0.name == "Catapult.zip" }),
              asset.browser_download_url.scheme == "https" else { throw CatapultError.file("The release has no Catapult.zip.") }
        guard (1...Self.maxSize).contains(asset.size) else { throw CatapultError.file("The download has a wrong size.") }
        self.version = version
        zip = asset.browser_download_url
        size = asset.size
    }

    /// Read from the disk every time. `Bundle` remembers its first answer for a path.
    public static func version(of app: URL) -> Version? { info(of: app, "CFBundleShortVersionString").flatMap(Version.init) }
    public static func identifier(of app: URL) -> String? { info(of: app, "CFBundleIdentifier") }

    private static func info(of app: URL, _ key: String) -> String? {
        guard let data = try? Data(contentsOf: app.appending(path: "Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return info[key] as? String
    }
}
