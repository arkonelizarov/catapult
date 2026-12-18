import Foundation
import Testing
@testable import CatapultCore

@MainActor @Suite struct LoginHandoverTests {
    private enum Status { case none, on, offInSettings }
    private final class Login { var status = Status.on, refuses = false }
    private struct Refused: Error {}

    private func with(_ status: Status, _ body: (Login, LoginHandover, UserDefaults) -> Void) {
        let name = "catapult-login-" + UUID().uuidString, defaults = UserDefaults(suiteName: name)!, login = Login()
        defer { defaults.removePersistentDomain(forName: name) }
        login.status = status
        body(login, LoginHandover(defaults: defaults, isOn: { login.status == .on }, isListed: { login.status != .none },
                                  register: { if login.refuses { throw Refused() }; login.status = .on },
                                  unregister: { if login.refuses { throw Refused() }; login.status = .none }), defaults)
    }

    @Test func isLeftAndTakenBack() {
        with(.on) { login, handover, defaults in
            handover.leave()
            #expect(login.status == .none && defaults.object(forKey: "autoLaunch") as? Bool == true)
            #expect(handover.takeBack() && login.status == .on)
            // Only once: turned off later, it stays off.
            login.status = .none
            #expect(handover.takeBack() && login.status == .none)
        }
    }

    @Test func offStaysOff() {
        for status in [Status.none, .offInSettings] {
            with(status) { login, handover, defaults in
                handover.leave()
                #expect(login.status == .none && defaults.object(forKey: "autoLaunch") as? Bool == false)
                #expect(handover.takeBack() && login.status == .none)
            }
        }
    }

    @Test func saysWhenItCouldNotBePutBack() {
        with(.on) { login, handover, _ in
            handover.leave()
            login.refuses = true
            #expect(!handover.takeBack() && login.status == .none)
        }
    }
}
