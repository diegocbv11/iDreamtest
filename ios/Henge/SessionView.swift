import SwiftUI
import GameController

/// A running Mac. Upright, its screen sits above a trackpad; on its side the screen fills the device
/// and is its own trackpad. Zoomed in, the screen fills the device either way and follows the pointer.
/// A keyboard, trackpad or mouse attached to an iPad works throughout.
struct SessionView: View {
    @Environment(\.locale) private var interfaceLocale
    let mac: VirtualMac
    let close: () -> Void

    @StateObject private var display = DisplayRouter()
    @State private var error: String?
    @State private var state: Int32 = 0
    @State private var bootAttempt = 0
    @State private var lockedDisplay = false
    @State private var recoveryBootHops = 0
    @State private var retainedSnapshot = false
    @State private var confirmDiscard = false
    @State private var cpusOn: Int32 = 0
    @State private var userCode = false
    @State private var blocksPerSecond: Double = 0
    @State private var framesOut: UInt64 = 0
    @State private var accountTyping: Task<Void, Never>?
    @State private var confirmCacheReset = false
    @State private var renewingNetwork = false
    @State private var networkNotice = ""
    @State private var framesIn: UInt64 = 0
    @State private var log: [String] = []
    @State private var started = Date()
    @State private var thermalState = ProcessInfo.processInfo.thermalState
    @State private var bootRAM: UInt64 = 0 /* what the Mac was started with, which a save is for */
    @State private var requestedRAMMB = 0
    @State private var bootCPUs: Int = 4
    @State private var ramMode: Int32 = 0
    @State private var runningMac: VirtualMac?
    @AppStorage("henge.matchScreenColors") private var matchScreenColors = true
    @AppStorage(CameraForwarder.qualityKey) private var cameraQuality = "1080p"
    @State private var copiedTerminalTag: String? = nil
    @AppStorage("henge.display.brightness") private var screenBrightness = 1.0
    @AppStorage("henge.cursor.scale") private var cursorScale = Device.isPad ? 1 : 3
    @AppStorage("henge.cursor.sharp") private var sharpCursor = true
    @AppStorage(HardwareMouse.speedKey) private var mouseSpeed = 1.0
    @AppStorage(HardwareMouse.reverseKey) private var reverseScrolling = false
    @AppStorage(HardwareMouse.scrollSpeedKey) private var scrollSpeed = 0.3
    @AppStorage(TrackpadTouchMode.storageKey) private var touchModeRaw = TrackpadTouchMode.trackpad.rawValue

    @State private var sessionTouch: TrackpadTouchMode?
    @State private var keyboard: SessionHUDPolicy.KeyboardPresentation = .none
    @StateObject private var sillKeyboard = SillKeyboardController()
    @State private var zoomed = false
    @State private var showDetails = false
    @State private var showScrollOptions = false
    @AppStorage(SillTouchEngine.glideKey) private var glide = SillTouchEngine.defaultGlide
    @AppStorage(SillTouchEngine.scrollFactorKey) private var touchScroll = SillTouchEngine.defaultScrollFactor
    @AppStorage(SessionHUDPolicy.openFitKey) private var fullDesktop = true
    @State private var priorKeyboard: SessionHUDPolicy.KeyboardPresentation = .none
    @State private var priorZoom = false
    @State private var usingLowerPad = false
    @AppStorage("duo.table") private var tableMode = true
    @AppStorage("duo.compact") private var compactPad = false
    @AppStorage("duo.clean") private var cleanScreen = true
    @AppStorage(DuoKeyboardMode.key) private var keyboardMode = DuoKeyboardMode.off
    @State private var pendingField: UInt64 = 0
    @AppStorage("duo.cool") private var earlyCooling = false
    @State private var folded = false
    @State private var closed = false
    @State private var controlsHidden = !Device.isPad && (UserDefaults.standard.object(forKey: "duo.clean") as? Bool ?? true)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var docked: Bool {
        tableMode && folded && !display.isExternal
    }

    private func applyCursor() {
        let hidden = touchMode == .directPointer && !(docked && usingLowerPad)
        henge_vm_set_cursor_style(hidden ? 0 : Int32(cursorScale), sharpCursor ? 1 : 0)
    }

    private func selectSurface(lower: Bool) {
        guard usingLowerPad != lower else { return }
        usingLowerPad = lower
        applyCursor()
    }
    @State private var showRevealHint = false
    @AppStorage("henge.controls.hintsShown") private var revealHintsShown = 0
    @State private var pointerRefused = false
    @AppStorage(VolumeClicks.inputModeKey) private var inputMode = VolumeClicks.InputMode.touchscreen
    @AppStorage(VolumeClicks.modeKey) private var volumeMode = VolumeClicks.Mode.delayHold
    /// Once per install: macOS's moving wallpapers and aerial screen saver are video, decoded by the emulated
    /// CPUs (a phone ran about 30% faster with a still one).
    @AppStorage("henge.tips.stillWallpaperShown") private var stillWallpaperTipShown = false
    @State private var showWallpaperTip = false
    @State private var confirmStop = false
    @State private var zoomCentre = CGPoint(x: 0.5, y: 0.5) // where the zoomed view is, 0...1 of the Mac's screen
    @State private var map: UIImage?
    @State private var zoomFollowing: Task<Void, Never>?
    @State private var helperRunning = false
    @State private var shown = CGSize(width: 0.5, height: 0.5) // how much of the Mac's screen the zoomed view shows
    @Environment(\.scenePhase) private var scenePhase


    private var touchMode: TrackpadTouchMode {
        keyboardMode.input(phone: !Device.isPad, docked: docked,
                           saved: TrackpadTouchMode(rawValue: touchModeRaw) ?? .trackpad,
                           choice: sessionTouch)
    }

    private var systemIMEBinding: Binding<Bool> {
        Binding(
            get: { keyboard == .systemIME },
            set: { on in keyboard = on ? .systemIME : (keyboard == .systemIME ? .none : keyboard) }
        )
    }

    private var launcher: DuoKeyboardMode {
        keyboardMode.available(phone: !Device.isPad, docked: docked, running: state == 1,
            availableForInput: scenePhase == .active && !pointerNeeded, keyboard: keyboard)
    }

    private func cancelField() {
        guard pendingField != 0 else { return }
        pendingField = 0
        hv_field_cancel()
    }

    private func checkField() {
        guard launcher == .fields else { return }
        pendingField = DuoField.probe()
    }

    private func openFromShortcut() {
        guard launcher != .off else { return }
        cancelField()
        // Leave the four-finger HUD alone. Only the keyboard opens.
        keyboard = .sill
    }

    @ViewBuilder private func launcherButton(_ layout: Layout) -> some View {
        if launcher == .floating && !layout.duo.cover {
            let insets = layout.insets
            let bottom = layout.duo.portrait ? layout.screen.maxY : layout.full.height - max(0, insets.bottom - 16)
            let area = CGRect(x: insets.leading, y: insets.top,
                              width: max(1, layout.full.width - insets.leading - insets.trailing),
                              height: max(1, bottom - insets.top))
            DuoKeyboardButton(area: area, screen: layout.screen, opened: keyboard != .none) {
                guard launcher == .floating else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if keyboard == .none {
                    openFromShortcut()
                } else {
                    sillKeyboard.releaseAll()
                    keyboard = .none
                }
            }
            .transition(reduceMotion ? .identity : .opacity)
            .zIndex(18)
        }
    }

    private func keyboardAnimation(_ layout: Layout) -> Animation? {
        guard !reduceMotion else { return nil }
        if layout.duo.portrait { return .easeInOut(duration: 0.19) }
        return docked || (!Device.isPad && keyboardMode != .off) ? .easeOut(duration: 0.16) : nil
    }

    @ViewBuilder private func sessionDeck(_ layout: Layout) -> some View {
        if docked {
            notebookBase(layout)
                .frame(width: layout.full.width, height: layout.full.height / 2)
                .offset(y: layout.full.height / 2)
        } else if layout.duo.portrait {
            let rect = DuoLayout.keyboardRect(size: layout.full, toolbarY: layout.toolsY)
            sessionKeyboard(docked: false, portraitBottom: layout.insets.bottom)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
        } else {
            sessionKeyboard(docked: false)
                .frame(width: layout.full.width, height: layout.full.height)
        }
    }

    private func screenShape(_ layout: Layout, rim: CGFloat = 0) -> UnevenRoundedRectangle {
        let table = docked && !zoomed
        let base: CGFloat = table ? 8 : (layout.fillsPhone || layout.preserveCorners ? 0 : 15)
        let top = (table ? DuoLayout.topRadius(width: layout.screen.width) : base) + rim
        return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: base + rim,
                                      bottomTrailingRadius: base + rim, topTrailingRadius: top, style: .continuous)
    }

    private func toggleControlsFromGesture() {
        cancelField()
        if docked {
            toggleSillKeyboard()
            return
        }
        var hidden = controlsHidden
        var kb = keyboard
        var hint = showRevealHint
        SessionHUDPolicy.toggleControls(controlsHidden: &hidden, keyboard: &kb, showRevealHint: &hint)
        controlsHidden = hidden
        keyboard = kb
        showRevealHint = hint
        if hidden {
            sillKeyboard.releaseAll()
        }
    }

    private func toggleSillKeyboard() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if keyboard == .none {
            keyboard = .sill
        } else {
            sillKeyboard.releaseAll()
            keyboard = .none
        }
    }

    var body: some View {
        let _ = interfaceLocale
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            let full = CGSize(width: geo.size.width + insets.leading + insets.trailing,
                              height: geo.size.height + insets.top + insets.bottom)
            let landscape = full.width > full.height
            let layout = Layout(
                full: full,
                insets: insets,
                landscape: landscape,
                duo: DuoLayout(size: full, duo: !Device.isPad && (Device.marketingName == "iPhone Duo" || min(full.width, full.height) >= 500),
                               closed: closed, table: docked, zoom: zoomed),
                zoomed: zoomed,
                typing: keyboard == .systemIME,
                docked: docked,
                compact: compactPad && !Device.isPad && (closed || full.width < 500),
                direct: touchMode == .directPointer,
                protectCorners: fullDesktop && !Device.isPad && !closed && !display.isExternal && (min(full.width, full.height) >= 500 || Device.marketingName == "iPhone Duo"),
                centre: zoomCentre,
                aspect: mac.aspect
            )
            ZStack(alignment: .topLeading) {
                (landscape || zoomed || docked ? Color.black : Desk.page)
                if docked && !zoomed {
                    // Fill the top shell independently of the guest's aspect fit.
                    let radius = DuoLayout.shellRadius(screen: layout.screen)
                    UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .circular)
                        .fill(Self.aluminum)
                        .frame(width: full.width, height: full.height / 2)
                        .allowsHitTesting(false)
                }
                // One view in every layout: it holds the layer the engine draws into.
                BootDisplay(display: display, role: .device,
                            request120: lockedDisplay && state == 1 && scenePhase == .active && !display.isExternal)
                    .opacity(display.isExternal ? 0 : 1)
                    .overlay {
                        if display.isExternal && state != 2 {
                            VStack(spacing: 8) {
                                Image(systemName: "display").font(.largeTitle)
                                Text(L10n.text("Mac display output to external monitor")).font(.headline)
                                Text(L10n.text("Use touchscreen, keyboard, or external mouse to control."))
                                    .font(.subheadline)
                            }
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding()
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .frame(width: layout.screen.width, height: layout.screen.height)
                    .clipShape(screenShape(layout))
                    .background {
                        if docked && !zoomed {
                            // Outside the guest pixels, with no change to the input rect.
                            screenShape(layout, rim: 1)
                                .fill(Color.black).padding(-1).allowsHitTesting(false)
                        }
                    }
                    .overlay {
                        if !(docked && !zoomed) && !layout.fillsPhone && !layout.preserveCorners {
                            RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 0.5)
                        }
                    }
                    .position(x: layout.screen.midX, y: layout.screen.midY)
                    .frame(width: full.width, height: docked ? full.height / 2 : full.height, alignment: .topLeading)
                    .clipped()
                if state != 2 {
                    Trackpad(
                        acceptsInput: state == 1 && scenePhase == .active && !pointerNeeded,
                        onContact: { cancelField(); selectSurface(lower: false) },
                        onPrimaryTap: launcher == .fields ? checkField : nil,
                        touchMode: touchMode,
                        screenRect: layout.screen.offsetBy(dx: -layout.touch.minX, dy: -layout.touch.minY),
                        pointerSpeed: mouseSpeed,
                        scrollSpeed: scrollSpeed,
                        reverseScrolling: reverseScrolling,
                        scrollFactor: Device.isPad ? 1 : SillTouchEngine.guestScroll(touchScroll, osName: mac.osName),
                        glide: reduceMotion || Device.isPad ? 0 : glide,
                        onToggleHud: layout.duo.pinBar ? toggleSillKeyboard : toggleControlsFromGesture
                    )
                    .frame(width: layout.touch.width, height: layout.touch.height)
                    .position(x: layout.touch.midX, y: layout.touch.midY)
                    if inputMode == .volumeButtons && volumeMode == .intercept {
                        // The capture interaction must live in the SwiftUI hierarchy to receive
                        // the volume-button events; it passes touches through to the trackpad.
                        CaptureInteractionView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .allowsHitTesting(false)
                    }
                    launcherButton(layout)
                    if keyboard == .sill {
                        sessionDeck(layout)
                            .transition(keyboardAnimation(layout) != nil ? .offset(y: layout.duo.portrait ? 22 : 12).combined(with: .opacity) : .identity)
                            .zIndex(15)
                    }
                    if docked {
                        if keyboard == .none {
                            uprightControls(layout)
                                .transition(.opacity)
                                .zIndex(10)
                        }
                    } else if !layout.fillsPhone {
                        uprightControls(layout)
                            .allowsHitTesting(layout.duo.portrait || keyboard != .sill)
                            .zIndex(10)
                    } else {
                        floatingControls(layout)
                            .zIndex(10)
                    }
                    if !docked && pointerRefused && !showRevealHint {
                        Label(L10n.text("Set DuoDesk to full screen to pass trackpad or mouse input to the virtual Mac"), systemImage: "cursorarrow.rays")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18).padding(.vertical, 12)
                            .deskGlass(in: Capsule())
                            .position(x: full.width / 2, y: insets.top + 40)
                            .transition(.opacity)
                            .allowsHitTesting(false)
                    }
                    if !docked && showRevealHint {
                        Label(L10n.text("Tap with four fingers to show the toolbar"), systemImage: "hand.tap")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18).padding(.vertical, 12)
                            .deskGlass(in: Capsule())
                            .position(x: full.width / 2, y: insets.top + 40)
                            .transition(.opacity)
                            .allowsHitTesting(false)
                    }
                    if !docked && showWallpaperTip && !showRevealHint && !pointerRefused {
                        Label(L10n.text("Tip: Switch to a solid static wallpaper and set Screen Saver to \"Never\" in macOS System Settings for noticeably smoother performance."), systemImage: "speedometer")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: min(full.width - 40, 520))
                            .padding(.horizontal, 18).padding(.vertical, 12)
                            .deskGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .position(x: full.width / 2, y: insets.top + 56)
                            .transition(.opacity)
                            .allowsHitTesting(false)
                    }
                }
                if state == 2 {
                    StoppedMacView(outcome: henge_vm_exit_outcome(), reason: String(cString: henge_vm_exit_reason()),
                                   start: { bootAttempt += 1 }, close: close)
                        .frame(width: min(layout.touch.width - 32, 360))
                        .position(x: layout.touch.midX, y: layout.fillsPhone ? layout.touch.midY : layout.pad.midY)
                }
                if let error { errorCard(error, layout) }
                KeyboardCatcher(
                    active: systemIMEBinding,
                    switchToSill: {
                        keyboard = .sill
                    }
                )
                .frame(width: 0, height: 0)
            }
            .frame(width: full.width, height: full.height)
            .ignoresSafeArea()
            .animation(keyboardAnimation(layout), value: keyboard)
            .animation(.easeInOut(duration: 0.24), value: zoomed)
            .animation(.easeInOut(duration: 0.22), value: controlsHidden)
            .animation(.easeInOut(duration: 0.25), value: showRevealHint)
            .animation(.easeInOut(duration: 0.25), value: showWallpaperTip)
            .onReceive(NotificationCenter.default.publisher(for: UIPointerLockState.didChangeNotification)) { _ in
                pointerRefused = PointerLock.refused
            }
            .onReceive(NotificationCenter.default.publisher(for: .GCMouseDidConnect)) { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { pointerRefused = PointerLock.refused }
            }
            .onChange(of: launcher) { _ in cancelField() }
            .onReceive(NotificationCenter.default.publisher(for: DuoField.confirmed)) { notice in
                guard launcher == .fields, pendingField != 0,
                      let id = notice.object as? NSNumber, id.uint64Value == pendingField else { return }
                openFromShortcut()
            }
            .onReceive(NotificationCenter.default.publisher(for: Trackpad.revealTap)) { _ in
                toggleControlsFromGesture()
            }
            .background {
                if #available(iOS 27.1, *), !Device.isPad {
                    HingeMonitor(folded: $folded, closed: $closed)
                }
            }
            .onChange(of: docked) { active in
                showScrollOptions = false
                sillKeyboard.releaseAll()
                if active {
                    priorKeyboard = keyboard
                    priorZoom = zoomed
                    zoomed = false
                    if state != 2 { keyboard = .sill }
                } else {
                    keyboard = state == 2 ? .none : priorKeyboard
                    zoomed = priorZoom
                }
                usingLowerPad = false
                applyCursor()
            }
            .onChange(of: keyboard) { value in
                if value != .sill { showScrollOptions = false; selectSurface(lower: false) }
            }
            .onAppear { shown = layout.shown }
            .onChange(of: layout.shown) { shown = $0 }
        }
        .statusBarHidden(zoomed || docked || Device.isPad || (fullDesktop && !closed && Device.marketingName == "iPhone Duo"))
        .persistentSystemOverlays(.hidden)
        .sheet(isPresented: $showDetails) { details }
        .confirmationDialog(L10n.format("Force shut down \"%@\"?", String(describing: mac.name)), isPresented: $confirmStop, titleVisibility: .visible) {
            Button(L10n.text("Force Shut Down"), role: .destructive) { finish() }
        } message: {
            Text(L10n.text("This immediately cuts power to the virtual Mac. Any unsaved files or progress will be lost."))
        }
        .onChange(of: zoomed) { on in
            zoomFollowing?.cancel()
            zoomFollowing = on ? Task { await followPointer() } : nil
        }
        .onChange(of: pointerNeeded) { PointerLock.set(!$0) }
        .onChange(of: scenePhase) { phase in
            let currentMac = runningMac ?? mac
            if phase != .active { accountTyping?.cancel() }
            guard phase != .active else {
                display.refresh()
                state = henge_vm_state()
                InstantResume.cameBack(currentMac) { state = 1 }
                return
            }
            HardwareKeys.releaseAll()
            sillKeyboard.releaseAll()
            HardwareMouse.shared.releaseButtons()
            henge_vm_absolute_cancel()
            VolumeClicks.shared.releaseButtons()
            if phase == .inactive { InstantResume.pause() }
            if phase == .background && bootRAM > 0 { InstantResume.suspend(currentMac, ramMB: bootRAM, cpus: bootCPUs) }
        }
        .onChange(of: showDetails) { showing in
            if showing { accountTyping?.cancel(); HardwareKeys.releaseAll(); StickyKeys.shared.releaseAll(); sillKeyboard.releaseAll() }
        }
        .onChange(of: confirmStop) { showing in
            if showing { accountTyping?.cancel(); HardwareKeys.releaseAll(); StickyKeys.shared.releaseAll(); sillKeyboard.releaseAll() }
        }
        .onChange(of: earlyCooling) { _ in applyHostHeat(ProcessInfo.processInfo.thermalState) }
        .onChange(of: scrollSpeed) { value in HardwareMouse.shared.updateScrollSpeed(value) }
        .onChange(of: cursorScale) { _ in applyCursor() }
        .onChange(of: sharpCursor) { _ in applyCursor() }
        .onChange(of: touchMode) { _ in cancelField(); applyCursor() }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            if !Device.isPad && cleanScreen { controlsHidden = true }
            applyCursor()
            HardwareMouse.shared.start(scrollSpeed: scrollSpeed)
            VolumeClicks.shared.start()
        }
        .onDisappear {
            cancelField()
            UIApplication.shared.isIdleTimerDisabled = false
            zoomFollowing?.cancel()
            StickyKeys.shared.releaseAll()
            HardwareKeys.releaseAll()
            sillKeyboard.releaseAll()
            HardwareMouse.shared.stop()
            henge_vm_absolute_cancel()
            VolumeClicks.shared.stop()
            stopForwarding()
        }
        .modifier(ExternalMacDisplayModifier(presentation: MacPresentation(display: display, aspect: mac.aspect)))
        .task(id: bootAttempt) { await run() }
        .task { await Sharing.followMacClipboard() }
    }

    /// When there is something of the app's to point at, iPadOS gets its own pointer back.
    private func stopForwarding() {
        accountTyping?.cancel()
        LocationForwarder.shared.stop()
        MdnsBridge.shared.stop()
        MicForwarder.shared.unregister()
        CameraForwarder.shared.unregister()
    }

    private var pointerNeeded: Bool { state == 2 || showDetails || showScrollOptions || confirmStop || error != nil }

    // MARK: Layout

    /// Where everything goes, in points from the device's top left corner.
    private struct Layout {
        let duo: DuoLayout
        let full: CGSize
        let screen: CGRect
        let touch: CGRect     // what is a trackpad besides the pad itself
        let fillsPhone: Bool
        let preserveCorners: Bool
        let toolsY: CGFloat
        let pad: CGRect
        let insets: EdgeInsets
        var barY: CGFloat?    // where the controls go in the space beside the screen, if it has room for them

        var shown: CGSize {
            CGSize(width: min(touch.width / max(screen.width, 1), 1), height: min(touch.height / max(screen.height, 1), 1))
        }

        init(full: CGSize, insets: EdgeInsets, landscape: Bool, duo: DuoLayout, zoomed: Bool, typing: Bool, docked: Bool, compact: Bool, direct: Bool, protectCorners: Bool, sillKeyboardOpen: Bool = false, centre: CGPoint, aspect: CGFloat) {
            self.duo = duo
            self.full = full
            self.insets = insets
            preserveCorners = protectCorners
            let big = full.height >= 600 // an iPad on its side, or a window on one
            if docked {
                let half = full.height / 2
                let fitted = SessionHUDPolicy.tableScreen(full: full, aspect: aspect)
                if zoomed {
                    let width = fitted.width * 1.5
                    let height = fitted.height * 1.5
                    screen = CGRect(x: min(0, max(full.width - width, full.width / 2 - centre.x * width)),
                                    y: min(0, max(half - height, half / 2 - centre.y * height)),
                                    width: width, height: height)
                } else {
                    screen = fitted
                }
                let top = CGRect(x: 0, y: 0, width: full.width, height: half)
                touch = direct ? screen.intersection(top) : top
                fillsPhone = true
                toolsY = half + 6
                pad = CGRect(x: 8, y: half + 66, width: max(1, full.width - 16),
                             height: max(1, half - 66 - insets.bottom))
            } else if zoomed {
                // Upright, as tall as the device. On its side, bigger than it fits: a big screen needs less.
                let height = landscape ? full.height * (big ? 1.5 : 2) : max(full.height - insets.bottom, full.width / aspect)
                let width = height * aspect
                let x = min(0, max(full.width - width, full.width / 2 - centre.x * width))
                let y = min(0, max(full.height - height, full.height / 2 - centre.y * height))
                screen = CGRect(x: x, y: y, width: width, height: height)
                touch = direct ? screen.intersection(CGRect(origin: .zero, size: full)) : CGRect(origin: .zero, size: full)
                fillsPhone = true
                toolsY = 0
                pad = .zero
            } else if landscape && protectCorners && !typing {
                screen = SessionHUDPolicy.openScreen(full: full, aspect: aspect)
                touch = direct ? screen : CGRect(origin: .zero, size: full)
                fillsPhone = true
                toolsY = 0
                pad = .zero
                if screen.minY - insets.top >= 54 { barY = (screen.minY + insets.top) / 2 }
            } else if landscape, big {
                // Room to keep the controls off the Mac's menu bar, and the Mac above the on-screen keyboard.
                let bar: CGFloat = 62
                let kbHeight: CGFloat = sillKeyboardOpen ? 296 : 0
                let room = sillKeyboardOpen
                    ? max(full.height - insets.top - bar - kbHeight - 8, 220)
                    : (typing ? full.height - insets.bottom - insets.top - bar - 8 : full.height)
                // An iPad keeps clear of its side insets; a big iPhone (iPhone Duo) fills edge to edge.
                let side = Device.isPad ? 2 * max(insets.leading, insets.trailing) : 0
                let height = max(min(room, (full.width - side) / aspect), 200)
                let width = height * aspect
                let y = typing ? insets.top + bar : (full.height - height) / 2
                screen = CGRect(x: (full.width - width) / 2, y: y, width: width, height: height)
                touch = direct ? screen.intersection(CGRect(origin: .zero, size: full)) : CGRect(origin: .zero, size: full)
                fillsPhone = true
                toolsY = 0
                pad = .zero
                if y - insets.top >= 54 { barY = insets.top + (y - insets.top) / 2 }
            } else if landscape {
                // Edge to edge. Phones wider than the Mac fill the height with room to spare beside the
                // Dynamic Island; a squarer phone (iPhone Duo) fills all of it, island and corners included.
                let kbHeight: CGFloat = sillKeyboardOpen ? 254 : 0
                let topBar: CGFloat = sillKeyboardOpen ? insets.top + 56 : 0
                let availH = max(full.height - kbHeight - topBar, 140)
                let height = min(availH, full.width / aspect)
                let width = height * aspect
                let y = sillKeyboardOpen ? topBar + max((availH - height) / 2, 0) : (full.height - height) / 2
                screen = CGRect(x: (full.width - width) / 2, y: y, width: width, height: height)
                touch = direct ? screen.intersection(CGRect(origin: .zero, size: full)) : CGRect(origin: .zero, size: full)
                fillsPhone = true
                toolsY = 0
                pad = .zero
            } else {
                let width = full.width - (protectCorners ? 12 : (compact ? 0 : 16))
                let height = width / aspect
                screen = CGRect(x: (full.width - width) / 2, y: insets.top + 6, width: width, height: height)
                touch = screen
                fillsPhone = false
                toolsY = screen.maxY + 10
                let top = typing && !duo.portrait ? screen.maxY + 8 : toolsY + 54 + 10
                let bottom = full.height - insets.bottom - (typing ? 8 : 0)
                let padHeight = max(bottom - top, 60) * (compact ? 0.72 : 1)
                pad = CGRect(x: 8, y: compact ? bottom - padHeight : top, width: full.width - 16, height: padHeight)
            }
        }
    }

    private static let aluminum = LinearGradient(
        colors: [Color(white: 0.92), Color(white: 0.75), Color(white: 0.86), Color(white: 0.72)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )

    private func sessionKeyboard(docked: Bool, portraitBottom: CGFloat? = nil) -> some View {
        SillVirtualKeyboardView(controller: sillKeyboard, docked: docked, portraitBottom: portraitBottom, onSwitchToIME: {
            sillKeyboard.releaseAll()
            keyboard = .systemIME
        }, onDismiss: {
            sillKeyboard.releaseAll()
            keyboard = .none
        })
    }

    private func notebookBase(_ layout: Layout) -> some View {
        let size = CGSize(width: layout.full.width, height: layout.full.height / 2)
        let deck = SessionHUDPolicy.NotebookDeck(size: size, bottom: layout.insets.bottom)
        let pad = deck.trackpad
        let outline = RoundedRectangle(cornerRadius: min(13, pad.height * 0.1), style: .continuous)
        return ZStack(alignment: .topLeading) {
            Self.aluminum
                .overlay(alignment: .top) {
                    Capsule().fill(Color(white: 0.13)).frame(width: size.width * 0.71, height: 3)
                }
                .allowsHitTesting(false)
            sessionKeyboard(docked: true)
                .frame(width: deck.keyboard.width, height: deck.keyboard.height)
                .contentShape(Rectangle())
                .position(x: deck.keyboard.midX, y: deck.keyboard.midY)
            Trackpad(
                acceptsInput: state == 1 && scenePhase == .active && !pointerNeeded,
                notebookReference: CGSize(width: max(layout.full.width, layout.full.height),
                                          height: min(layout.full.width, layout.full.height)),
                onContact: { selectSurface(lower: true) },
                touchMode: .trackpad,
                pointerSpeed: mouseSpeed,
                scrollSpeed: scrollSpeed,
                reverseScrolling: reverseScrolling,
                scrollFactor: SillTouchEngine.guestScroll(touchScroll, osName: mac.osName),
                glide: reduceMotion || Device.isPad ? 0 : glide,
                onToggleHud: layout.duo.pinBar ? toggleSillKeyboard : toggleControlsFromGesture
            )
            .frame(width: pad.width, height: pad.height)
            .background(outline.fill(LinearGradient(colors: [Color(white: 0.76), Color(white: 0.83)],
                                                    startPoint: .top, endPoint: .bottom)))
            .overlay(outline.strokeBorder(Color.black.opacity(0.35), lineWidth: 0.8).allowsHitTesting(false))
            .shadow(color: .white.opacity(0.75), radius: 0.5, y: 1)
            .contentShape(outline)
            .accessibilityLabel("Trackpad")
            .position(x: pad.midX, y: pad.midY)
            let margin = size.width - pad.maxX
            if margin >= 54 {
                Button { showScrollOptions = true } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color.black.opacity(0.58))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text("Adjust scrolling"))
                .popover(isPresented: $showScrollOptions) {
                    TouchScrollControls()
                        .padding()
                        .frame(width: 310)
                        .presentationCompactAdaptation(.popover)
                }
                .position(x: size.width - margin / 2, y: pad.midY)
            }
        }
    }

    // MARK: Upright

    @ViewBuilder private func uprightControls(_ layout: Layout) -> some View {
        if layout.duo.portrait || (keyboard == .none && (!controlsHidden || docked)) {
            HStack {
                if !docked && !layout.duo.portrait {
                    tool("eye.slash", L10n.text("Hide Controls")) { hideControls() }
                    Spacer()
                }
                tool(keyboard == .none ? "keyboard" : "keyboard.chevron.compact.down",
                     L10n.text(keyboard == .none ? "Keyboard" : "Hide Keyboard"),
                     tint: keyboard == .none ? Desk.text : .white, highlighted: keyboard != .none) { toggleSillKeyboard() }
                Spacer()
                pasteTool
                Spacer()
                touchModeSwitch(onGlass: false)
                Spacer()
                tool(zoomed ? "minus.magnifyingglass" : "plus.magnifyingglass",
                     zoomed ? L10n.text("Reset Zoom") : L10n.text("Zoom In")) { zoomed.toggle() }
                Spacer()
                tool("info.circle", L10n.text("Details")) { showDetails = true }
                Spacer()
                tool("power", L10n.text("Shut Down"), tint: Desk.bad) { stopTapped() }
            }
            .padding(.horizontal, 14)
            .frame(width: layout.pad.width, height: 54)
            .background(Desk.card, in: Capsule())
            .overlay(Capsule().stroke(Desk.hairline, lineWidth: 0.5))
            .position(x: layout.pad.midX, y: layout.toolsY + 27)
            .transition(.opacity)
        }
        if !layout.duo.portrait || keyboard == .none {
            trackpadPanel(layout)
        }
    }

    private func trackpadPanel(_ layout: Layout) -> some View {
        let compact = layout.pad.height < 260
        return VStack(spacing: 0) {
            ZStack {
                Trackpad(
                    acceptsInput: state == 1 && scenePhase == .active && !pointerNeeded,
                    onContact: cancelField,
                    onPrimaryTap: launcher == .fields ? checkField : nil,
                    touchMode: touchMode,
                    pointerSpeed: mouseSpeed,
                    scrollSpeed: scrollSpeed,
                    reverseScrolling: reverseScrolling,
                    scrollFactor: Device.isPad ? 1 : SillTouchEngine.guestScroll(touchScroll, osName: mac.osName),
                    glide: reduceMotion || Device.isPad ? 0 : glide,
                    onToggleHud: layout.duo.pinBar ? toggleSillKeyboard : toggleControlsFromGesture
                )
                if compact {
                    Text(touchMode == .trackpad ? L10n.text("Sill Trackpad") : L10n.text("Direct Touch"))
                        .font(.system(size: 14)).foregroundStyle(Desk.faint).allowsHitTesting(false)
                } else {
                    VStack(spacing: 6) {
                        hint(L10n.text("Swipe"), L10n.text("to move cursor"))
                        hint(L10n.text("Tap"), L10n.text("to left-click"))
                        hint(L10n.text("Hold & drag"), L10n.text("to move or select"))
                        hint(L10n.text("Two-finger swipe"), L10n.text("to scroll"))
                    }
                    .allowsHitTesting(false)
                }
            }
            Rectangle().fill(Desk.hairline).frame(height: 0.5)
            HStack(spacing: 0) {
                MouseButton(title: L10n.text("Left Click"), button: 0, onPrimaryTap: launcher == .fields ? checkField : nil)
                Rectangle().fill(Desk.hairline).frame(width: 0.5)
                MouseButton(title: L10n.text("Right Click"), button: 1)
            }
            .frame(height: compact ? 50 : 70)
        }
        .background(Desk.card)
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).stroke(Desk.hairline, lineWidth: 0.5))
        .frame(width: layout.pad.width, height: layout.pad.height)
        .position(x: layout.pad.midX, y: layout.pad.midY)
    }

    private func hint(_ strong: String, _ rest: String) -> some View {
        (Text(L10n.text(strong)).foregroundColor(Desk.dim).fontWeight(.semibold) + Text(" \(rest)").foregroundColor(Desk.faint))
            .font(.system(size: 15))
    }

    /// The system's paste button: iOS asks no permission for it, as it would if the app read the clipboard itself.
    private var pasteTool: some View {
        PasteButton(payloadType: String.self) { texts in
            if let text = texts.first { Sharing.paste(text) }
        }
        .labelStyle(.iconOnly)
        .buttonBorderShape(.circle)
        .tint(Desk.raised)
    }

    /// Hides the session's controls; four fingers bring them back.
    private func hideControls() {
        var hidden = controlsHidden
        var kb = keyboard
        SessionHUDPolicy.hideControls(controlsHidden: &hidden, keyboard: &kb)
        controlsHidden = hidden
        keyboard = kb
        sillKeyboard.releaseAll()
        guard revealHintsShown < 3 else { return }
        revealHintsShown += 1
        showRevealHint = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { showRevealHint = false }
    }

    private func selectTouchMode(_ mode: TrackpadTouchMode) {
        guard touchMode != mode else { return }
        if keyboardMode.usesSessionTouch(phone: !Device.isPad, docked: docked) {
            sessionTouch = mode
        } else {
            touchModeRaw = mode.rawValue
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func touchModeSwitch(onGlass: Bool) -> some View {
        HStack(spacing: 2) {
            modeSegment(
                mode: .trackpad,
                symbol: "rectangle.and.hand.point.up.left",
                label: "Sill Multi-Touch Trackpad",
                onGlass: onGlass
            )
            modeSegment(
                mode: .directPointer,
                symbol: "hand.point.up.left",
                label: "Direct Touch Pointer",
                onGlass: onGlass
            )
        }
        .padding(3)
        .background(onGlass ? Color.white.opacity(0.12) : Desk.raised, in: Capsule())
        .overlay(Capsule().stroke(onGlass ? Color.white.opacity(0.16) : Desk.hairline, lineWidth: 0.5))
        .animation(.spring(response: 0.24, dampingFraction: 0.9), value: touchMode)
    }

    private func modeSegment(mode: TrackpadTouchMode, symbol: String, label: String, onGlass: Bool) -> some View {
        let active = touchMode == mode
        return Button {
            selectTouchMode(mode)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(active ? Color.white : (onGlass ? Color.white.opacity(0.65) : Desk.dim))
                .frame(width: 34, height: 34)
                .background(active ? Desk.accent : Color.clear, in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.text(label))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func tool(_ symbol: String, _ label: String, tint: Color = Desk.text, highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(highlighted ? Desk.accent : Color.clear, in: Capsule())
                .contentShape(Rectangle())
        }
        .accessibilityLabel(L10n.text(label))
    }

    // MARK: Filling the phone

    @ViewBuilder private func floatingControls(_ layout: Layout) -> some View {
        let landscape = layout.touch.width > layout.touch.height
        let top = layout.insets.top + (landscape ? 8 : 6)
        let pill = HStack(spacing: 2) {
            if !layout.duo.pinBar {
                tool("eye.slash", L10n.text("Hide Controls"), tint: .white) { hideControls() }
            }
            tool("keyboard", L10n.text("Keyboard"), tint: .white, highlighted: keyboard != .none) {
                toggleSillKeyboard()
            }
            pasteTool
            touchModeSwitch(onGlass: true)
            tool(zoomed ? "minus.magnifyingglass" : "plus.magnifyingglass", zoomed ? L10n.text("Reset Zoom") : L10n.text("Zoom In"), tint: zoomed ? Desk.accentLight : .white) {
                zoomed.toggle()
            }
            tool("info.circle", L10n.text("Details"), tint: .white) { showDetails = true }
            Rectangle().fill(Color.white.opacity(0.3)).frame(width: 1, height: 22).padding(.horizontal, 4)
            tool("power", L10n.text("Shut Down"), tint: Desk.bad) { stopTapped() }
        }
        .padding(.horizontal, 8)
        .frame(height: 50)
        .deskGlass(in: Capsule())
        if !controlsHidden || layout.duo.pinBar {
            if let barY = layout.barY {
                pill.position(x: layout.touch.midX, y: barY)
                    .transition(.opacity)
            } else if landscape || keyboard != .none {
                pill.position(x: layout.touch.midX, y: top + 25)
                    .transition(.opacity)
            } else {
                pill.position(x: layout.touch.midX, y: layout.touch.height - layout.insets.bottom - 34)
                    .transition(.opacity)
            }
        }
        if zoomed { zoomMap(layout) }
    }

    /// The whole screen, small, with where the zoomed view is on it.
    private func zoomMap(_ layout: Layout) -> some View {
        let width: CGFloat = 112, height = width / mac.aspect
        let viewW = min(layout.touch.width / layout.screen.width, 1) * width
        let viewH = min(layout.touch.height / layout.screen.height, 1) * height
        let left = (-layout.screen.minX / layout.screen.width) * width
        let top = (-layout.screen.minY / layout.screen.height) * height
        return ZStack(alignment: .topLeading) {
            Color.black
            if let map { Image(uiImage: map).resizable() }
            RoundedRectangle(cornerRadius: 3).stroke(Color.white, lineWidth: 1.5)
                .frame(width: viewW, height: viewH)
                .offset(x: left, y: top)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .padding(3)
        .deskGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .position(x: layout.touch.width - width / 2 - 15, y: layout.insets.top + height / 2 + 20)
        .allowsHitTesting(false)
    }

    /// Keeps the pointer in view: the view moves when the pointer nears its edge.
    private func followPointer() async {
        var tick = 0
        while !Task.isCancelled {
            var x: Int32 = 0, y: Int32 = 0
            if henge_vm_pointer(&x, &y) == 0 {
                moveZoom(toward: CGPoint(x: CGFloat(x) / CGFloat(mac.screen.width), y: CGFloat(y) / CGFloat(mac.screen.height)))
            }
            if tick % 60 == 0, let image = MacPreview.capture(width: 224, height: Int(224 / mac.aspect)) { map = UIImage(cgImage: image) }
            tick += 1
            try? await Task.sleep(nanoseconds: 33_000_000)
        }
    }

    private func moveZoom(toward p: CGPoint) {
        // How much of the screen the view shows, and a margin inside that.
        let shownX = shown.width, shownY = shown.height
        let reachX = shownX * 0.3, reachY = shownY * 0.3
        var c = zoomCentre
        if p.x < c.x - reachX { c.x = p.x + reachX } else if p.x > c.x + reachX { c.x = p.x - reachX }
        if p.y < c.y - reachY { c.y = p.y + reachY } else if p.y > c.y + reachY { c.y = p.y - reachY }
        c.x = min(max(c.x, shownX / 2), 1 - shownX / 2)
        c.y = min(max(c.y, shownY / 2), 1 - shownY / 2)
        guard c != zoomCentre else { return }
        withAnimation(.linear(duration: 0.08)) { zoomCentre = c }
    }

    // MARK: Status

    private func errorCard(_ text: String, _ layout: Layout) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text("This Mac Could Not Start")).font(.system(size: 17, weight: .semibold))
            Text(L10n.text(text)).font(.system(size: 14)).foregroundStyle(Desk.dim)
            if retainedSnapshot {
                Button(L10n.text("Discard Snapshot & Cold Boot"), role: .destructive) { confirmDiscard = true }
                    .confirmationDialog(L10n.text("Discard Snapshot & Cold Boot"), isPresented: $confirmDiscard, titleVisibility: .visible) {
                        Button(L10n.text("Discard Snapshot & Cold Boot"), role: .destructive) {
                            do {
                                try InstantResume.discard(for: runningMac ?? mac)
                                bootAttempt += 1
                            } catch {
                                self.error = L10n.format("Could not discard snapshot: %@", error.localizedDescription)
                            }
                        }
                    } message: {
                        Text(L10n.text("Your virtual disk is preserved, but unsaved session progress stored only in the snapshot will be lost."))
                    }
            }
            Button(L10n.text("Close")) { close() }.font(.system(size: 15, weight: .semibold)).foregroundStyle(Desk.accentLight)
        }
        .padding(18)
        .frame(width: min(layout.touch.width, 390) - 32, alignment: .leading)
        .background(Desk.raised, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .position(x: (layout.fillsPhone ? layout.touch.midX : layout.pad.midX), y: layout.fillsPhone ? layout.touch.midY : layout.pad.midY)
    }

    private var phase: String {
        switch state {
        case 0: return error == nil ? L10n.text("Starting…") : L10n.text("Not Started")
        case 1: return userCode ? L10n.text("macOS Running") : L10n.text("Booting")
        case 3: return L10n.text("Shutting Down…")
        case 4: return L10n.text("Paused")
        default: return L10n.format("Stopped (%@)", String(describing: String(cString: henge_vm_exit_reason())))
        }
    }

    private var ramModeLabel: String {
        switch ramMode {
        case 1: return L10n.text("No Footprint")
        case 2: return L10n.text("File-Backed")
        case 3: return L10n.text("Anonymous Memory")
        default: return L10n.text("Allocating")
        }
    }

    private func prepareCheck(_ check: SonomaAccount.Check) {
        let session = henge_vm_generation()
        accountTyping?.cancel()
        showDetails = false
        accountTyping = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 600_000_000)
                for character in check.command {
                    guard !Task.isCancelled, henge_vm_state() == 1, henge_vm_generation() == session,
                          scenePhase == .active, !showDetails, !confirmStop else { return }
                    Keys.type(character)
                    try await Task.sleep(nanoseconds: 25_000_000)
                }
            } catch { return }
        }
    }

    private var accountSection: some View {
        Section(L10n.text("Apple Account and iCloud")) {
            Button(L10n.text("Renew Mac network connection")) { renewingNetwork = true }
                .confirmationDialog(L10n.text("Interrupt Mac connections for a few seconds?"), isPresented: $renewingNetwork) {
                    Button(L10n.text("Renew connection")) {
                        networkNotice = henge_vm_renew_network() == 1
                            ? L10n.text("Renewal requested. Wait for the network to reconnect and try signing in through System Settings.")
                            : L10n.text("The Mac is unavailable. Try again when the system is running.")
                    }
                }
            if !networkNotice.isEmpty {
                Text(networkNotice).font(.footnote).foregroundStyle(.secondary)
            }
            Button(L10n.text("Type time and HTTPS check")) { prepareCheck(.connection) }
            Button(L10n.text("Type error filter for the last 3 minutes")) { prepareCheck(.errors) }
            Text(L10n.text("Close System Settings. Open an empty line in Terminal on the Mac using the US keyboard. Wait for the entire command and review it before pressing Return."))
                .font(.footnote).foregroundStyle(.secondary)
            Button(L10n.text("Prepare to refresh sign-in caches")) { confirmCacheReset = true }
                .confirmationDialog(L10n.text("Move local sign-in caches aside?"), isPresented: $confirmCacheReset) {
                    Button(L10n.text("Type command in Terminal")) { prepareCheck(.refresh) }
                } message: {
                    Text(L10n.text("Only use this when signed out of your Apple Account. Back up the Mac first. This command moves user caches and may require signing in again. It preserves Keychain. Restart macOS afterwards."))
                }
            Button(L10n.text("Type command to restore caches")) { prepareCheck(.restore) }
            Text(L10n.text("The backup stays in ~/Library/Caches in the hidden .iDream-27.2-Backup or .iDream-Sonoma-Backup folder until restored or cleaned up by the system. Refreshing does not guarantee Apple will accept the virtual machine."))
                .font(.footnote).foregroundStyle(.secondary)
            Text(L10n.text("The HTTPS test checks public Apple pages. An HTTPS response does not confirm sign-in. The filter only displays available codes in Terminal. Neither test asks for your password or changes your account."))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var details: some View {
        NavigationStack {
            List {
                if !Device.isPad {
                    Section(L10n.text("Touch scrolling")) { TouchScrollControls() }
                    if keyboardMode == .fields && !docked { DuoFocusSetup() }
                }
                Section(phase) {
                    let ramText = bootRAM % 1024 == 0
                        ? "\(bootRAM / 1024) GB"
                        : String(format: "%.1f GB", Double(bootRAM) / 1024.0)
                    LabeledContent(L10n.text("Storage Location"), value: mac.isExternal ? L10n.format("External SSD (%@)", String(describing: mac.externalDriveName ?? L10n.text("External Drive"))) : L10n.format("This %@", String(describing: Device.name)))
                    LabeledContent(L10n.text("Memory Allocation"), value: bootRAM > 0 ? "\(ramText) (\(ramModeLabel))" : ramModeLabel)
                    LabeledContent(L10n.text("Requested RAM"), value: GuestRAMBudget.text(requestedRAMMB))
                    LabeledContent(L10n.text("Active CPUs"), value: "\(cpusOn)/\(bootCPUs)")
                    LabeledContent(L10n.text("Thermal State"), value: L10n.text(Self.thermalLabel(thermalState)))
                    LabeledContent(L10n.text("Translation Rate"), value: String(format: "%.1f M/s", blocksPerSecond / 1e6))
                    LabeledContent(L10n.text("Network Packets"), value: L10n.format("TX %@, RX %@", String(describing: framesOut), String(describing: framesIn)))
                    LabeledContent(L10n.text("Uptime"), value: L10n.format("%@ s", String(describing: Int(Date().timeIntervalSince(started)))))
                    if state == 1 {
                        Button(L10n.text("Reboot to Recovery"), role: .destructive) {
                            showDetails = false
                            recoveryBootHops = 2
                            let currentMac = runningMac ?? mac
                            InstantResume.forceStop(currentMac)
                        }
                    }
                }
                if state == 1 && SonomaAccount.available(os: (runningMac ?? mac).osName) {
                    accountSection
                }
                Section(L10n.text("Memory Status")) {
                    MemoryStatusView(ramMB: requestedRAMMB)
                }
                Section(L10n.text("Camera")) {
                    Picker(L10n.text("Camera Quality"), selection: $cameraQuality) {
                        Text("480p").tag("480p")
                        Text("720p").tag("720p")
                        Text("1080p").tag("1080p")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: cameraQuality) { _ in
                        CameraForwarder.shared.restartIfRunning()
                    }
                    Text(L10n.text("Adjusts front UVC webcam resolution sent to macOS. 1080p is crispest; 720p/480p saves bandwidth."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section(L10n.text("Display")) {
                    Toggle(L10n.text("Match Screen Colors"), isOn: $matchScreenColors)
                    LabeledContent(L10n.text("Brightness"), value: "\(Int(screenBrightness * 100))%")
                    Slider(value: $screenBrightness, in: 0.4...1)
                    Text(L10n.text("Adjusts display brightness of the virtual Mac screen only."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section(L10n.text("Pointer")) {
                    Picker(L10n.text("Cursor Scale"), selection: $cursorScale) {
                        Text("1×").tag(1)
                        Text("2×").tag(2)
                        Text("3×").tag(3)
                    }
                    .pickerStyle(.segmented)
                    Toggle(L10n.text("Sharp Edges"), isOn: $sharpCursor)
                    LabeledContent(L10n.text("Scroll Speed"), value: String(format: "%.1f×", scrollSpeed))
                    Slider(value: $scrollSpeed, in: 0.1...1.5)
                    Text(L10n.text("macOS provides low-resolution cursor bitmaps; 1× looks sharpest on iPad. Scroll speed applies immediately."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section(L10n.text("Terminal Commands")) {
                    Button {
                        UIPasteboard.general.string = "sudo defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticCheckEnabled -bool false; sudo defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload -bool false; sudo defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates -bool false; sudo defaults write /Library/Preferences/com.apple.SoftwareUpdate ConfigDataInstall -bool false; sudo defaults write /Library/Preferences/com.apple.SoftwareUpdate CriticalUpdateInstall -bool false; sudo defaults write /Library/Preferences/com.apple.commerce AutoUpdate -bool false; echo \"Auto-updates disabled\""
                        copiedTerminalTag = "updates"
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(copiedTerminalTag == "updates" ? L10n.text("Copied: Stop macOS Updates") : L10n.text("Stop macOS Updates"))
                                    .font(.system(size: 15, weight: .medium))
                                Text(L10n.text("Disables automatic macOS update checks & downloads"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: copiedTerminalTag == "updates" ? "checkmark.circle.fill" : "doc.on.doc")
                                .foregroundStyle(copiedTerminalTag == "updates" ? Color.green : Color.accentColor)
                        }
                    }

                    Button {
                        UIPasteboard.general.string = "yes | sudo diskutil repairDisk disk0; sudo diskutil apfs resizeContainer disk0s2 0"
                        copiedTerminalTag = "resize"
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(copiedTerminalTag == "resize" ? L10n.text("Copied: Resize SSD") : L10n.text("Resize SSD"))
                                    .font(.system(size: 15, weight: .medium))
                                Text(L10n.text("Expands macOS APFS partition after increasing disk size"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: copiedTerminalTag == "resize" ? "checkmark.circle.fill" : "doc.on.doc")
                                .foregroundStyle(copiedTerminalTag == "resize" ? Color.green : Color.accentColor)
                        }
                    }

                    Button {
                        UIPasteboard.general.string = SonomaAccount.Check.refresh.command
                        copiedTerminalTag = "appleid"
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(copiedTerminalTag == "appleid" ? L10n.text("Refresh command copied") : L10n.text("Copy Apple Account cache refresh command"))
                                    .font(.system(size: 15, weight: .medium))
                                Text(L10n.text("Only on Sonoma and 27.2. Sign out first. The command keeps a backup of local caches."))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: copiedTerminalTag == "appleid" ? "checkmark.circle.fill" : "doc.on.doc")
                                .foregroundStyle(copiedTerminalTag == "appleid" ? Color.green : Color.accentColor)
                        }
                    }
                }
                Section(L10n.text("Clipboard & Folder Sharing")) {
                    LabeledContent(L10n.text("Status"), value: helperRunning ? L10n.text("Active") : L10n.text("Not Configured"))
                    if !helperRunning {
                        Button(L10n.text("Auto-Type Setup Command")) {
                            showDetails = false
                            Task {
                                try? await Task.sleep(nanoseconds: 600_000_000)
                                await Sharing.typeSetUpCommand()
                            }
                        }
                    }
                    Text(helperRunning
                         ? L10n.text("Place files in \"Files › DuoDesk › Shared\" to access them in your Mac home directory's \"iDream\" folder. Plain text copied on Mac syncs automatically; tap the Paste button on the toolbar to send iPad clipboard text to Mac.")
                         : L10n.text("One-time setup per Mac: open Terminal inside macOS, tap the button above, and press Return (allow Local Network permission if prompted; ensure Mac keyboard input is set to English)."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section(L10n.text("Lightweight macOS")) {
                    Button(L10n.text("Type Optimization Command")) {
                        showDetails = false
                        Task {
                            try? await Task.sleep(nanoseconds: 600_000_000)
                            await Keys.typeSlowly(Sharing.lightenCommand)
                        }
                    }
                    Button(L10n.text("Type Restore Command")) {
                        showDetails = false
                        Task {
                            try? await Task.sleep(nanoseconds: 600_000_000)
                            await Keys.typeSlowly(Sharing.unlightenCommand)
                        }
                    }
                    Text(L10n.text("Reduces emulated CPU graphics overhead by disabling window animations, Dock animations, desktop widgets, and dynamic wallpapers. Open Terminal in macOS, tap the button, press Return, and log out/in to apply (also recommended: enable Reduce Motion and Reduce Transparency in System Settings)."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section(L10n.text("Logs")) {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(log.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(L10n.text("Details"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: Running

    private static func thermalLabel(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "Unknown"
        }
    }

    private func applyHostHeat(_ state: ProcessInfo.ThermalState) {
        let level: Int32
        switch state {
        case .critical: level = 3
        case .serious: level = 2
        case .fair where earlyCooling: level = 1
        default: level = 0
        }
        henge_vm_set_host_thermal_pressure(level)
        thermalState = state
        HengeLog.log("session", "thermal state: \(Self.thermalLabel(state))")
    }

    private func run() async {
        error = nil
        retainedSnapshot = false
        confirmDiscard = false
        state = 0
        userCode = false
        cpusOn = 0
        bootRAM = 0
        ramMode = 0
        blocksPerSecond = 0
        framesOut = 0
        framesIn = 0
        networkNotice = ""
        renewingNetwork = false
        zoomed = false
        sessionTouch = nil
        controlsHidden = !Device.isPad && cleanScreen
        cancelField()
        keyboard = docked ? .sill : .none
        sillKeyboard.releaseAll()
        showRevealHint = false
        zoomCentre = CGPoint(x: 0.5, y: 0.5)
        map = nil
        showWallpaperTip = false
        while henge_vm_state() == 3 && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        guard !Task.isCancelled else { return }
        let liveMac = Machines.shared.all.first(where: { $0.id == mac.id }) ?? mac
        runningMac = liveMac
        requestedRAMMB = liveMac.effectiveRAMMB
        if liveMac.isExternal && !Machines.shared.ensureExternalAccess(for: liveMac) {
            error = L10n.format("External SSD (%@) is disconnected. Connect it and try again.", String(describing: liveMac.externalDriveName ?? L10n.text("External Drive")))
            return
        }
        UIApplication.shared.isIdleTimerDisabled = true
        HardwareMouse.shared.start(scrollSpeed: scrollSpeed)
        InstantResume.clearInterruptedWrite(for: liveMac)
        let ram = GuestMemory.prepare(liveMac)
        HengeLog.log("session", "available memory \(henge_available_memory() >> 20) MB")
        guard ram >= 1024 else {
            error = GuestMemory.lastFailure ?? L10n.format("Could not map the requested %@ of RAM. Check local storage and try again.", String(describing: GuestRAMBudget.text(requestedRAMMB)))
            return
        }
        var buffer = [CChar](repeating: 0, count: 256)
        JITBootstrap.releaseLingeringDebugger()
        Sharing.prepare()
        EngineTuning.apply()
        lockedDisplay = EngineTuning.lock120Active()
        applyHostHeat(ProcessInfo.processInfo.thermalState)
        henge_vm_set_display(UInt32(liveMac.screen.width), UInt32(liveMac.screen.height))
        if liveMac.isRetina {
            henge_vm_set_display_mm(UInt32(Device.retinaMM.width), UInt32(Device.retinaMM.height))
        } else {
            henge_vm_set_display_mm(0, 0)
        }
        HengeLog.log("session", "screen \(liveMac.screen.width)x\(liveMac.screen.height) retina \(liveMac.isRetina)")
        var configuredMac = liveMac
        if configuredMac.ensureHardwareIdentity() {
            Machines.shared.update(configuredMac)
            runningMac = configuredMac
        }
        henge_vm_set_hardware_identity(
            configuredMac.resolvedChipName,
            configuredMac.resolvedProductName,
            configuredMac.resolvedModelID,
            configuredMac.resolvedBoardID,
            configuredMac.resolvedSerial,
            configuredMac.resolvedMacAddress,
            configuredMac.resolvedMLB
        )
        HengeLog.log(
            "session",
            "Model: \(configuredMac.resolvedModelID)"
        )
        let activeCPUs = configuredMac.effectiveCPUs
        if activeCPUs != configuredMac.configuredCPUs {
            HengeLog.log("session", "adaptive CPU count: \(activeCPUs) of configured \(configuredMac.configuredCPUs) for host")
        }
        let hasSnapshot: Bool
        do { hasSnapshot = try InstantResume.snapshotExists(for: configuredMac) }
        catch {
            self.error = L10n.format("Could not verify snapshot, VM not started: %@", error.localizedDescription)
            return
        }
        let wantRecovery = recoveryBootHops > 0
        if recoveryBootHops > 0 {
            recoveryBootHops -= 1
        }
        henge_vm_set_recovery(wantRecovery ? 1 : 0)
        let rc: Int32
        if hasSnapshot && !wantRecovery {
            guard InstantResume.enabled else {
                retainedSnapshot = true
                error = L10n.text("\"Auto-Save State on Background\" is disabled. Your snapshot is preserved; re-enable it in Settings to resume.")
                return
            }
            guard let at = InstantResume.saved(for: configuredMac, ramMB: ram, cpus: activeCPUs) else {
                retainedSnapshot = true
                error = L10n.text("Could not load snapshot due to a version or hardware mismatch. Your snapshot is preserved; verify your app version, RAM, and CPU settings.")
                return
            }
            HengeLog.log("resume", "picking up the Mac saved \(Int(Date().timeIntervalSince(at))) s ago")
            let t0 = Date()
            rc = henge_vm_resume(configuredMac.rom.path, configuredMac.disk.path, configuredMac.aux.path, configuredMac.ecid, configuredMac.seed, ram, Int32(activeCPUs),
                                 InstantResume.file(for: configuredMac).path, InstantResume.ident(for: configuredMac, ramMB: ram, cpus: activeCPUs), &buffer, buffer.count)
            if rc == 0 {
                HengeLog.log("resume", String(format: "resumed in %.1f s", Date().timeIntervalSince(t0)))
            } else {
                let reason = String(cString: buffer)
                HengeLog.log("resume", "could not resume (\(reason)); snapshot retained")
                retainedSnapshot = true
                error = L10n.format("Snapshot retained. Resume failed: %@", reason)
                return
            }
        } else {
            let bootCPUCount: Int
            let safeCap = Device.maxSafeCPUs
            if Device.physicalMemoryGB <= 8,
               ProcessInfo.processInfo.environment["HV_ALLOW_ALL_CPUS"] == nil,
               activeCPUs > safeCap {
                bootCPUCount = safeCap
                HengeLog.log("session", "balancing vCPUs \(activeCPUs) -> \(safeCap) cores to reserve host headroom for Metal GPU & I/O")
            } else {
                bootCPUCount = activeCPUs
            }
            rc = henge_vm_boot(configuredMac.rom.path, configuredMac.disk.path, configuredMac.aux.path, configuredMac.ecid, configuredMac.seed, ram, Int32(bootCPUCount), &buffer, buffer.count)
            if rc == 0 {
                bootCPUs = bootCPUCount
            }
        }
        if rc != 0 {
            error = String(cString: buffer)
            return
        }
        // Publish the running state before accessory registration and disk
        // metadata writes. Give the input surfaces a turn on the main actor.
        state = henge_vm_state()
        if state == 1 {
            await Task.yield()
            guard !Task.isCancelled else { return }
        }
        LocationForwarder.shared.start()
        MdnsBridge.shared.start()
        MicForwarder.shared.register()
        CameraForwarder.shared.register()
        bootRAM = ram
        if hasSnapshot && !wantRecovery { bootCPUs = activeCPUs }
        ramMode = henge_vm_ram_mode()
        applyCursor()
        HengeLog.log("session", "active RAM \(ram) MB, CPUs \(bootCPUs), backing mode \(ramMode)")
        started = Date()
        var used = configuredMac
        used.lastUsed = started
        Machines.shared.update(used)
        var lastBlocks = henge_vm_blocks()
        var lastTime = ProcessInfo.processInfo.systemUptime
        var lastGPUSample = lastTime
        var lastGPUFrames = henge_vm_gpu_frames()
        var tick = 0
        while !Task.isCancelled {
            state = henge_vm_state()
            if state == 3 || state == 4 { /* starting, stopping, or paused while Henge is in the background */
                try? await Task.sleep(nanoseconds: 100_000_000)
                continue
            }
            let heat = ProcessInfo.processInfo.thermalState
            if heat.rawValue != thermalState.rawValue {
                applyHostHeat(heat)
            }
            if state == 2 {
                keyboard = .none
                showDetails = false
                confirmStop = false
                zoomFollowing?.cancel()
                StickyKeys.shared.releaseAll()
                sillKeyboard.releaseAll()
                HardwareKeys.releaseAll()
                HardwareMouse.shared.stop()
                stopForwarding()
                henge_vm_absolute_cancel()
                UIApplication.shared.isIdleTimerDisabled = false
                HengeLog.log("session", "showing stopped Mac: \(String(cString: henge_vm_exit_reason()))")
                if (henge_vm_exit_outcome() == Int32(HENGE_VM_OUTCOME_RESTART.rawValue) || recoveryBootHops > 0) && henge_vm_can_start() != 0 {
                    bootAttempt += 1
                }
                break
            }
            tick += 1
            let report = tick % (showDetails ? 10 : 60) == 0
            if showDetails || report {
                let now = ProcessInfo.processInfo.systemUptime, blocks = henge_vm_blocks()
                let rate = Double(blocks &- lastBlocks) / max(now - lastTime, 0.001)
                lastBlocks = blocks
                lastTime = now
                let tx = henge_vm_net_frames(1), rx = henge_vm_net_frames(0)
                if showDetails {
                    cpusOn = henge_vm_cpus_on()
                    if !userCode { userCode = henge_vm_guest_el0() != 0 }
                    blocksPerSecond = rate
                    framesOut = tx
                    framesIn = rx
                    helperRunning = Sharing.helperRunning
                    log = HengeLog.recentLines(30)
                }
                if report {
                    let gpuFrames = henge_vm_gpu_frames()
                    HengeLog.log("perf", "blocks/s \(String(format: "%.0f", rate)), GPU frame updates \(gpuFrames &- lastGPUFrames) in \(String(format: "%.2f", now - lastGPUSample))s, "
                                 + "network tx \(tx), rx \(rx), dns \(henge_vm_dns(0)) answered \(henge_vm_dns(2)) unanswered, "
                                 + "thermal \(Self.thermalLabel(heat))")
                    lastGPUFrames = gpuFrames
                    lastGPUSample = now
                }
            }
            if tick % 10 == 0 { JITBootstrap.releaseLingeringDebugger() }
            if tick == 60 && !stillWallpaperTipShown { // about when the desktop is up after a login
                stillWallpaperTipShown = true
                showWallpaperTip = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) { showWallpaperTip = false }
            }
            if tick % 30 == 0 { HengeLog.logFootprint("session") } // how close to the limit, for a memory kill leaves no crash report
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    private func stopTapped() {
        switch SessionPowerAction.onTap(nativeState: henge_vm_state(), displayedState: state) {
        case .confirm: confirmStop = true
        case .wait: break
        case .close: close()
        }
    }

    private func finish() {
        let currentMac = runningMac ?? mac
        MacPreview.saveNow(for: currentMac)
        InstantResume.forceStop(currentMac)
    }
}

@available(iOS 27.1, *)
private struct HingeMonitor: UIViewRepresentable {
    @Binding var folded: Bool
    @Binding var closed: Bool

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.addInteraction(UIHingeInteraction { _, update in
            let partial = update.hinge?.status == .partiallyOpen
            let shut = update.hinge?.status == .closed
            DispatchQueue.main.async {
                if folded != partial { folded = partial }
                if closed != shut { closed = shut }
            }
        })
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
