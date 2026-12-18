import SwiftUI

enum FooterIcon { case folder, launch, update, quit }

struct PanelView: View {
    @ObservedObject var model: AppModel
    /// The footer icon under the pointer.
    @State var hovered: FooterIcon?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).lineLimit(1)
            content
                .frame(maxWidth: .infinity)
                .frame(height: Self.contentHeight)
                .overlay(alignment: .bottom) { if let message = model.message { MessageLabel(text: message) { model.message = nil } } }
            footer
        }
        .padding(14)
        .frame(width: 290)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    /// Always the same, so the window never changes its size: three Macs, or six in short rows.
    private static let contentHeight: CGFloat = 132

    @ViewBuilder private var content: some View {
        if let request = model.pairRequest {
            PairQuestion(request: request) { model.answer(request, allow: $0) }
        } else if let shown = model.pinShown {
            PINLabel(shown: shown)
        } else if let asked = model.pinAsked {
            PINField(asked: asked) { model.enter($0) }.id(asked.id)
        } else if model.rows.isEmpty {
            VStack(spacing: 10) {
                Image(nsImage: Self.hoop).foregroundStyle(.tertiary).accessibilityHidden(true)
                Text(model.isNetworkDenied ? "Turn on Catapult in System Settings → Privacy & Security → Local Network."
                     : "Open Catapult on your other Mac.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxHeight: .infinity)
        } else if model.rows.count > 6 {
            ScrollView { rows }
        } else {
            rows.frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private static let hoop: NSImage = {
        let image = NSImage(size: NSSize(width: 44, height: 44), flipped: false) { Logo.draw(.init(), in: $0, color: .black); return true }
        image.isTemplate = true
        return image
    }()

    private var title: String {
        if model.pairRequest != nil || model.pinShown != nil || model.pinAsked != nil { return "Pair your Macs" }
        if !model.waiting.isEmpty { return "Choose a Mac" }
        if !model.rows.isEmpty { return "Send to" }
        return model.isNetworkDenied ? "No access to the network" : "Looking for Macs…"
    }

    private var rows: some View {
        VStack(spacing: 2) { ForEach(model.rows) { MacRow(model: model, row: $0, isShort: model.rows.count > 3) } }.padding(.horizontal, -8)
    }

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    private var footer: some View {
        HStack(spacing: 14) {
            Button { model.openFolder() } label: { Image(systemName: "folder") }
                .buttonStyle(.borderless)
                .onHover { hover(.folder, $0) }
                .contextMenu { Button("Change Folder…") { model.changeFolder() } }
                .accessibilityLabel("Open received files")
                .accessibilityAction(named: "Change Folder") { model.changeFolder() }
            Spacer().overlay(alignment: hovered == .folder ? .leading : .trailing) { tip }
            IconToggle(isOn: $model.autoLaunch, icon: "play.circle", name: "Auto-launch").onHover { hover(.launch, $0) }
            IconToggle(isOn: $model.autoUpdate, icon: "checkmark.icloud", name: "Auto-update")
                .accessibilityHint("Version \(version)")
                .onHover { hover(.update, $0) }
            Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .onHover { hover(.quit, $0) }
                .accessibilityLabel("Quit Catapult")
        }
        .font(.system(size: 13, weight: .medium))
    }

    /// Shown at once, unlike the system tooltip, in the free space next to the icons.
    @ViewBuilder private var tip: some View {
        if let tipText {
            Text(tipText)
                .font(.caption)
                .fixedSize()
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.12)))
                .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var tipText: String? {
        switch hovered {
        case .folder: "Received files"
        case .launch: "Auto-launch \(model.autoLaunch ? "on" : "off")"
        case .update where model.autoUpdate && model.updateNote != nil: model.updateNote
        case .update: "Auto-update \(model.autoUpdate ? "on" : "off") · \(version)"
        case .quit: "Quit"
        case nil: nil
        }
    }

    private func hover(_ icon: FooterIcon, _ inside: Bool) {
        if inside { hovered = icon } else if hovered == icon { hovered = nil }
    }
}

/// A small icon that is tinted when on.
private struct IconToggle: View {
    @Binding var isOn: Bool
    let icon: String
    let name: String

    var body: some View {
        Button { isOn.toggle() } label: { Image(systemName: icon) }
            .buttonStyle(.borderless)
            .foregroundStyle(isOn ? Color.accentColor : .secondary.opacity(0.6))
            .accessibilityLabel(name)
            .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// One Mac. Drop files on it, or click it to choose some; it fills up with lime as they move.
private struct MacRow: View {
    @ObservedObject var model: AppModel
    let row: Row
    /// On one line, when there are many Macs.
    let isShort: Bool
    @Environment(\.colorScheme) private var colorScheme
    @State private var isTargeted = false
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Button { model.choose(row) } label: {
                let layout = isShort ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 1))
                layout {
                    Text(row.name).lineLimit(1).layoutPriority(isShort ? 1 : 0)
                    Text(row.caption).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            trailing.font(.system(size: isShort ? 13 : 15)).buttonStyle(.borderless)
        }
        .padding(.horizontal, 8)
        .frame(height: isShort ? 20 : 42)
        .background { fill }
        .onHover { isHovered = $0 }
        .dropDestination(for: URL.self) { urls, _ in
            model.send(urls, to: row.id)
            return true
        } isTargeted: { isTargeted = $0 }
        .contextMenu { if model.isPaired(row) { Button("Unpair") { model.unpair(row) } } }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var trailing: some View {
        if row.isActive {
            Button { model.cancel(row) } label: { Image(systemName: "xmark.circle.fill") }
                .foregroundStyle(.secondary)
                .accessibilityLabel("Cancel")
        } else if !row.received.isEmpty {
            Button { model.reveal(row.received) } label: { Image(systemName: "magnifyingglass.circle.fill") }
                .foregroundStyle(.secondary)
                .accessibilityLabel("Show in Finder")
        } else if row.isDone {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.primary).accessibilityLabel("Sent")
        }
    }

    private var fill: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                if isTargeted || row.progress != nil || row.isDone { lime.opacity(0.22) } else { Color.primary.opacity(isHovered ? 0.06 : 0) }
                if isTargeted { lime.opacity(strong) }
                if let progress = row.progress {
                    lime.opacity(strong).frame(width: space.size.width * progress).animation(.linear(duration: 0.1), value: progress)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var lime: Color { Color(nsColor: Logo.lime) }
    /// Darker in dark mode, where the text on it is white.
    private var strong: Double { colorScheme == .dark ? 0.42 : 0.75 }
}

/// Something the user should know, over the end of the list, until it is closed.
private struct MessageLabel: View {
    let text: String
    let close: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(text).font(.caption).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            Button(action: close) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless).foregroundStyle(.secondary).accessibilityLabel("Close")
        }
        .padding(8)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.12)))
    }
}

/// On the receiving Mac, before there is a PIN.
private struct PairQuestion: View {
    let request: PairRequest
    let answer: (Bool) -> Void

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 2) {
                Text(request.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Text("wants to send you files").font(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button { answer(false) } label: { Text("Not Now").frame(maxWidth: .infinity) }
                Button { answer(true) } label: { Text("Show PIN").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
        .frame(maxHeight: .infinity)
    }
}

/// On the receiving Mac.
private struct PINLabel: View {
    let shown: PINShown

    var body: some View {
        VStack(spacing: 6) {
            Text("Type this PIN on \(shown.name)").font(.callout).foregroundStyle(.black.opacity(0.65)).lineLimit(1).truncationMode(.middle)
            Text(shown.pin.prefix(3) + " " + shown.pin.suffix(3))
                .font(.system(size: 38, weight: .bold, design: .rounded).monospacedDigit())
                .kerning(2)
                .foregroundStyle(.black)
                .accessibilityLabel(shown.pin.map(String.init).joined(separator: " "))
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: Logo.lime), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// On the sending Mac. The last digit sends it.
private struct PINField: View {
    let asked: PINAsked
    let enter: (String?) -> Void
    @State private var pin = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 10) {
            Text(asked.isRetry ? "Wrong PIN. Try again." : "Type the PIN from \(asked.name)")
                .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            TextField("PIN", text: $pin)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 26, weight: .semibold, design: .rounded).monospacedDigit())
                .multilineTextAlignment(.center)
                .frame(width: 160)
                .focused($isFocused)
                .onChange(of: pin) {
                    let digits = String(pin.filter { ("0"..."9").contains($0) }.prefix(6))
                    if digits != pin { pin = digits } else if digits.count == 6 { enter(digits) }
                }
            Button("Cancel") { enter(nil) }.keyboardShortcut(.cancelAction)
        }
        .frame(maxHeight: .infinity)
        .onAppear { isFocused = true }
    }
}
