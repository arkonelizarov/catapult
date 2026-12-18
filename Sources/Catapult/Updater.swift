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
    /// The next release gets this identifier, so this one must accept it too.
    nonisolated private static let nextID = "co.superdone.catapult"
    private let current = Version(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") ?? Version("0")!
    /// Nothing is kept between requests: no cookies and no cache.
    private let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpCookieStorage = nil
        settings.httpShouldSetCookies = false
        settings.urlCache = nil
        // A download that takes longer is given up, and tried again at the next check.
        settings.timeoutIntervalForResource = 600
        return URLSession(configuration: settings)
    }()
    private var isRunning = false
    private var clearing: Task<Void, Never>?
    private var isEnabled: @MainActor () -> Bool = { false }
    private var canRestart: @MainActor () -> Bool = { false }
    /// What the updater is doing, in a few words, or nil when there is nothing to say.
    var onNote: (String?) -> Void = { _ in }

    /// Called right before the renamed Catapult takes this one's place, and if that fails.
    var onRename: () -> Void = {}, onRenameFailed: () -> Void = {}

    /// Tells the new copy that an update opened it, so it shows no window.
    static let quietly = "--quietly"

    init(repository: String, team: String) {
        self.repository = repository
        self.team = team
    }

    /// Checks a minute after launch and then every hour, while `isEnabled` says so.
    func start(isEnabled: @escaping @MainActor () -> Bool, canRestart: @escaping @MainActor () -> Bool) {
        self.isEnabled = isEnabled
        self.canRestart = canRestart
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
                // Also when macOS runs a fresh download from a read-only place.
                guard FileManager.default.isWritableFile(atPath: Bundle.main.bundleURL.deletingLastPathComponent().path) else {
                    onNote("Move Catapult to Applications to update")
                    return
                }
                onNote("Updating to \(release.version)…")
                let app = try await download(release, to: folder)
                try await verify(app, version: release.version)
                try await Update.whenUnused(isEnabled: isEnabled, canRestart: canRestart,
                                            check: { try await verify(app, version: release.version) }, install: { try install(app) })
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

    private func latestRelease() async throws -> Release {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
        // Otherwise an answer up to a minute old may come from the cache.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        return try Release(json: try await fetch(request, limit: 1_000_000))
    }

    nonisolated private func fetch(_ request: URLRequest, limit: Int) async throws -> Data {
        let (bytes, response) = try await session.bytes(for: request)
        // Leaving early, for any reason, also ends the download.
        defer { bytes.task.cancel() }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw CatapultError.file("GitHub did not answer.") }
        return try await Data(bytes, limit: limit)
    }

    /// Off the main thread, like `verify`: both take a while.
    nonisolated private func download(_ release: Release, to folder: URL) async throws -> URL {
        let zip = try await fetch(URLRequest(url: release.zip), limit: release.size)
        guard zip.count == release.size else { throw CatapultError.file("The download failed.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "Catapult.zip")
        try zip.write(to: file)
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

    /// This identifier or the next one, same team, Developer ID, notarized, every nested part intact, and the version
    /// the release promised.
    nonisolated private func verify(_ app: URL, version: Version) async throws {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let text = "anchor apple generic and (identifier \"\(bundleID)\" or identifier \"\(Self.nextID)\") and certificate leaf[subject.OU] = \"\(team)\""
            + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists and notarized"
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else {
            throw CatapultError.file("Could not check the download.")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else {
            throw CatapultError.file("The download is not signed by Catapult's developer.")
        }
        guard Release.version(of: app) == version else { throw CatapultError.file("The download is not the expected version.") }
    }

    /// Swaps the app in place and opens the new copy quietly, once this one is gone.
    private func install(_ app: URL) throws {
        let installed = Bundle.main.bundleURL
        let isRenamed = bundleID != Self.nextID && Release.identifier(of: app) == Self.nextID
        if isRenamed {
            // Without the key the new copy still works, but the Macs must be paired again.
            do { try KeyHandover.leaveKey(of: bundleID, for: Self.nextID, readableBy: app) } catch {
                NSLog("Catapult update: %@", error.localizedDescription)
            }
            onRename()
        }
        do { _ = try FileManager.default.replaceItemAt(installed, withItemAt: app) } catch {
            if isRenamed { onRenameFailed() }
            throw error
        }
        let reopen = Process()
        reopen.executableURL = URL(filePath: "/bin/sh")
        reopen.arguments = ["-c", Reopen.script(), installed.path, String(ProcessInfo.processInfo.processIdentifier), Self.quietly]
        try reopen.run()
        // Quitting skips the usual cleanup.
        try? FileManager.default.removeItem(at: app.deletingLastPathComponent())
        NSApp.terminate(nil)
    }
}
