import SwiftUI
import UIKit

/// A surface backed by `SillTouchEngine`:
/// - Sill Multi-Finger Trackpad mode: presents fingers to macOS via the emulated USB Magic Trackpad 2
///   (2-finger scroll/pinch), Mac-native 3-finger drag, plus optional tap-to-click / hold-to-drag.
/// - Direct Touch Pointer mode (Sill full-screen style): Port 3 USB absolute pointer
///   (tap to click at location, hold for right-click, hold + drag 1:1, swipe for Magic Trackpad 2 scroll).
/// - Both modes: 4-finger tap OR 4-finger long press cleanly toggles the floating HUD capsule.
struct Trackpad: UIViewRepresentable {
    /// Four fingers tapped or held together: the session toggles its floating controls.
    static let revealTap = Notification.Name("henge.trackpad.revealTap")

    var acceptsInput = true
    var tabletop = false
    var notebookReference: CGSize? = nil
    var onContact: (() -> Void)? = nil
    var touchMode: TrackpadTouchMode = .trackpad
    var screenRect: CGRect = .zero
    var pointerSpeed: Double = 1.0
    var scrollSpeed: Double = 0.3
    var reverseScrolling: Bool = false
    var scrollFactor: Double = 1
    var onToggleHud: (() -> Void)? = nil

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        applyConfig(to: view)
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        applyConfig(to: view)
    }

    private func applyConfig(to view: Surface) {
        if view.isUserInteractionEnabled && !acceptsInput { view.resetInput() }
        view.isUserInteractionEnabled = acceptsInput
        if view.notebookReference != notebookReference || view.tabletop != tabletop {
            view.resetInput()
            view.notebookReference = notebookReference
            view.tabletop = tabletop
        }
        view.onContact = onContact
        view.screenRect = screenRect
        view.pointerSpeed = pointerSpeed
        view.scrollSpeed = scrollSpeed
        view.scrollFactor = scrollFactor
        view.reverseScrolling = reverseScrolling
        view.onToggleHud = onToggleHud
        view.setTouchMode(touchMode)
    }

    final class Surface: UIView, UIPointerInteractionDelegate {
        private static let clickPulseDuration: TimeInterval = 0.020

        var tabletop = false
        private let engine = SillTouchEngine(mode: .trackpad)
        private var holdTimer: Timer?
        private var fourFingerHoldTimer: Timer?
        private var pendingClickReleaseTimer: Timer?
        private var pendingClickReleaseAction: (() -> Void)?
        private let lightBuzz = UIImpactFeedbackGenerator(style: .light)
        private let mediumBuzz = UIImpactFeedbackGenerator(style: .medium)
        private var touchesLogged = 0

        var screenRect: CGRect = .zero
        var pointerSpeed: Double = 1.0
        var scrollSpeed: Double = 0.3
        var reverseScrolling: Bool = false
        var scrollFactor: Double = 1
        var onToggleHud: (() -> Void)?

        var notebookReference: CGSize? = nil
        var onContact: (() -> Void)?
        private var tapsClick: Bool { notebookReference != nil || VolumeClicks.inputMode == .touchscreen }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isMultipleTouchEnabled = true
            backgroundColor = .clear
            addInteraction(UIPointerInteraction(delegate: self))
        }

        /// Over the Mac there is only the Mac's pointer, if iPadOS hasn't locked its own away.
        func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? { .hidden() }

        required init?(coder: NSCoder) { fatalError("made in code") }

        override func willMove(toWindow newWindow: UIWindow?) {
            if newWindow == nil { resetInput() }
            super.willMove(toWindow: newWindow)
        }

        func resetInput() {
            cancelHold()
            cancelFourFingerHold()
            flushPendingClickRelease()
            execute(engine.cancelAll(tsMs: SillTouchEngine.ms(ProcessInfo.processInfo.systemUptime)).actions)
        }

        func setTouchMode(_ mode: TrackpadTouchMode) {
            if engine.mode != mode { flushPendingClickRelease() }
            let result = engine.switchMode(to: mode, tsMs: SillTouchEngine.ms(ProcessInfo.processInfo.systemUptime))
            if result.cancelHoldTimer { cancelHold() }
            if result.cancelFourFingerHoldTimer { cancelFourFingerHold() }
            execute(result.actions)
        }

        private var pad: SessionHUDPolicy.NotebookInput? {
            notebookReference.map { .init(size: bounds.size, reference: $0) }
        }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            guard let pad else { return super.point(inside: point, with: event) }
            return pad.contains(point, starting: true)
        }

        // UIKit keeps delivering a captured touch outside its original view.
        // Reject outside lifts to prevent clicks, but retain tracking during motion.
        private func crossedEdge(_ touches: Set<UITouch>) -> Bool {
            guard let pad else { return false }
            return touches.contains { touch in
                touch.type != .indirectPointer && !pad.contains(touch.location(in: self), starting: false)
            }
        }

        private func makeSamples(_ touches: Set<UITouch>) -> [SillTouchSample] {
            let area = pad
            return touches.compactMap { touch in
                guard touch.type != .indirectPointer else { return nil }
                let current = touch.location(in: self)
                let previous = touch.previousLocation(in: self)
                if touch.phase == .began, let area, !area.contains(current, starting: true) { return nil }
                return SillTouchSample(
                    token: ObjectIdentifier(touch).hashValue,
                    location: area?.mapped(current) ?? current,
                    previousLocation: area?.mapped(previous) ?? previous,
                    timestamp: touch.timestamp
                )
            }
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            let samples = makeSamples(touches)
            guard !samples.isEmpty else { return }
            if engine.activeFingerCount > 0, let all = event?.touches(for: self) {
                // A missing end callback must not turn a new tap into a
                // multi-finger gesture. Count only continuing contacts.
                let live = all.filter { !touches.contains($0) && $0.phase != .ended && $0.phase != .cancelled }
                if engine.hasMissingContact(in: Set(live.map { ObjectIdentifier($0).hashValue })) {
                    resetInput()
                }
            }
            flushPendingClickRelease()
            if engine.activeFingerCount == 0 {
                onContact?()
                lightBuzz.prepare()
                mediumBuzz.prepare()
            }
            let result = engine.touchesBegan(
                samples,
                viewSize: notebookReference ?? bounds.size,
                screenRect: screenRect,
                tapsClick: tapsClick,
                now: samples.map(\.timestamp).min() ?? ProcessInfo.processInfo.systemUptime,
                tabletop: tabletop
            )
            if result.cancelHoldTimer { cancelHold() }
            if result.cancelFourFingerHoldTimer { cancelFourFingerHold() }
            execute(result.actions)
            if result.armHoldTimer { armHold() }
            if result.armFourFingerHoldTimer { armFourFingerHold() }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            // UIKit may split the pair into changed and stationary sets.
            // Sample the complete active pair once at the event timestamp.
            var contacts = touches
            if tabletop, engine.activeFingerCount == 2, let all = event?.touches(for: self) {
                contacts.formUnion(all.filter { $0.phase == .stationary || $0.phase == .moved })
            }
            let samples = makeSamples(contacts)
            guard !samples.isEmpty else { return }
            let ts = event?.timestamp ?? samples[0].timestamp
            let result = engine.touchesMoved(
                samples,
                viewSize: notebookReference ?? bounds.size,
                screenRect: screenRect,
                tapsClick: tapsClick,
                pointerSpeed: pointerSpeed,
                scrollSpeed: scrollSpeed,
                reverseScrolling: reverseScrolling,
                frameTimestamp: ts,
                scrollFactor: scrollFactor
            )
            if result.cancelHoldTimer { cancelHold() }
            if result.cancelFourFingerHoldTimer { cancelFourFingerHold() }
            execute(result.actions)
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            let outside = crossedEdge(touches)
            // Keep the remaining contact eligible for a replacement finger.
            if outside && engine.activeFingerCount != 2 { resetInput(); return }
            endTouches(touches, suppressTap: outside)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            resetInput()
        }

        private func endTouches(_ touches: Set<UITouch>, suppressTap: Bool) {
            let tokens = touches.compactMap { touch -> Int? in
                guard touch.type != .indirectPointer else { return nil }
                return ObjectIdentifier(touch).hashValue
            }
            guard !tokens.isEmpty else { return }
            let time = touches.map(\.timestamp).max() ?? ProcessInfo.processInfo.systemUptime
            let result = engine.touchesEnded(
                tokens,
                finalSamples: makeSamples(touches),
                tapsClick: tapsClick,
                tsMs: SillTouchEngine.ms(time),
                now: time,
                suppressTap: suppressTap,
                scrollFactor: scrollFactor
            )
            if result.cancelHoldTimer { cancelHold() }
            if result.cancelFourFingerHoldTimer { cancelFourFingerHold() }
            execute(result.actions)
        }

        private func execute(_ actions: [SillTouchAction]) {
            var idx = 0
            while idx < actions.count {
                let action = actions[idx]

                if case let .mouseButton(button, true) = action,
                   idx + 1 < actions.count,
                   case let .mouseButton(nextButton, false) = actions[idx + 1],
                   button == nextButton {
                    flushPendingClickRelease()
                    HardwareMouse.shared.discardPendingMoves()
                    henge_vm_mouse_button(button, 1)
                    scheduleClickRelease {
                        HardwareMouse.shared.discardPendingMoves()
                        henge_vm_mouse_button(button, 0)
                    }
                    idx += 2
                    continue
                }

                if case let .absolutePointer(x, y, buttons) = action,
                   buttons != 0,
                   idx + 1 < actions.count,
                   case let .absolutePointer(nx, ny, nextButtons) = actions[idx + 1],
                   nextButtons == 0 {
                    flushPendingClickRelease()
                    henge_vm_absolute_pointer(x, y, buttons)
                    scheduleClickRelease {
                        henge_vm_absolute_pointer(nx, ny, 0)
                    }
                    idx += 2
                    continue
                }

                switch action {
                case let .hidTouch(id, phase, x, y, tsMs):
                    henge_vm_touch(id, phase, x, y, tsMs)
                    if phase == 0 && HardwareMouse.traceInput && touchesLogged < 12 {
                        touchesLogged += 1
                        HengeLog.log("input", "trackpad: finger \(id) down at \(x),\(y)")
                    }
                case let .hidTouchFrame(tsMs):
                    henge_vm_touch_frame(tsMs)
                case let .mouseMove(dx, dy):
                    henge_vm_mouse_move(dx, dy)
                case let .mouseButton(button, down):
                    if !down { flushPendingClickRelease() }
                    HardwareMouse.shared.discardPendingMoves()
                    henge_vm_mouse_button(button, down ? 1 : 0)
                case let .mouseScroll(dx, dy):
                    henge_vm_mouse_scroll(dx, dy)
                case let .absolutePointer(x, y, buttons):
                    if buttons == 0 { flushPendingClickRelease() }
                    henge_vm_absolute_pointer(x, y, buttons)
                case .absoluteCancel:
                    flushPendingClickRelease()
                    henge_vm_absolute_cancel()
                case .hapticLight:
                    lightBuzz.impactOccurred()
                case .hapticMedium:
                    mediumBuzz.impactOccurred()
                case .toggleHud:
                    if let onToggleHud {
                        onToggleHud()
                    } else {
                        NotificationCenter.default.post(name: Trackpad.revealTap, object: nil)
                    }
                case .releaseStickyKeys:
                    StickyKeys.shared.releaseAll()
                }
                idx += 1
            }
        }

        private func scheduleClickRelease(_ release: @escaping () -> Void) {
            pendingClickReleaseTimer?.invalidate()
            pendingClickReleaseAction = release
            let timer = Timer(timeInterval: Self.clickPulseDuration, repeats: false) { [weak self] _ in
                self?.flushPendingClickRelease()
            }
            RunLoop.main.add(timer, forMode: .common)
            pendingClickReleaseTimer = timer
        }

        private func flushPendingClickRelease() {
            pendingClickReleaseTimer?.invalidate()
            pendingClickReleaseTimer = nil
            if let release = pendingClickReleaseAction {
                pendingClickReleaseAction = nil
                release()
            }
        }

        private func armHold() {
            cancelHold()
            let timer = Timer(timeInterval: SillTouchEngine.holdDelay, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.execute(self.engine.fireHoldTimer())
            }
            RunLoop.main.add(timer, forMode: .common)
            holdTimer = timer
        }

        private func cancelHold() {
            holdTimer?.invalidate()
            holdTimer = nil
        }

        private func armFourFingerHold() {
            cancelFourFingerHold()
            let timer = Timer(timeInterval: SillTouchEngine.fourFingerHoldDelay, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.execute(self.engine.fireFourFingerHoldTimer())
            }
            RunLoop.main.add(timer, forMode: .common)
            fourFingerHoldTimer = timer
        }

        private func cancelFourFingerHold() {
            fourFingerHoldTimer?.invalidate()
            fourFingerHoldTimer = nil
        }
    }
}

/// One mouse button you can hold: down when touched, up when let go.
struct MouseButton: View {
    let title: String
    let button: Int32
    @State private var down = false

    var body: some View {
        Text(title)
            .font(.system(size: 15))
            .foregroundStyle(down ? Desk.text : Desk.dim)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(down ? Desk.raised : Color.clear)
            .contentShape(Rectangle())
            .onDisappear {
                if down { down = false; henge_vm_mouse_button(button, 0) }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !down else { return }
                        down = true
                        henge_vm_mouse_button(button, 1)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    .onEnded { _ in
                        down = false
                        henge_vm_mouse_button(button, 0)
                        StickyKeys.shared.releaseAll()
                    }
            )
            .accessibilityLabel(title)
    }
}
