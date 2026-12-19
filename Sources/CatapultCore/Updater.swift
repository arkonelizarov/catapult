import Foundation

/// Installs new releases from GitHub by itself. A download is used only if it is signed with the
/// same team's Developer ID, notarized by Apple and newer than this copy; otherwise it is ignored.
@MainActor
public final class Updater {
    private let repository: String
    private let team: String
    private let current: Version
    private let installed: URL
    /// Holds a download until it is installed.
    private let temporary: URL
    private nonisolated let requirement: String
    private nonisolated let session: URLSession
    private let reopen: (URL) throws -> Void
    private let quit: () -> Void
    /// Nothing is kept between requests: no cookies and no cache.
    static var network: URLSessionConfiguration {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpCookieStorage = nil
        settings.httpShouldSetCookies = false
        settings.urlCache = nil
        // A download that takes longer is given up, and tried again at the next check.
        settings.timeoutIntervalForResource = 600
        return settings
    }
    private var isRunning = false
    private var clearing: Task<Void, Never>?
    private var isEnabled: @MainActor () -> Bool = { false }
    private var canRestart: @MainActor () -> Bool = { false }
    /// What the updater is doing, in a few words, or nil when there is nothing to say.
    public var onNote: (String?) -> Void = { _ in }

    /// Tells the new copy that an update opened it, so it shows no window.
    public static let quietly = "--quietly"

    /// `app` is the running copy. `quit` ends it.
    public convenience init(app: Bundle, repository: String, team: String, quit: @escaping () -> Void) {
        let version = app.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        self.init(repository: repository, team: team, current: Version(version) ?? Version("0")!, installed: app.bundleURL,
                  requirement: Signature.requirement(identifier: app.bundleIdentifier ?? "", team: team), network: Self.network,
                  reopen: { try Reopen.start($0, argument: Self.quietly) }, quit: quit)
    }

    init(repository: String, team: String, current: Version, installed: URL, temporary: URL = FileManager.default.temporaryDirectory,
         requirement: String, network: URLSessionConfiguration, reopen: @escaping (URL) throws -> Void, quit: @escaping () -> Void) {
        (self.repository, self.team, self.current, self.installed) = (repository, team, current, installed)
        (self.temporary, self.requirement, self.reopen, self.quit) = (temporary, requirement, reopen, quit)
        session = URLSession(configuration: network)
    }

    deinit { session.invalidateAndCancel() }

    /// Checks a minute after launch and then every hour, while `isEnabled` says so.
    public func start(isEnabled: @escaping @MainActor () -> Bool, canRestart: @escaping @MainActor () -> Bool) {
        allow(isEnabled: isEnabled, canRestart: canRestart)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            while let self {
                await self.check()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    func allow(isEnabled: @escaping @MainActor () -> Bool, canRestart: @escaping @MainActor () -> Bool) {
        self.isEnabled = isEnabled
        self.canRestart = canRestart
    }

    /// Looks for a newer release right now and installs it.
    public func check() async {
        guard !repository.isEmpty, !team.isEmpty, isEnabled(), !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        clearing?.cancel()
        onNote("Checking…")
        let folder = temporary.appending(path: "Catapult-update-" + UUID().uuidString)
        defer { Unpack.remove(folder) }
        do {
            let release = try await latestRelease()
            if current < release.version {
                // Also when macOS runs a fresh download from a read-only place.
                guard FileManager.default.isWritableFile(atPath: installed.deletingLastPathComponent().path) else {
                    onNote("Move Catapult to Applications to update")
                    return
                }
                onNote("Updating to \(release.version)…")
                let app = try await download(release, to: folder)
                try await verify(app, version: release.version)
                try await Update.whenUnused(isEnabled: isEnabled, canRestart: canRestart,
                                            check: { try await verify(app, version: release.version) }, install: { try install(app, from: folder) })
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
        let file = folder.appending(path: "Catapult.zip"), unpacked = folder.appending(path: "unpacked")
        try zip.write(to: file)
        try await Unpack.zip(file, to: unpacked, maxSize: Release.maxSize)
        guard try FileManager.default.contentsOfDirectory(atPath: unpacked.path) == ["Catapult.app"],
              let app = Unpack.app(named: "Catapult.app", in: unpacked) else {
            throw CatapultError.file("The download is not a Catapult app.")
        }
        return app
    }

    /// The right signature, and the version the release promised.
    nonisolated private func verify(_ app: URL, version: Version) async throws {
        try Signature.check(app, requirement: requirement)
        guard Release.version(of: app) == version else { throw CatapultError.file("The download is not the expected version.") }
    }

    /// Swaps the app in one step, and opens the new copy quietly once this one is gone. If the swap fails, the old
    /// copy stays as it was.
    private func install(_ app: URL, from folder: URL) throws {
        _ = try FileManager.default.replaceItemAt(installed, withItemAt: app)
        try reopen(installed)
        // Quitting skips the usual cleanup.
        Unpack.remove(folder)
        quit()
    }
}
