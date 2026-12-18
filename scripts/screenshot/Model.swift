// A stand-in for AppModel with example Macs, so the real window can be drawn without starting the app.
import AppKit

struct PINShown: Equatable { let transfer = UUID(); let name: String; let pin: String }
struct PINAsked: Equatable { let id = UUID(); let name: String; let isRetry: Bool }

@MainActor final class AppModel: ObservableObject {
    var rows: [Row]
    var pinShown: PINShown?
    var pinAsked: PINAsked?
    var waiting: [URL] = []
    var message: String?
    var updateNote: String?
    @Published var autoLaunch = true
    @Published var autoUpdate = true

    init(_ rows: [Row], pinShown: PINShown? = nil, pinAsked: PINAsked? = nil) {
        self.rows = rows
        self.pinShown = pinShown
        self.pinAsked = pinAsked
    }

    func enter(_ pin: String?) {}
    func openFolder() {}
    func changeFolder() {}
    func choose(_ row: Row) {}
    func cancel(_ row: Row) {}
    func reveal(_ urls: [URL]) {}
    func send(_ urls: [URL], to id: String) {}
    func isPaired(_ row: Row) -> Bool { true }
    func unpair(_ row: Row) {}
}
