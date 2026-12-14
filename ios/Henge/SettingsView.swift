import SwiftUI
import UniformTypeIdentifiers

struct TouchScrollControls: View {
    @Environment(\.locale) private var interfaceLocale
    @AppStorage(SillTouchEngine.scrollFactorKey) private var speed = SillTouchEngine.defaultScrollFactor
    @AppStorage(SillTouchEngine.glideKey) private var glide = SillTouchEngine.defaultGlide
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = interfaceLocale
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent(L10n.text("Scroll speed"), value: speed.formatted(.percent.precision(.fractionLength(0))))
            Slider(value: $speed, in: 0.01...1, step: 0.01)
                .accessibilityLabel(L10n.text("Scroll speed"))
            LabeledContent(L10n.text("Scroll momentum"), value: glide.formatted(.percent.precision(.fractionLength(0))))
            Slider(value: $glide, in: 0...1, step: 0.01)
                .accessibilityLabel(L10n.text("Scroll momentum"))
                .disabled(reduceMotion)
            Text(reduceMotion ? L10n.text("Reduce Motion is on. Extra momentum is disabled.") :
                 L10n.text("Use one or two fingers for Direct Touch and two fingers on the trackpad. Above 50%, scrolling gets faster. At 0% momentum, only macOS controls deceleration."))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

struct SettingsView: View {
    @AppStorage(SessionHUDPolicy.openFitKey) private var fullDesktop = true
    @AppStorage("duo.table") private var tableMode = true
    @AppStorage("duo.compact") private var compactPad = false
    @AppStorage("duo.clean") private var cleanScreen = true
    @AppStorage(EngineTuning.lock120Key) private var lock120 = false
    private var locked120: Bool { lock120 && Device.maxDisplayRefreshHz >= 120 }
    @AppStorage("duo.keyPreview") private var keyPreview = false
    @AppStorage("duo.cool") private var earlyCooling = false

    @Environment(\.locale) private var interfaceLocale
    private enum SSDDialog {
        case confirmEject
        case confirmClear(ExternalDriveHengeSummary)
    }

    @ObservedObject private var jit = JITCoordinator.shared
    @ObservedObject private var extStorage = ExternalInstallStorage.shared
    @ObservedObject private var machines = Machines.shared
    @ObservedObject private var moreRam = MoreRamCoordinator.shared
    @AppStorage(JITCoordinator.autoEnableKey) private var jitAtLaunch = false
    @AppStorage(HardwareMouse.speedKey) private var mouseSpeed = 1.0
    @AppStorage(HardwareMouse.reverseKey) private var reverseScrolling = false
    @AppStorage(HardwareMouse.scrollSpeedKey) private var scrollSpeed = 0.3
    @AppStorage(VolumeClicks.inputModeKey) private var inputMode = VolumeClicks.InputMode.touchscreen
    @AppStorage(VolumeClicks.modeKey) private var volumeMode = VolumeClicks.Mode.delayHold
    @AppStorage(VolumeClicks.swapKey) private var swapButtons = false
    @AppStorage(PhysicalMouseButtons.swapKey) private var swapMouseButtons = false
    @AppStorage(TrackpadTouchMode.storageKey) private var sillTouchMode = TrackpadTouchMode.trackpad.rawValue
    @AppStorage(EngineTuning.refreshKey) private var refreshRate = Device.maxDisplayRefreshHz
    @AppStorage(EngineTuning.fastFlushKey) private var fastFlush = true
    @AppStorage(EngineTuning.pCoreQosKey) private var pCoreQos = false
    @AppStorage(EngineTuning.wfiSpinKey) private var wfiSpin = false
    @AppStorage(EngineTuning.superblocksKey) private var superblocks = true
    @AppStorage(EngineTuning.compactJitMetadataKey) private var compactJitMetadata = (ProcessInfo.processInfo.physicalMemory < (10_000 << 20))
    @AppStorage(JITBootstrap.codeCacheKey) private var codeCacheMB = JITBootstrap.defaultCodeCacheMB
    @AppStorage(DeskAppearance.key) private var appearance = DeskAppearance.system
    @AppStorage(InstantResume.key) private var instantResume = false
    @AppStorage(MacAppsFeature.key) private var macApps = false
    @State private var pickingExternalFolder = false
    @State private var ssdDialog: SSDDialog?

    private var inputDescription: String {
        if inputMode == .touchscreen {
            return L10n.text("Single-finger tap to left-click; tap and hold to drag; quick two-finger tap to right-click.")
        }
        switch volumeMode {
        case .delayHold:
            return L10n.text("\"Delay Hold\" detects short vs. long volume presses; clicks register in ~0.5s.")
        case .tapThenDrag:
            return L10n.text("\"Tap Then Drag\" speeds up regular clicks, but sends an initial click before dragging.")
        case .intercept:
            return L10n.text("Uses the camera pipeline to intercept hardware volume events like real mouse buttons (slightly increases device warmth).")
        }
    }

    private var ssdDialogTitle: String {
        switch ssdDialog {
        case .confirmEject:
            return L10n.text("Safely eject external SSD?")
        case .confirmClear(let summary):
            return L10n.format("Erase Henge data on \"%@\"?", String(describing: summary.driveName))
        case .none:
            return ""
        }
    }

    var body: some View {
        let _ = interfaceLocale
        NavigationStack {
            Form {
                Section(L10n.text("JIT Acceleration Engine")) {
                    LabeledContent(L10n.text("Status"), value: JITBootstrap.ready ? L10n.text("Enabled") : L10n.text("Disabled"))
                    Picker(L10n.text("Method"), selection: $jit.method) {
                        ForEach(JITMethod.allCases) { Text(L10n.text($0.title)).tag($0) }
                    }
                    Text(jit.method == .automatic ? L10n.text(jit.automaticDescription) : L10n.format("DuoDesk will use \"%@\".", L10n.text(jit.method.title)))
                        .font(.footnote).foregroundStyle(.secondary)
                    Button(L10n.text("Configure JIT")) { jit.showSetup = true }
                    Toggle(L10n.text("Auto-enable JIT on launch"), isOn: $jitAtLaunch)
                    if jitAtLaunch {
                        Text(L10n.text("If LocalDevVPN is disconnected, DuoDesk will open it to connect and return automatically."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    LabeledContent(L10n.text("Code Cache Reservation"), value: L10n.format("%@ MB (allocated per launch)", String(describing: JITBootstrap.jitBytes >> 20)))
                }
                .listRowBackground(Desk.card)
                Section(L10n.text("Memory Quota")) {
                    LabeledContent(L10n.text("Device Physical RAM"), value: "\(Device.physicalMemoryGB) GB")
                    LabeledContent(L10n.text("Increased Memory Entitlement"), value: Entitlements.increasedMemory ? L10n.text("Active") : L10n.text("Not Enabled"))
                    LabeledContent(L10n.text("App Limit (at Launch)"), value: ByteText.string(UInt64(Entitlements.memoryLimitAtLaunch)))
                    LabeledContent(L10n.text("Available Memory"), value: ByteText.string(UInt64(henge_available_memory())))
                    LabeledContent(L10n.text("Kernel No-Footprint Status"), value: henge_vm_can_no_footprint() != 0 ? L10n.text("Available") : L10n.text("Standby (active once JIT attaches)"))
                    Toggle(L10n.text("Auto-unlock max memory on launch"), isOn: $moreRam.autoEnableOnLaunch)
                    Button {
                        moreRam.showSheet = true
                    } label: {
                        Label(
                            Entitlements.increasedMemory ? L10n.text("Manage Memory Entitlement & GetMoreRam / iRAM+…") : L10n.text("Unlock Max Memory…"),
                            systemImage: "memorychip"
                        )
                    }
                    Text(Entitlements.increasedMemory
                         ? L10n.text("Increased memory entitlement is active. Once JIT attaches on boot, guest RAM bypasses the app quota via kernel LEDGER_NO_FOOTPRINT.")
                         : L10n.text("Sign in with your Apple ID or import a SideStore account JSON above, and DuoDesk will enable max memory for the current App ID in the background; then tap Refresh once in your signer."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .listRowBackground(Desk.card)
                if Device.isPad {
                    Section(L10n.text("Mouse & Trackpad")) {
                        Picker(L10n.text("Touch Gesture Mode (Sill)"), selection: $sillTouchMode) {
                            Text(L10n.text("Sill Multi-Touch Trackpad")).tag(TrackpadTouchMode.trackpad.rawValue)
                            Text(L10n.text("Direct Touch Pointer")).tag(TrackpadTouchMode.directPointer.rawValue)
                        }
                        .pickerStyle(.segmented)
                        Text(L10n.text("Four-finger tap shows/hides the toolbar. Sill Trackpad supports two-finger scroll/zoom and three-finger drag; Direct Pointer moves the cursor with one finger and scrolls with two."))
                            .font(.footnote).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L10n.text("Cursor Speed"))
                            Slider(value: $mouseSpeed, in: 0.5...3)
                        }
                        Toggle(L10n.text("Natural Scrolling"), isOn: $reverseScrolling)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L10n.text("Scroll Speed"))
                            Slider(value: $scrollSpeed, in: 0.1...1.5)
                        }
                        Toggle(L10n.text("Swap Physical Right & Middle Mouse Buttons"), isOn: $swapMouseButtons)
                        Text(L10n.text("Enable only if a third-party mouse swaps right and middle clicks (does not affect touchscreen gestures). Requires Mac restart."))
                            .font(.footnote).foregroundStyle(.secondary)
                        Text(L10n.text("External Magic Keyboard or Bluetooth mice control the cursor directly. Cursor speed applies on next boot; scroll speed applies immediately."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .listRowBackground(Desk.card)
                }
                if !Device.isPad {
                    Section(L10n.text("Trackpad Input")) {
                        Picker(L10n.text("Click Method"), selection: $inputMode) {
                            Text(L10n.text("Touchscreen")).tag(VolumeClicks.InputMode.touchscreen)
                            Text(L10n.text("Volume Buttons")).tag(VolumeClicks.InputMode.volumeButtons)
                        }
                        .pickerStyle(.menu)
                        if inputMode == .volumeButtons {
                            Picker(L10n.text("Button Mode"), selection: $volumeMode) {
                                Text(L10n.text("Delay Hold")).tag(VolumeClicks.Mode.delayHold)
                                Text(L10n.text("Tap Then Drag")).tag(VolumeClicks.Mode.tapThenDrag)
                                Text(L10n.text("Camera Intercept")).tag(VolumeClicks.Mode.intercept)
                            }
                            .pickerStyle(.menu)
                            Toggle(L10n.text("Swap Left/Right Volume Buttons"), isOn: $swapButtons)
                        }
                        Text(L10n.format("DuoDesk simulates a Magic Trackpad on screen with native macOS multi-touch gestures.\n\n%@", String(describing: inputDescription)))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .listRowBackground(Desk.card)
                }
                if !Device.isPad {
                    Section(L10n.text("iPhone Duo · Experimental")) {
                        if #available(iOS 27.1, *) {
                            Toggle(L10n.text("Desk mode when folded"), isOn: $tableMode)
                        }
                        Picker(L10n.text("Unfolded display"), selection: $fullDesktop) {
                            Text(L10n.text("Full screen with visible corners")).tag(true)
                            Text(L10n.text("Original")).tag(false)
                        }
                        Text(L10n.text("The new fit keeps all four corners visible without stretching macOS. In desk mode, tap with four fingers to switch between the keyboard and controls."))
                            .font(.footnote).foregroundStyle(.secondary)
                        TouchScrollControls()
                        DuoKeyboardOptions()
                        Toggle(L10n.text("Key previews"), isOn: $keyPreview)
                        Text(L10n.text("Briefly displays each character above its key, even when typing passwords on the Mac."))
                            .font(.footnote).foregroundStyle(.secondary)
                        Toggle(L10n.text("Compact trackpad on narrow screens"), isOn: $compactPad)
                        Toggle(L10n.text("Start with toolbar hidden"), isOn: $cleanScreen)
                        Text(L10n.text("Desk mode requires a compatible hinge. Tap with four fingers to show the toolbar."))
                            .font(.footnote).foregroundStyle(.secondary)
                        Toggle(L10n.text("Lock at 120 Hz"), isOn: $lock120)
                            .disabled(Device.maxDisplayRefreshHz < 120)
                        Toggle(L10n.text("Reduce activity as the device warms up"), isOn: $earlyCooling)
                            .disabled(locked120)
                        Text(locked120 ? L10n.text("At the next startup, DuoDesk will continuously request 120 Hz, even under thermal pressure. This uses more power and may heat the device. iOS may limit the rate and the Mac may produce fewer frames.") : L10n.text("The limit gradually drops to 60 fps in the serious state, or earlier with the option above. After 10 seconds in the serious state, it drops to 40 fps (24 in 30 Hz mode). The critical limit is 20 fps."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section(L10n.text("Performance & Engine Tuning")) {
                    Picker(L10n.text("Display Refresh Rate"), selection: locked120 ? Binding<Int>.constant(120) : $refreshRate) {
                        Text("30 Hz").tag(30)
                        Text("60 Hz").tag(60)
                        Text("120 Hz").tag(120)
                    }
                    .pickerStyle(.segmented)
                    .disabled(locked120)
                    Toggle(L10n.text("Boost Virtual CPU Scheduling Priority"), isOn: $pCoreQos)
                    Toggle(L10n.text("Faster Virtual Disk Writes"), isOn: $fastFlush)
                    Toggle(L10n.text("Faster Idle Wakeup (Slightly Higher Power Use)"), isOn: $wfiSpin)
                    Toggle(L10n.text("Superblocks Translation Optimization (Experimental)"), isOn: $superblocks)
                    Picker(L10n.text("JIT Code Cache Size"), selection: $codeCacheMB) {
                        Text("512 MB").tag(512)
                        Text("1 GB").tag(1024)
                        Text("1.5 GB").tag(1536)
                    }
                    Text(L10n.text("A larger code cache reduces recompilation and improves smoothness (requires restarting DuoDesk); lower this if JIT fails to enable on lower-memory devices."))
                        .font(.footnote).foregroundStyle(.secondary)
                    Toggle(isOn: $compactJitMetadata) {
                        Label(L10n.text("Compact JIT Metadata (Experimental)"), systemImage: "memorychip")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .help(L10n.text("Preserves code cache capacity and active blocks; applies on next Mac boot."))
                    .accessibilityIdentifier("jit-compact-metadata-toggle")
                    Text(L10n.text("30 Hz saves power, 120 Hz requires a compatible display and can increase power use. Changes apply on next Mac boot."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .listRowBackground(Desk.card)
                Section(L10n.text("Instant Resume (Background State Freeze)")) {
                    Toggle(L10n.text("Auto-Save State on Background"), isOn: $instantResume)
                    Text(L10n.text("Compresses and saves the running Mac state when backgrounded so you can resume in seconds even if iOS terminates DuoDesk (experimental)."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .listRowBackground(Desk.card)
                Section(L10n.text("Standalone Mac Apps (Experimental)")) {
                    Toggle(L10n.text("Run Mac Apps Without Booting macOS"), isOn: $macApps)
                    Text(L10n.text("Import .dmg or .app bundles directly from the \"+\" menu on Home. Currently supports CLI tools (windowed GUI apps in development)."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .listRowBackground(Desk.card)
                Section(L10n.text("Appearance")) {
                    Picker(L10n.text("Theme"), selection: $appearance) {
                        ForEach(DeskAppearance.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text(L10n.format("\"System\" follows %@'s light/dark setting; active Mac sessions always use dark mode.", String(describing: Device.name)))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .listRowBackground(Desk.card)
                Section(L10n.text("External SSD & Hardware")) {
                    LabeledContent(L10n.text("Install Storage Mode"), value: extStorage.mode.shortTitle)
                    if extStorage.isConfigured {
                        LabeledContent(L10n.text("Linked External Folder"), value: extStorage.configuredName ?? L10n.text("External SSD"))
                        LabeledContent(L10n.text("Connection Status"), value: extStorage.isConnected ? L10n.format("Connected%@", String(describing: extStorage.filesystemType.map { " (\($0))" } ?? "")) : L10n.text("Disconnected"))
                        if extStorage.isConnected {
                            LabeledContent(L10n.text("SSD Free Space"), value: ByteText.string(UInt64(max(extStorage.freeBytes, 0))))
                        }
                    } else if let mountedExt = machines.all.first(where: \.isExternal) {
                        LabeledContent(L10n.text("Mounted Portable Drive"), value: mountedExt.externalDriveName ?? L10n.text("External SSD"))
                        LabeledContent(L10n.text("Connection Status"), value: mountedExt.isAvailable ? L10n.text("Connected") : L10n.text("Disconnected"))
                    }
                    Button(L10n.text("Select / Change External SSD Folder…")) {
                        pickingExternalFolder = true
                    }
                    .disabled(extStorage.isClearing || machines.isBusy || Machines.isVMRunning)

                    if extStorage.isConfigured || machines.all.contains(where: \.isExternal) {
                        Button {
                            ssdDialog = .confirmEject
                        } label: {
                            Label(L10n.text("Safe Eject SSD (Preserve All Data)"), systemImage: "eject")
                        }
                        .disabled(extStorage.isClearing || machines.isBusy || Machines.isVMRunning)
                    }

                    if extStorage.canClearDrive {
                        Button(role: .destructive) {
                            if let summary = extStorage.inspectHengeDataOnDrive() {
                                ssdDialog = .confirmClear(summary)
                            }
                        } label: {
                            Label(L10n.text("Erase DuoDesk / Henge Data on SSD…"), systemImage: "trash")
                        }
                        .disabled(extStorage.isClearing || machines.isBusy || Machines.isVMRunning)
                    }

                    if extStorage.isClearing {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(L10n.text("Erasing DuoDesk / Henge data on SSD…")).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if let msg = extStorage.statusMessage {
                        Text(L10n.text(msg)).font(.footnote).foregroundStyle(Desk.good)
                    }
                    if let err = extStorage.lastError {
                        Text(L10n.text(err)).font(.footnote).foregroundStyle(Desk.bad)
                    }
                    LabeledContent(L10n.text("Hardware Identifier"), value: "\(Device.marketingName) (\(Device.chipName ?? "arm64"))")
                    LabeledContent(
                        L10n.text("Version"),
                        value: L10n.format(
                            "%@ (Build %@)",
                            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
                            Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
                        )
                    )
                }
                .listRowBackground(Desk.card)
                Section(L10n.text("Diagnostic Logs")) {
                    ShareLink(item: HengeLog.logFileURL) { Label(L10n.text("Share henge.log"), systemImage: "square.and.arrow.up") }
                }
                .listRowBackground(Desk.card)
                LanguageAndKeyboardSettings()
                Section(L10n.text("About DuoDesk")) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.text("DuoDesk — macOS Virtualization for iPadOS & iOS"))
                            .font(.system(size: 14, weight: .semibold))
                        Text(verbatim: "By Dihtech instagram @dih_tech")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
                .listRowBackground(Desk.card)
            }
            .scrollContentBackground(.hidden)
            .background(Desk.page)
            .navigationTitle(L10n.text("Settings"))
            .fileImporter(isPresented: $pickingExternalFolder, allowedContentTypes: [.folder]) { result in
                if case let .success(url) = result {
                    _ = extStorage.selectFolder(url)
                }
            }
            .confirmationDialog(
                ssdDialogTitle,
                isPresented: Binding(get: { ssdDialog != nil }, set: { if !$0 { ssdDialog = nil } }),
                titleVisibility: .visible,
                presenting: ssdDialog
            ) { dialog in
                switch dialog {
                case .confirmEject:
                    Button(L10n.text("Safe Eject SSD (Preserve All Data)")) {
                        _ = extStorage.safeEjectDrive()
                    }
                case .confirmClear(let summary):
                    Button(
                        summary.totalBytes > 0
                            ? L10n.format("Erase Henge Data Only (Free %@)", String(describing: ByteText.string(UInt64(summary.totalBytes))))
                            : L10n.text("Confirm Erase Henge Data"),
                        role: .destructive
                    ) {
                        extStorage.clearAllHengeDataOnDrive(confirmed: summary)
                    }
                }
            } message: { dialog in
                switch dialog {
                case .confirmEject:
                    Text(L10n.format("Verifies no VMs or file transfers are active, then releases Henge access permissions and mount records for \"%@\". All macOS images and personal files on the SSD remain intact for future use on this or any other iPad.", String(describing: extStorage.effectiveDriveName)))
                case .confirmClear(let summary):
                    if summary.isEmpty {
                        Text(L10n.format("No Henge VMs or temporary install files found on \"%@\". Other personal files on your SSD are unaffected.", String(describing: summary.driveName)))
                    } else {
                        Text(L10n.format("Deletes only Henge data on \"%@\" (%@ Mac(s)%@, freeing ~%@). All other personal files on your SSD remain intact. This action cannot be undone.", String(describing: summary.driveName), String(describing: summary.machineCount), String(describing: summary.hasInstallFiles ? L10n.text(", including HengeInstall temp files") : ""), String(describing: ByteText.string(UInt64(summary.totalBytes)))))
                    }
                }
            }
        }
    }
}

private struct LanguageAndKeyboardSettings: View {
    @AppStorage(AppLanguage.storageKey) private var language = AppLanguage.en.rawValue
    @AppStorage(DuoKeyLayout.storageKey) private var layout = DuoKeyLayout.us
    @Environment(\.locale) private var interfaceLocale

    var body: some View {
        let _ = interfaceLocale
        Section(L10n.text("Language and Keyboard")) {
            Picker(L10n.text("App language"), selection: $language) {
                Text(verbatim: "English").tag(AppLanguage.en.rawValue)
                Text(verbatim: "Português (Brasil)").tag(AppLanguage.ptBR.rawValue)
            }
            .pickerStyle(.menu)
            Text(L10n.text("Changes take effect immediately in DuoDesk. The language of macOS stays the same."))
                .font(.footnote).foregroundStyle(.secondary)
            Picker(L10n.text("Keyboard layout"), selection: $layout) {
                Text(L10n.text("US (Default)")).tag(DuoKeyLayout.us)
                Text(L10n.text("Brazilian (ABNT2)")).tag(DuoKeyLayout.abnt2)
                Text(L10n.text("Spanish (ISO)")).tag(DuoKeyLayout.spanish)
                Text(L10n.text("German (QWERTZ)")).tag(DuoKeyLayout.german)
                Text(L10n.text("French (PC AZERTY)")).tag(DuoKeyLayout.french)
            }
            .pickerStyle(.menu)
            Text(L10n.text("Only the virtual keyboard changes. Select the matching input source in System Settings › Keyboard on your Mac so the characters match the keys."))
                .font(.footnote).foregroundStyle(.secondary)
        }
        .listRowBackground(Desk.card)
    }
}
