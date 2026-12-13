import Foundation

enum Device {
    static let maxDisplayRefreshHz = Int(ProcessInfo.processInfo.environment["TEST_HZ"] ?? "60") ?? 60
}

enum HengeLog {
    static func log(_ category: String, _ message: String) {}
}

@main
struct EngineTuningTests {
    static func main() throws {
        let suite = "com.henge.tests.tuning.\(UUID().uuidString)"
        let preferences = UserDefaults(suiteName: suite)!
        let documents = FileManager.default.temporaryDirectory
            .appendingPathComponent("ipac-tuning-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        defer {
            preferences.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: documents)
        }
        var checks = 0
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            precondition(condition(), message)
            checks += 1
        }
        func environment(_ key: String) -> String? {
            getenv(key).map { String(cString: $0) }
        }

        setenv("HV_RAM_TEST_SENTINEL", "over-physical-memory", 1)
        EngineTuning.apply(defaults: preferences, documents: documents)
        expect(environment("HV_COMPACT_JIT_METADATA") == "0", "Compact metadata is opt-in")
        expect(environment("HV_RAM_TEST_SENTINEL") == "over-physical-memory",
               "Metadata settings preserve unrelated environment entries")
        expect(environment("HV_HZ") == String(Device.maxDisplayRefreshHz), "Panel default")
        preferences.set(120, forKey: EngineTuning.refreshKey)
        EngineTuning.apply(defaults: preferences, documents: documents)
        expect(environment("HV_HZ") == String(Device.maxDisplayRefreshHz), "Display cap")
        preferences.set(60, forKey: EngineTuning.refreshKey)
        EngineTuning.apply(defaults: preferences, documents: documents)
        expect(environment("HV_HZ") == "60", "Explicit 60 Hz on every display")
        expect(environment("HV_WFI_SPIN") == "0", "Idle CPUs sleep by default")
        preferences.set(true, forKey: EngineTuning.wfiSpinKey)
        EngineTuning.apply(defaults: preferences, documents: documents)
        expect(environment("HV_WFI_SPIN") == "50", "Opt-in fast wake")
        preferences.set(false, forKey: EngineTuning.wfiSpinKey)
        preferences.set(30, forKey: EngineTuning.refreshKey)
        EngineTuning.apply(defaults: preferences, documents: documents)
        expect(environment("HV_WFI_SPIN") == "0", "Turning off fast wake restores idle sleep")
        expect(environment("HV_LOCK_120") == "0", "Lock is opt-in")
        preferences.set(true, forKey: EngineTuning.lock120Key)
        EngineTuning.apply(defaults: preferences, documents: documents)
        let supported = Device.maxDisplayRefreshHz >= 120
        expect(environment("HV_LOCK_120") == (supported ? "1" : "0"), "Panel support")
        expect(EngineTuning.lock120Active(preferences) == supported, "Host and guest request the same lock")
        expect(environment("HV_PVG_VBLANK") == (supported ? "1" : "0"), "Guest timing enabled for lock")
        expect(environment("HV_HZ") == (supported ? "120" : "30"), "Temporary refresh override")
        preferences.set(false, forKey: EngineTuning.lock120Key)
        EngineTuning.apply(defaults: preferences, documents: documents)
        expect(environment("HV_LOCK_120") == "0", "Clear previous session lock")
        expect(environment("HV_PVG_VBLANK") == "0", "Clear previous session timing")
        expect(environment("HV_HZ") == "30", "Respect power saving preference")
        expect(environment("HV_STATS") == "0", "Interactive sessions do not profile hot CPU paths by default")
        expect(environment("HV_SYNC_WAIT") == "2", "Adaptive wait policy")
        expect(environment("HV_RAM_NO_PREFAULT") == "1", "File-backed RAM is demand paged at boot")
        expect(environment("HV_QOS") == "balanced", "30 Hz uses normal CPU priority")
        preferences.set(true, forKey: EngineTuning.pCoreQosKey)
        EngineTuning.apply(defaults: preferences, documents: documents)
        expect(environment("HV_QOS") == "ui", "An explicitly saved high priority is preserved")
        preferences.set(false, forKey: EngineTuning.pCoreQosKey)
        EngineTuning.apply(defaults: preferences, documents: documents)
        expect(environment("HV_QOS") == "balanced", "Turning off high priority restores 30 Hz policy")
        preferences.set(60, forKey: EngineTuning.refreshKey)
        EngineTuning.apply(defaults: preferences, documents: documents)
        expect(environment("HV_QOS") == "init", "60 Hz restores original priority")

        preferences.set(true, forKey: EngineTuning.compactJitMetadataKey)
        EngineTuning.apply(defaults: preferences, documents: documents)
        expect(environment("HV_COMPACT_JIT_METADATA") == "1", "The option reaches the engine")
        preferences.set(false, forKey: EngineTuning.compactJitMetadataKey)
        EngineTuning.apply(defaults: preferences, documents: documents)
        expect(environment("HV_COMPACT_JIT_METADATA") == "0", "Disabling clears a previous enable")

        preferences.set(true, forKey: EngineTuning.compactJitMetadataKey)
        let envFile = documents.appendingPathComponent("henge-env.txt")
        try "HV_COMPACT_JIT_METADATA=0\nHV_STATS=10\nHV_SYNC_WAIT=0\n".write(to: envFile, atomically: true, encoding: .utf8)
        EngineTuning.apply(defaults: preferences, documents: documents)
        expect(environment("HV_COMPACT_JIT_METADATA") == "0", "Existing explicit env overrides still win")
        expect(preferences.bool(forKey: EngineTuning.compactJitMetadataKey),
               "Overrides do not rewrite the saved preference")
        expect(environment("HV_RAM_TEST_SENTINEL") == "over-physical-memory",
               "Enabling also preserves unrelated environment entries")
        expect(environment("HV_STATS") == "10", "Diagnostic sessions can explicitly enable hot-path profiling")
        expect(environment("HV_SYNC_WAIT") == "0", "An explicit sync policy wins over the thermal default")
        preferences.set(true, forKey: EngineTuning.lock120Key)
        try "HV_HZ=30\nHV_LOCK_120=0\n".write(to: envFile, atomically: true, encoding: .utf8)
        EngineTuning.apply(defaults: preferences, documents: documents)
        expect(environment("HV_HZ") == (supported ? "120" : "30"), "Lock after overrides")
        expect(environment("HV_LOCK_120") == (supported ? "1" : "0"), "Panel limit after overrides")
        preferences.set(false, forKey: EngineTuning.lock120Key)
        try FileManager.default.removeItem(at: envFile)
        EngineTuning.apply(defaults: preferences, documents: documents)
        expect(environment("HV_STATS") == "0", "Removing the diagnostic override disables profiling on the next boot")
        expect(environment("HV_SYNC_WAIT") == "2", "Removing the override restores the heat policy")

        print("Engine tuning: \(checks) checks passed")
    }
}
