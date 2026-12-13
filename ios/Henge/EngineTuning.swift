import Foundation

/// Engine settings, without a rebuild. Defaults below, then the Performance settings,
/// then Documents/henge-env.txt (KEY=VALUE per line, # comments; {Documents} in a value is that folder) overrides them all.
/// Applied at launch and again before each Mac starts, so changes need no relaunch.
enum EngineTuning {
    static let lock120Key = "duo.lock120"
    static let refreshKey = "henge.perf.hz"
    static let superblocksKey = "henge.perf.superblocks"
    static let wfiSpinKey = "henge.perf.wfiSpin"
    static let fastFlushKey = "henge.perf.fastFlush"
    static let pCoreQosKey = "henge.perf.pCoreQos"
    static let compactJitMetadataKey = "henge.perf.compactJitMetadata"

    static let defaults: [String: String] = [
        "HV_HZ": "60",
        "HV_WFI_SPIN": "0",    // microseconds an idle CPU watches for work before sleeping
        "HV_SYNC_WAIT": "2",   // park long CPU waits earlier under thermal pressure
        "HV_RAM_NO_PREFAULT": "1", // fault file-backed pages on demand instead of dirtying all RAM at boot
        "HV_FLUSH": "2",       // disk flush: F_BARRIERFSYNC, ordered but without a full fsync
        "HV_QOS": "init",      // leave interactive priority to input and presentation by default
        "HV_SHADER_DUMP": "0", // Avoid diagnostic library writes on application launch.
        "HV_STATS": "0",       // detailed CPU/MMU profiling adds work per event; opt in via henge-env.txt
    ]

    static func lock120Active(_ d: UserDefaults = .standard) -> Bool {
        d.bool(forKey: lock120Key) && Device.maxDisplayRefreshHz >= 120
    }

    static func apply(defaults d: UserDefaults = .standard, documents: URL? = nil) {
        var env = defaults
#if os(iOS)
        let defaultCompact = ProcessInfo.processInfo.physicalMemory < (10_000 << 20)
        let compactOn = (d.object(forKey: compactJitMetadataKey) as? Bool) ?? defaultCompact
        env["HV_COMPACT_JIT_METADATA"] = compactOn ? "1" : "0"
#else
        env["HV_COMPACT_JIT_METADATA"] = d.bool(forKey: compactJitMetadataKey) ? "1" : "0"
#endif
        let locked = lock120Active(d)
        let requested = locked ? 120 : (d.object(forKey: refreshKey) as? Int) ?? Device.maxDisplayRefreshHz
        env["HV_HZ"] = String(requested)
        if (d.object(forKey: superblocksKey) as? Bool) ?? true { env["HV_SUPERBLOCKS"] = "1" } else { unsetenv("HV_SUPERBLOCKS") }
#if os(iOS)
        if d.bool(forKey: wfiSpinKey) {
            env["HV_WFI_SPIN"] = "50"
        }
        if d.object(forKey: fastFlushKey) as? Bool == false { env["HV_FLUSH"] = "0" }
        else if d.object(forKey: fastFlushKey) == nil { env["HV_FLUSH"] = "1" }
#else
        if d.bool(forKey: wfiSpinKey) { env["HV_WFI_SPIN"] = "50" }
        if d.object(forKey: fastFlushKey) as? Bool == false { env["HV_FLUSH"] = "0" }
#endif
        if requested == 30 { env["HV_QOS"] = "balanced" }
        if d.bool(forKey: pCoreQosKey) { env["HV_QOS"] = "ui" }
        let docs = documents ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        // GPU command trace: on while Documents/trace-on exists (it is checked every frame, so it can be toggled live).
        env["HV_PVG_TRACE_FILE"] = docs.appendingPathComponent("trace-on").path
        let url = docs.appendingPathComponent("henge-env.txt")
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            for raw in text.split(whereSeparator: \.isNewline) {
                let line = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)?
                    .trimmingCharacters(in: .whitespaces) ?? ""
                guard let eq = line.firstIndex(of: "="), eq != line.startIndex else { continue }
                // {Documents} stands for this folder: its absolute path changes when Henge is reinstalled.
                env[String(line[..<eq]).trimmingCharacters(in: .whitespaces)] = String(line[line.index(after: eq)...])
                    .trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "{Documents}", with: docs.path)
            }
        }
        // Apply the display limit after file overrides too.
        let hz = Int(env["HV_HZ"] ?? "") ?? 60
        env["HV_LOCK_120"] = locked ? "1" : "0"
        // Only guests subscribing to timing events will receive them.
        env["HV_PVG_VBLANK"] = locked ? "1" : (env["HV_PVG_VBLANK"] ?? "0")
        env["HV_HZ"] = locked ? "120" : String(min([30, 60, 120].contains(hz) ? hz : 60, Device.maxDisplayRefreshHz))
        for (k, v) in env.sorted(by: { $0.key < $1.key }) {
            setenv(k, v, 1)
            HengeLog.log("tuning", "\(k)=\(v)")
        }
    }
}
