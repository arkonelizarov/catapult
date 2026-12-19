import CryptoKit
import Foundation
import Testing
@testable import CatapultCore

/// What `MacKey` decides. Reading and writing the Keychain itself is left out: a test must not touch the user's.
@Suite struct MacKeyTests {
    @Test(arguments: [(nil, "a", .mark), ("a", "a", .keep), ("b", "a", .replace), ("moved", "a", .replace), (nil, nil, .keep), ("a", nil, .keep)]
          as [(String?, String?, MacKey.Step)])
    func aKeyStaysOnItsMac(madeFor: String?, thisMac: String?, step: MacKey.Step) { #expect(MacKey.step(madeFor: madeFor, thisMac: thisMac) == step) }

    @Test func knowsThisMac() throws {
        let mac = try #require(MacKey.thisMac())
        #expect(mac == MacKey.thisMac() && mac.count == 32)
        // What is announced does not give it away, and changes with the key.
        let key = Curve25519.Signing.PrivateKey(), mark = MacKey.mark(of: mac, key: key)
        #expect(mark == MacKey.mark(of: mac, key: key) && mark.count == 16 && !mac.contains(mark))
        #expect(mark != MacKey.mark(of: mac, key: .init()) && mark != MacKey.mark(of: "other", key: key))
    }

    @Test func onlyOneOfTwoGivesWay() {
        #expect(MacKey.givesWay("bb", to: "aa") && !MacKey.givesWay("aa", to: "bb"))
        for other in [nil, "", "a", "aaa", "bb"] as [String?] { #expect(!MacKey.givesWay("bb", to: other)) }
        #expect(!MacKey.givesWay(nil, to: "aa"))
    }

    @Test func nobodyCanMakeItReplaceTheKeyTwice() {
        let settings = Memory()
        settings.values = ["mac": "a"]
        #expect(!MacKey.replaceAfterMove(settings) && settings.values["mac"] as? String == "a", "Made by this version")
        settings.values["mayHaveTwin"] = true
        #expect(MacKey.replaceAfterMove(settings) && !MacKey.replaceAfterMove(settings))
        #expect(MacKey.step(madeFor: settings.values["mac"] as? String, thisMac: "a") == .replace)
    }
}

@Suite struct CopiesTests {
    @Test func theLastOneStays() {
        let first = Copies.Copy(process: 9, started: 1), second = Copies.Copy(process: 5, started: 2), twin = Copies.Copy(process: 6, started: 2), all = [first, second, twin]
        #expect(Copies.toQuit(all, own: twin) == [9, 5])
        #expect(Copies.toQuit(all, own: second) == [9])
        #expect(Copies.toQuit(all, own: first) == [])
        #expect(Copies.toQuit([getpid(), 1, -1]) == [], "Itself, another user's, and none")
    }

    @Test func findsAnEarlierProcess() throws {
        let own = try #require(Copies.copy(getpid()))
        let child = Process()
        child.executableURL = URL(filePath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()
        defer { child.terminate() }
        let later = try #require(Copies.copy(child.processIdentifier))
        #expect(Copies.toQuit([own, later], own: later) == [getpid()] && Copies.toQuit([own, later], own: own) == [])
    }
}

@Suite struct SystemKeysTests {
    @Test func knowsWhatMacOSUses() {
        func key(_ code: Int, _ modifiers: Int, _ isOn: Bool) -> [String: Any] {
            ["kHISymbolicHotKeyCode": code, "kHISymbolicHotKeyModifiers": modifiers, "kHISymbolicHotKeyEnabled": isOn]
        }
        let list = [key(49, 256, true), key(1, 2304, false), [:], ["kHISymbolicHotKeyEnabled": true]]
        #expect(SystemKeys.use(code: 49, modifiers: 256, in: list))
        #expect(!SystemKeys.use(code: 49, modifiers: 512, in: list) && !SystemKeys.use(code: 50, modifiers: 256, in: list))
        #expect(!SystemKeys.use(code: 1, modifiers: 2304, in: list), "Turned off")
        #expect(!SystemKeys.use(code: 0, modifiers: 0, in: list))
    }
}
