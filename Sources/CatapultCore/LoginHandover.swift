import Foundation

/// The renamed Catapult is another app to macOS and cannot remove this one's login item. So this one does it right
/// before it is replaced, and puts it back if that fails or is cut off.
@MainActor
public struct LoginHandover {
    private let defaults: UserDefaults
    /// Opens at login, and is in the list at all: one turned off in System Settings is listed, but not on.
    private let isOn: () -> Bool, isListed: () -> Bool
    private let register: () throws -> Void, unregister: () throws -> Void

    public init(defaults: UserDefaults, isOn: @escaping () -> Bool, isListed: @escaping () -> Bool,
                register: @escaping () throws -> Void, unregister: @escaping () throws -> Void) {
        (self.defaults, self.isOn, self.isListed, self.register, self.unregister) = (defaults, isOn, isListed, register, unregister)
    }

    /// Written down for the renamed Catapult, which cannot ask macOS about this one.
    public func remember() { defaults.set(isOn(), forKey: "autoLaunch") }

    public func leave() {
        remember()
        guard isListed() else { return }
        defaults.set(isOn(), forKey: "leftLogin")
        do { try unregister() } catch {
            // The old entry then opens the renamed Catapult, which is in the same place.
            NSLog("Catapult could not change the login item: %@", error.localizedDescription)
        }
    }

    /// The renamed Catapult was not installed after all. False if the login item could not be put back.
    public func takeBack() -> Bool {
        defer { defaults.removeObject(forKey: "leftLogin") }
        guard defaults.bool(forKey: "leftLogin"), !isOn() else { return true }
        do { try register() } catch { NSLog("Catapult could not change the login item: %@", error.localizedDescription) }
        return isOn()
    }
}
