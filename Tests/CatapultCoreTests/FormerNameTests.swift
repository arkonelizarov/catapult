import Foundation
import Testing
@testable import CatapultCore

/// Settings in memory.
final class Memory: Settings {
    var values: [String: Any] = [:]
    var isStuck = false
    func object(forKey key: String) -> Any? { values[key] }
    func set(_ value: Any?, forKey key: String) { if !isStuck { values[key] = value } }
}

@Suite final class FormerNameTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "catapult-former-" + UUID().uuidString)
    private let settings = Memory(), list = Data("[]".utf8)
    private var folder: URL { root.appending(path: "new") }
    private var formerFolder: URL { root.appending(path: "old") }
    private let old: [String: Any] = ["autoUpdate": false, "folder": "/x", "shortcut": Data(), "autoLaunch": false, "leftLogin": true, "started": true]

    deinit { try? FileManager.default.removeItem(at: root) }

    private func former(_ old: [String: Any]) -> FormerName { FormerName(settings: settings, former: old, folder: folder, formerFolder: formerFolder) }
    private func leaveList() throws {
        try FileManager.default.createDirectory(at: formerFolder, withIntermediateDirectories: true)
        try list.write(to: formerFolder.appending(path: "paired.json"))
    }
    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    @Test func takesEverythingOverOnce() throws {
        try leaveList()
        let name = former(old)
        #expect(name.isDue && name.autoLaunch == false)
        name.takeSettings()
        try name.takeList()
        // Both are there until everything new has been read.
        #expect(exists(formerFolder))
        #expect(try Data(contentsOf: folder.appending(path: "paired.json")) == list)
        var removals = 0
        name.finish { removals += 1 }
        name.finish { removals += 1 }
        #expect(removals == 1 && !name.isDue && !exists(formerFolder))
        #expect(settings.values["autoUpdate"] as? Bool == false && settings.values["folder"] as? String == "/x" && settings.values["shortcut"] as? Data == Data())
        // The app decides about these itself.
        #expect(settings.values["autoLaunch"] == nil && settings.values["leftLogin"] == nil && settings.values["started"] == nil)
        let mode = try FileManager.default.attributesOfItem(atPath: folder.appending(path: "paired.json").path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func aNewMacHasNothingToTakeOver() throws {
        let name = former([:])
        name.takeSettings()
        try name.takeList()
        name.finish { Issue.record("There is nothing to remove.") }
        #expect(!name.isDue && settings.values.isEmpty && !exists(folder))
    }

    /// Cut off after the first steps, and used in the meantime.
    @Test func keepsWhatWasChosenSince() throws {
        try leaveList()
        former(old).takeSettings()
        try former(old).takeList()
        settings.values["autoUpdate"] = true
        let newer = Data("[1]".utf8)
        try newer.write(to: folder.appending(path: "paired.json"))
        let again = former(old)
        #expect(again.isDue)
        again.takeSettings()
        try again.takeList()
        again.finish {}
        #expect(settings.values["autoUpdate"] as? Bool == true)
        #expect(try Data(contentsOf: folder.appending(path: "paired.json")) == newer)
    }

    @Test func removesNothingThatWasNotTakenOver() throws {
        try leaveList()
        settings.isStuck = true
        let name = former(old)
        name.takeSettings()
        name.finish { Issue.record("The settings are not there yet.") }
        settings.isStuck = false
        name.takeSettings()
        // The list is still missing: its folder cannot be made.
        try Data().write(to: folder)
        #expect(throws: (any Error).self) { try name.takeList() }
        name.finish { Issue.record("The list is not there yet.") }
        #expect(name.isDue && exists(formerFolder.appending(path: "paired.json")))
    }

    @Test func leavesOtherFilesAlone() throws {
        try leaveList()
        let other = formerFolder.appending(path: "paired.json.damaged")
        try Data().write(to: other)
        let name = former([:])
        #expect(name.isDue && name.autoLaunch == nil)
        try name.takeList()
        name.finish {}
        #expect(exists(other) && !exists(formerFolder.appending(path: "paired.json")))
    }
}
