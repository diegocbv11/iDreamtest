import SwiftUI

struct DuoKeyboardOptions: View {
    @Environment(\.locale) private var interfaceLocale
    @AppStorage(DuoKeyboardMode.key) private var mode = DuoKeyboardMode.off

    private func selection(_ item: DuoKeyboardMode) -> Binding<Bool> {
        Binding(get: { mode == item }, set: { mode = $0 ? item : .off })
    }

    var body: some View {
        let _ = interfaceLocale
        Toggle(L10n.text("Floating keyboard button"), isOn: selection(.floating))
        Toggle(L10n.text("Open keyboard when tapping text fields"), isOn: selection(.fields))
            .disabled(mode == .floating)
        Text(mode == .floating
             ? L10n.text("The Mac starts in Direct Touch mode. Tap with four fingers to switch to the mouse. Drag the button to move it. Tap X to hide the keyboard. When folded, use the shortcut bar. In desk mode, use the built-in keyboard.")
             : L10n.text("To detect text fields, install DuoFocus on the virtual Mac under Details › Keyboard. Tap with four fingers to show the toolbar. Both shortcuts are suspended in desk mode."))
            .font(.footnote).foregroundStyle(.secondary)
    }
}

// A free function keeps the C callback independent of Swift metatype captures.
private func duoFieldConfirmed(_ token: UInt64) {
    DispatchQueue.main.async {
        NotificationCenter.default.post(name: DuoField.confirmed, object: NSNumber(value: token))
    }
}

/// The app gets only the ID of a recent primary tap, never text or field metadata.
enum DuoField {
    static let confirmed = Notification.Name("henge.duo.confirmedField")
    static func probe() -> UInt64 { hv_field_tap(duoFieldConfirmed) }

    // Download the signed guest bundle from the VM-only share. The user explicitly
    // runs the command in Terminal. Don't submit commands to an unknown surface.
    static let install = "mkdir -p ~/Applications && cd ~/Applications && curl -fsS --noproxy '*' http://10.0.2.4/.henge/DuoFocus.zip -o DuoFocus.zip && unzip -oq DuoFocus.zip && open DuoFocus.app --args --enable-at-login"
}

struct DuoFocusSetup: View {
    @Environment(\.locale) private var interfaceLocale
    @State private var copied = false
    @State private var connected = false

    var body: some View {
        let _ = interfaceLocale
        Section(L10n.text("Keyboard")) {
            LabeledContent("DuoFocus", value: connected ? L10n.text("Connected") : L10n.text("Waiting for the Mac and permission"))
            Text(L10n.text("If DuoFocus is running, quit it from the keyboard icon on the Mac. Run the command below in Terminal on the virtual Mac to install or update the helper and launch it at login. Allow Accessibility access and confirm Login Items if prompted. To disable it, use the DuoFocus menu."))
            Text(DuoField.install).font(.footnote.monospaced()).textSelection(.enabled)
            Button(copied ? L10n.text("Command copied") : L10n.text("Copy command")) {
                UIPasteboard.general.string = DuoField.install
                copied = true
            }
            Text(L10n.text("Use Paste on the DuoDesk toolbar. The helper checks whether the tapped field has focus without reading its contents. Requires a signed-in session and an accessible, editable field. Unavailable at login or on the lock screen."))
                .font(.footnote).foregroundStyle(.secondary)
        }
        .task {
            while !Task.isCancelled {
                connected = hv_field_ready() != 0
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }
}

struct DuoKeyboardButton: View {
    @Environment(\.locale) private var interfaceLocale
    let area: CGRect
    let screen: CGRect
    let opened: Bool
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage("duo.dockButton.x") private var savedX = -1.0
    @AppStorage("duo.dockButton.y") private var savedY = -1.0
    @GestureState private var drag: CGSize? = nil

    var body: some View {
        let _ = interfaceLocale
        let bounds = DuoButtonBounds(area: area, screen: screen)
        let origin = bounds.point(x: savedX, y: savedY)
        let location = bounds.moved(origin, by: drag ?? .zero)
        let move = DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($drag) { value, state, _ in state = value.translation }
            .onEnded { value in
                let end = bounds.moved(origin, by: value.translation)
                let unit = bounds.unit(end)
                savedX = unit.x
                savedY = unit.y
            }
        let tap = TapGesture().onEnded { toggle() }
        Image(systemName: opened ? "xmark" : "keyboard")
            .font(.system(size: 18, weight: .medium))
            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: opened)
            .foregroundStyle(.white)
            .frame(width: 42, height: 42)
            .background(.black.opacity(reduceTransparency ? 0.88 : 0.22), in: Circle())
            .deskGlass(in: Circle())
            .overlay(Circle().stroke(.white.opacity(0.20), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.20), radius: 4, y: 2)
            .scaleEffect(drag == nil || reduceMotion ? 1 : 1.10)
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.8), value: drag != nil)
            .frame(width: 48, height: 48)
            .contentShape(Circle())
            .gesture(move.exclusively(before: tap))
            .accessibilityLabel(opened ? L10n.text("Close keyboard") : L10n.text("Open keyboard"))
            .accessibilityHint(L10n.text("Drag to reposition"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { toggle() }
            .position(location)
    }
}
