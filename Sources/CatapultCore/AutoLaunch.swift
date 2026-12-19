import Foundation

/// Opening Catapult at login, as macOS sees it.
public protocol LoginItem {
    var state: LoginItemState { get }
    func turnOn() throws
    func turnOff() throws
}

public enum LoginItemState: Sendable {
    case on, off
    /// Turned off in System Settings. Only the user can turn it on again, and only there.
    case needsApproval
}

public enum AutoLaunch {
    public enum Start: Sendable {
        case turnOn, leave
        /// The former Catapult did not write down whether it was on. Not turned on for someone who may have turned it off.
        case leaveAndTell
    }

    /// Turned on at the very first start, and never again: after that the user decides, here or in System Settings.
    public static func atStart(_ settings: any Settings, former: FormerName) -> Start {
        guard settings.object(forKey: "started") == nil else { return .leave }
        settings.set(true, forKey: "started")
        guard former.isDue else { return .turnOn }
        return switch former.autoLaunch {
        case true?: .turnOn
        case false?: .leave
        case nil: .leaveAndTell
        }
    }

    /// Returns what to tell the user when macOS refuses, or nil.
    public static func set(_ on: Bool, _ item: some LoginItem) -> String? {
        guard on != (item.state == .on) else { return nil }
        // What macOS does counts, not what it reports.
        do { if on { try item.turnOn() } else { try item.turnOff() } } catch {
            NSLog("Catapult could not change Auto-launch: %@", error.localizedDescription)
        }
        switch item.state {
        case .on where on, .off where !on, .needsApproval where !on: return nil
        case .needsApproval: return "Allow Catapult in System Settings → General → Login Items."
        default: return "Could not change Auto-launch."
        }
    }
}
