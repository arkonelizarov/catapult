import AppKit
import Security
import CatapultCore

/// Installs new releases from GitHub by itself. A download is used only if it is signed with the
/// same team's Developer ID, notarized by Apple and newer than this copy; otherwise it is ignored.
@MainActor
final class Updater {
    private let repository: String
    private let team: String
    private let bundleID = Bundle.main.bundleIdentifier ?? ""
    private let current = Version(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") ?? Version("0")!
    private var isRunning = false
    private var clearing: Task<Void, Never>?
    private var isEnabled: @MainActor () -> Bool = { false }
    private var canRestart: @MainActor () -> Bool = { false }
    private var isQuiet: @MainActor () -> Bool = { true }
    /// What the updater is doing, in a few words, or nil when there is nothing to say.
    var onNote: (String?) -> Void = { _ in }

    /// Tells the new copy that an update opened it.
    static let quietly = "--quietly"

    init(repository: String, team: String) {
        self.repository = repository
        self.team = team
    }

    /// Checks a minute after launch and then every hour, while `isEnabled` says so.
    func start(isEnabled: @escaping @MainActor () -> Bool, canRestart: @escaping @MainActor () -> Bool,
               isQuiet: @escaping @MainActor () -> Bool) {
        self.isEnabled = isEnabled
        self.canRestart = canRestart
        self.isQuiet = isQuiet
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            while let self {
                await self.check()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    /// Looks for a newer release right now and installs it.
    func check() async {
        guard !repository.isEmpty, !team.isEmpty, isEnabled(), !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        clearing?.cancel()
        onNote("Checking…")
        let folder = FileManager.default.temporaryDirectory.appending(path: "Catapult-update-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            let release = try await latestRelease()
            if current < release.version {
                onNote("Updating to \(release.version)…")
                let app = try await download(release, to: folder)
                try verify(app, version: release.version)
                // Never in the middle of a transfer, and not if auto-update was turned off meanwhile.
                while isEnabled(), !canRestart() { try await Task.sleep(for: .seconds(1)) }
                // Checked again: it lay in a temporary folder while this waited.
                if isEnabled() { try verify(app, version: release.version); try install(app) }
                onNote(nil)
                return
            }
            onNote("Up to date · \(current)")
        } catch {
            // Tried again at the next check; nothing the user must do.
            NSLog("Catapult update failed: %@", error.localizedDescription)
            onNote("Could not update")
        }
        // The result stays for a moment; a new check does not have to wait for it.
        clearing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.onNote(nil) }
        }
    }

    private struct Release { let version: Version; let zip: URL }

    private func latestRelease() async throws -> Release {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
        // Otherwise an answer up to a minute old may come from the cache.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        // Leaving early, for any reason, also ends the download.
        defer { bytes.task.cancel() }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw CatapultError.file("GitHub did not answer.") }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 1_000_000 else { throw CatapultError.file("GitHub's answer is too long.") }
            data.append(byte)
        }
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        struct Body: Decodable { let tag_name: String; let assets: [Asset] }
        let body = try JSONDecoder().decode(Body.self, from: data)
        guard let version = Version(body.tag_name),
              let zip = body.assets.first(where: { $0.name == "Catapult.zip" })?.browser_download_url,
              zip.scheme == "https" else { throw CatapultError.file("The release has no Catapult.zip.") }
        return Release(version: version, zip: zip)
    }

    private func download(_ release: Release, to folder: URL) async throws -> URL {
        let (file, response) = try await URLSession.shared.download(from: release.zip, delegate: DownloadLimit())
        defer { try? FileManager.default.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw CatapultError.file("The download failed.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(filePath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", file.path, folder.path]
        try unzip.run()
        unzip.waitUntilExit()
        let app = folder.appending(path: "Catapult.app")
        guard unzip.terminationStatus == 0, FileManager.default.fileExists(atPath: app.path) else {
            throw CatapultError.file("The download is not a Catapult app.")
        }
        return app
    }

    /// Same identifier, same team, Developer ID, notarized, every nested part intact, and the version
    /// the release promised.
    private func verify(_ app: URL, version: Version) throws {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let text = "anchor apple generic and identifier \"\(bundleID)\" and certificate leaf[subject.OU] = \"\(team)\""
            + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists and notarized"
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else {
            throw CatapultError.file("Could not check the download.")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else {
            throw CatapultError.file("The download is not signed by Catapult's developer.")
        }
        // Read from the disk: Bundle remembers what it once found at a path.
        let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == bundleID,
              Version(info?["CFBundleShortVersionString"] as? String ?? "") == version else {
            throw CatapultError.file("The download is not the expected version.")
        }
    }

    /// Swaps the app in place and opens the new copy, with its window if it was open.
    private func install(_ app: URL) throws {
        let installed = Bundle.main.bundleURL
        _ = try FileManager.default.replaceItemAt(installed, withItemAt: app)
        // Quitting skips the usual cleanup.
        try? FileManager.default.removeItem(at: app.deletingLastPathComponent())
        let reopen = Process()
        reopen.executableURL = URL(filePath: "/bin/sh")
        reopen.arguments = ["-c", "sleep 2; /usr/bin/open -g \"$0\" --args $1", installed.path, isQuiet() ? Self.quietly : ""]
        try reopen.run()
        NSApp.terminate(nil)
    }
}

/// Stops a download that is far larger than any Catapult.
private final class DownloadLimit: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private static let bytes: Int64 = 50 << 20
    private var watching: NSKeyValueObservation?

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        watching = task.observe(\.countOfBytesReceived) { task, _ in
            if task.countOfBytesReceived > Self.bytes { task.cancel() }
        }
    }
}
