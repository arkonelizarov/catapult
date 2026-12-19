import Foundation
import Testing
@testable import CatapultCore

@Suite(.timeLimit(.minutes(1))) struct ReleaseTests {
    private func release(tag: String = "v0.2.0", name: String = "Catapult.zip", size: Int = 900_000,
                         url: String = "https://github.com/a/b/Catapult.zip") throws -> Release {
        try Release(json: Data(#"{"tag_name":"\#(tag)","assets":[{"name":"\#(name)","size":\#(size),"browser_download_url":"\#(url)"}]}"#.utf8))
    }

    @Test func readsARelease() throws {
        let good = try release()
        #expect(good.version == Version("0.2.0") && good.size == 900_000)
    }

    @Test func refusesWhatIsNotCatapult() {
        #expect(throws: CatapultError.self) { try release(tag: "latest") }
        #expect(throws: CatapultError.self) { try release(name: "Other.zip") }
        #expect(throws: CatapultError.self) { try release(url: "http://github.com/a/b/Catapult.zip") }
        #expect(throws: CatapultError.self) { try release(size: 0) }
        #expect(throws: CatapultError.self) { try release(size: Release.maxSize + 1) }
        #expect(throws: (any Error).self) { try Release(json: Data("<html>".utf8)) }
    }

    @Test func comparesVersions() throws {
        let current = try #require(Version("0.3.1"))
        for newer in ["0.3.2", "0.3.10", "v0.4", "1", "0.3.1.1"] { #expect(current < Version(newer)!) }
        for other in ["0.3.0", "0.2.9", "0.3.1", "v0.3.1.0", "0"] { #expect(!(current < Version(other)!)) }
        for damaged in ["", "v", "0..1", "0.3.", "0.-3", "0.3.1-beta", "1.2.3.4.5", "99999999999999999999", " 1"] { #expect(Version(damaged) == nil) }
    }

    @Test func reportsAnAnswerThatBreaksOff() async throws {
        let broken = AsyncThrowingStream<UInt8, any Error> { $0.yield(1); $0.finish(throwing: URLError(.networkConnectionLost)) }
        await #expect(throws: URLError.self) { try await Data(broken, limit: 3) }
    }

    /// Turned off while Catapult is in use: nothing is checked or installed any more.
    @Test @MainActor func turningAutoUpdateOffStopsTheWait() async throws {
        var looks = 0, isEnabled = true
        try await Update.whenUnused(isEnabled: { isEnabled }, canRestart: { looks += 1; if looks == 3 { isEnabled = false }; return false }, pause: .milliseconds(1),
                                    check: { Issue.record("Checked") }, install: { Issue.record("Installed") })
        #expect(looks == 3)
    }

    @Test func stopsReadingAnAnswerThatIsTooLong() async throws {
        let exact = AsyncStream<UInt8> { for byte in 1...3 { $0.yield(UInt8(byte)) }; $0.finish() }
        #expect(try await Data(exact, limit: 3) == Data([1, 2, 3]))
        // Without the limit, this would never end.
        await #expect(throws: CatapultError.self) { try await Data(AsyncStream<UInt8> { 0 }, limit: 3) }
    }

    @Test func readsTheVersionFromTheDiskEveryTime() throws {
        let app = FileManager.default.temporaryDirectory.appending(path: "catapult-release-\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: app) }
        try FileManager.default.createDirectory(at: app.appending(path: "Contents"), withIntermediateDirectories: true)
        #expect(Release.version(of: app) == nil)
        for version in ["0.2.0", "0.1.0"] {
            let info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": version], format: .xml, options: 0)
            try info.write(to: app.appending(path: "Contents/Info.plist"))
            #expect(Release.version(of: app) == Version(version))
        }
    }

    /// The second check takes a moment, and a transfer may begin or auto-update be turned off during it.
    @Test @MainActor func looksAgainAfterTheSecondCheck() async throws {
        var isEnabled = true, isUnused = false, checks = 0, installs = 0
        func run(_ during: @escaping @MainActor () -> Void) async throws {
            try await Update.whenUnused(isEnabled: { isEnabled }, canRestart: { defer { isUnused = true }; return isUnused }, pause: .milliseconds(1),
                                        check: { checks += 1; during() }, install: { installs += 1 })
        }
        try await run { if checks == 1 { isUnused = false } }
        #expect(checks == 2 && installs == 1)
        try await run { isEnabled = false }
        #expect(checks == 3 && installs == 1)
        // Nothing is installed if the second check fails.
        isEnabled = true
        await #expect(throws: CatapultError.self) {
            try await Update.whenUnused(isEnabled: { true }, canRestart: { true }, check: { throw CatapultError.badData }, install: { installs += 1 })
        }
        #expect(installs == 1)
    }
}
