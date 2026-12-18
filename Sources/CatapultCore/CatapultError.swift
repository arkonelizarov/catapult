import Foundation

public enum CatapultError: LocalizedError, Equatable, Sendable {
    case interrupted, timedOut, cancelled, insecure, incompatible, wrongPIN, pairingPaused, badData, nothingToSend
    case unsafePath(String), unreadable(String), changed(String), noSpace
    /// The other Mac could not take the files and says why.
    case refused(String)
    case file(String)

    public var errorDescription: String? {
        switch self {
        case .interrupted: "The connection was lost."
        case .timedOut: "The other Mac does not answer."
        case .cancelled: "Cancelled."
        case .insecure: "This is not the Mac you paired with."
        case .incompatible: "Update Catapult on both Macs."
        case .wrongPIN: "Wrong PIN."
        case .pairingPaused: "Too many wrong PINs. Try again in a minute."
        case .badData: "The data arrived damaged."
        case .nothingToSend: "There is nothing to send."
        case .unsafePath(let path): "Unsafe file name: \(path)"
        case .unreadable(let name): "Could not read “\(name)”."
        case .changed(let name): "“\(name)” changed while it was being sent."
        case .noSpace: "There is not enough free space."
        case .refused(let reason), .file(let reason): reason
        }
    }
}
