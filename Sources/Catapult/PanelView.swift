import SwiftUI

enum FooterItem { case folder, shortcut, launch, update, quit }

struct PanelView: View {
    @ObservedObject var model: AppModel
    /// The footer icon under the pointer.
    @State var hovered: FooterItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.headline).lineLimit(1)
                Spacer()
                Button { model.close() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Close")
            }
            content
                .frame(maxWidth: .infinity)
                .frame(height: Self.contentHeight)
                .overlay(alignment: .bottom) { if let message = model.message { MessageLabel(text: message) { model.message = nil } } }
            footer
        }
        .padding(14)
        .frame(width: 360)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    /// Always the same, so the window never changes its size.
    private static let contentHeight: CGFloat = 220

    @ViewBuilder private var content: some View {
        if let request = model.pairRequest {
            PairQuestion(request: request) { model.answer(request, allow: $0) }
        } else if let shown = model.pinShown {
            PINLabel(shown: shown)
        } else if let asked = model.pinAsked {
            PINField(asked: asked) { model.enter($0) }.id(asked.id)
        } else if model.rows.isEmpty {
            VStack(spacing: 12) {
                LogoShape(pose: .init()).fill(.tertiary).frame(width: 64, height: 64).clipped().accessibilityHidden(true)
                Text(model.isNetworkDenied ? "Turn on Catapult in System Settings → Privacy & Security → Local Network."
                     : "Open Catapult on your other Mac.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { RoundedRectangle(cornerRadius: 14).fill(.primary.opacity(0.04)) }
        } else if model.rows.count > 6 {
            ScrollView { tiles }
        } else {
            tiles
        }
    }

    /// One Mac takes all the space; more share it.
    private var tiles: some View {
        let count = model.rows.count, columns = count == 1 ? 1 : count <= 4 ? 2 : 3, gap: CGFloat = 8
        let height = count <= 2 ? Self.contentHeight : (Self.contentHeight - gap) / 2
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: columns), spacing: gap) {
            ForEach(model.rows) { MacTile(model: model, row: $0, isLarge: count <= 2).frame(height: height) }
        }
    }

    private var title: String {
        if model.pairRequest != nil || model.pinShown != nil || model.pinAsked != nil { return "Pair your Macs" }
        if !model.waiting.isEmpty { return "Choose a Mac" }
        if !model.rows.isEmpty { return "Send to" }
        return model.isNetworkDenied ? "No access to the network" : "Looking for Macs…"
    }

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    private var footer: some View {
        HStack(spacing: 6) {
            FooterButton(icon: .folder) { model.openFolder() }
                .onHover { hover(.folder, $0) }
                .contextMenu { Button("Change Folder…") { model.changeFolder() } }
                .accessibilityLabel("Open received files")
                .accessibilityAction(named: "Change Folder") { model.changeFolder() }
            FooterButton(icon: model.shortcut == nil && !model.isRecording ? .keysOff : .keys, isOn: model.isRecording) { model.isRecording.toggle() }
                .onHover { hover(.shortcut, $0) }
                .accessibilityLabel("Keyboard shortcut")
                .accessibilityValue(model.shortcut?.text ?? "Off")
            Spacer().overlay(alignment: [.folder, .shortcut].contains(hovered) || model.isRecording ? .leading : .trailing) { tip }
            FooterButton(icon: model.autoLaunch ? .launchOn : .launchOff, isOn: model.autoLaunch) { model.autoLaunch.toggle() }
                .onHover { hover(.launch, $0) }
                .accessibilityLabel("Auto-launch")
                .accessibilityValue(model.autoLaunch ? "On" : "Off")
            FooterButton(icon: model.autoUpdate ? .updateOn : .updateOff, isOn: model.autoUpdate) { model.autoUpdate.toggle() }
                .onHover { hover(.update, $0) }
                .accessibilityLabel("Auto-update")
                .accessibilityValue(model.autoUpdate ? "On" : "Off")
                .accessibilityHint([model.updateNote, "Version \(version)"].compactMap { $0 }.joined(separator: ". "))
            FooterButton(icon: .quit) { NSApp.terminate(nil) }
                .onHover { hover(.quit, $0) }
                .accessibilityLabel("Quit Catapult")
        }
        // The space to click is larger than an icon; the icons line up with the window.
        .padding(-5)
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
        if model.isRecording { return "Press new keys · ⌫ turns off" }
        return switch hovered {
        case .folder: "Received files"
        case .shortcut: model.shortcut.map { "Open with \($0.text)" } ?? "Shortcut off"
        case .launch: "Auto-launch \(model.autoLaunch ? "on" : "off")"
        case .update where model.autoUpdate && model.updateNote != nil: model.updateNote
        case .update: "Auto-update \(model.autoUpdate ? "on" : "off"), \(version)"
        case .quit: "Quit"
        case nil: nil
        }
    }

    private func hover(_ icon: FooterItem, _ inside: Bool) {
        if inside { hovered = icon } else if hovered == icon { hovered = nil }
    }
}

/// Blue when on, gray otherwise, and darker under the pointer.
private struct FooterButton: View {
    let icon: FooterIcon
    var isOn = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) { icon.image.frame(width: 28, height: 28).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .foregroundStyle(isOn ? Color.accentColor : .primary.opacity(isHovered ? 1 : 0.68))
            .onHover { isHovered = $0 }
    }
}

/// One Mac. Drop files on it, or click it to choose some. They fly through its hoop, and it fills up with lime.
private struct MacTile: View {
    @ObservedObject var model: AppModel
    let row: Row
    let isLarge: Bool
    @Environment(\.colorScheme) private var colorScheme
    @State private var isTargeted = false
    @State private var isHovered = false

    var body: some View {
        Button { model.choose(row) } label: {
            VStack(spacing: isLarge ? 12 : 5) {
                FlyingLogo(isMoving: row.progress != nil, isDone: row.isDone, isOpen: isTargeted, isRunning: model.isWindowOpen)
                    .frame(width: isLarge ? 76 : 34, height: isLarge ? 76 : 34)
                VStack(spacing: 2) {
                    Text(row.name).font(isLarge ? .title3.weight(.semibold) : .callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    Text(isTargeted ? "Let go to send" : row.caption)
                        .font((isLarge ? Font.callout : .caption).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(isLarge ? 2 : 1).truncationMode(.middle).multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, isLarge ? 12 : 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background { fill }
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(isTargeted ? AnyShapeStyle(lime) : AnyShapeStyle(.primary.opacity(isHovered ? 0.4 : 0.22)),
                              style: StrokeStyle(lineWidth: isTargeted ? 2.5 : 1.5, dash: isTargeted || row.isActive || row.isDone ? [] : [6, 5]))
        }
        .overlay(alignment: .topTrailing) { corner.font(.system(size: isLarge ? 17 : 14)).buttonStyle(.borderless).padding(isLarge ? 10 : 6) }
        .animation(.easeOut(duration: 0.15), value: isTargeted)
        .onHover { isHovered = $0 }
        .dropDestination(for: URL.self) { urls, _ in
            model.send(urls, to: row.id)
            return true
        } isTargeted: { isTargeted = $0 }
        .contextMenu { if model.isPaired(row) { Button("Unpair") { model.unpair(row) } } }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var corner: some View {
        if row.isActive {
            Button { model.cancel(row) } label: { Image(systemName: "xmark.circle.fill") }
                .foregroundStyle(.secondary)
                .accessibilityLabel("Cancel")
        } else if !row.received.isEmpty {
            Button { model.reveal(row.received) } label: { Image(systemName: "magnifyingglass.circle.fill") }
                .foregroundStyle(.secondary)
                .accessibilityLabel("Show in Finder")
        }
    }

    private var fill: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                if isTargeted || row.progress != nil || row.isDone { lime.opacity(0.22) } else { Color.primary.opacity(isHovered ? 0.07 : 0.04) }
                if isTargeted || row.isDone { lime.opacity(strong) }
                if let progress = row.progress {
                    lime.opacity(strong).frame(width: space.size.width * progress).animation(.linear(duration: 0.1), value: progress)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var lime: Color { Color(nsColor: Logo.lime) }
    /// Darker in dark mode, where the text on it is white.
    private var strong: Double { colorScheme == .dark ? 0.42 : 0.75 }
}

/// The logo in a tile: an empty hoop that opens for a file held over it. Files fly through while they are sent.
private struct FlyingLogo: View {
    let isMoving: Bool, isDone: Bool, isOpen: Bool, isRunning: Bool
    @State private var pose: Logo.Pose?
    @State private var motion = LogoMotion()

    var body: some View {
        LogoShape(pose: pose ?? (isMoving ? .moving : isDone ? .ready : .init()), opening: isOpen ? 1.5 : 1)
            .fill(.primary)
            .animation(.spring(duration: 0.35, bounce: 0.35), value: isOpen)
            .clipped()
            .onAppear {
                motion.onChange = { pose = $0 }
                move()
            }
            .onChange(of: [isMoving, isDone, isRunning]) { move() }
            .accessibilityHidden(true)
    }

    /// Nothing starts to move in a closed window.
    private func move() {
        if isRunning || pose != nil { motion.move(ready: isMoving || isDone, moving: isMoving && isRunning) }
    }
}

private struct LogoShape: Shape {
    var pose: Logo.Pose
    var opening: CGFloat = 1
    var animatableData: CGFloat { get { opening } set { opening = newValue } }

    func path(in rect: CGRect) -> Path {
        var pose = pose
        pose.hoop *= opening
        let side = min(rect.width, rect.height) / 100
        let place = CGAffineTransform(a: side, b: 0, c: 0, d: -side, tx: rect.minX, ty: rect.maxY)
        return Path(Logo.outline(pose)).applying(place)
    }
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
    /// Not at once: a click meant for what was here before must not answer.
    @State private var isReady = false

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 4) {
                Text(request.name).font(.title3.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                Text("wants to send you files").font(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button { answer(false) } label: { Text("Not Now").frame(maxWidth: .infinity) }
                Button { answer(true) } label: { Text("Show PIN").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
            .allowsHitTesting(isReady)
        }
        .frame(maxHeight: .infinity)
        .task(id: request) {
            isReady = false
            try? await Task.sleep(for: .seconds(0.8))
            isReady = !Task.isCancelled
        }
    }
}

/// On the receiving Mac.
private struct PINLabel: View {
    let shown: PINShown

    var body: some View {
        VStack(spacing: 6) {
            Text("Type this PIN on \(shown.name)").font(.callout).foregroundStyle(.black.opacity(0.65)).lineLimit(1).truncationMode(.middle)
            Text(shown.pin)
                .font(.system(size: 64, weight: .bold, design: .rounded).monospacedDigit())
                .kerning(10)
                .padding(.leading, 10)   // evens out the space after the last digit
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
        VStack(spacing: 14) {
            Text(asked.isRetry ? "Wrong PIN. Try again." : "Type the PIN from \(asked.name)")
                .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            TextField("PIN", text: $pin)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                .multilineTextAlignment(.center)
                .frame(width: 180)
                .focused($isFocused)
                .onChange(of: pin) {
                    let digits = String(pin.filter { ("0"..."9").contains($0) }.prefix(4))
                    if digits != pin { pin = digits } else if digits.count == 4 { enter(digits) }
                }
            Button("Cancel") { enter(nil) }.keyboardShortcut(.cancelAction)
        }
        .frame(maxHeight: .infinity)
        .onAppear { isFocused = true }
    }
}
