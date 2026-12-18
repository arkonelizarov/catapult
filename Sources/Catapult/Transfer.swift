import CatapultCore
import Foundation

/// One delivery, as the window shows it.
struct Transfer: Identifiable {
    enum State: Equatable { case connecting, moving, done, failed(String) }

    let id: UUID
    let peerID: String
    var peerName: String
    let isIncoming: Bool
    var title = ""
    var total: Int64 = 0
    var moved: Int64 = 0
    var state = State.connecting
    var received: [URL] = []

    var isActive: Bool { state == .connecting || state == .moving }
}

/// One Mac in the list.
struct Row: Identifiable, Equatable {
    let id: String
    let name: String
    let caption: String
    var isActive = false
    /// How much has moved, from 0 to 1.
    var progress: Double?
    var isDone = false
    var received: [URL] = []

    init(id: String, name: String, caption: String) {
        self.id = id
        self.name = name
        self.caption = caption
    }

    init(id: String, name: String, isPaired: Bool, transfers: [Transfer]) {
        self.id = id
        self.name = name
        let active = transfers.filter(\.isActive)
        isActive = !active.isEmpty
        guard let last = active.last ?? transfers.last else {
            caption = isPaired ? "Drop files here" : "Drop files here to pair"
            return
        }
        switch last.state {
        case .connecting: caption = "Connecting…"
        case .moving:
            // Several at once count as one.
            let total = active.reduce(0) { $0 + $1.total }, moved = active.reduce(0) { $0 + $1.moved }
            progress = total > 0 ? Double(moved) / Double(total) : 1
            caption = "\(last.isIncoming ? "Receiving" : "Sending") \(last.title) · \(Int((progress ?? 0) * 100))%"
        case .done:
            caption = "\(last.isIncoming ? "Received" : "Sent") \(last.title)"
            isDone = true
            received = last.received
        case .failed(let reason): caption = reason
        }
    }
}
