import Foundation

@main
struct SonomaTests {
    static func main() throws {
        precondition(SonomaAccount.available(os: "macOS Sonoma 14.6.1"))
        precondition(SonomaAccount.available(os: "macOS 14.7"))
        precondition(SonomaAccount.available(os: "macOS 27.2"))
        precondition(SonomaAccount.available(os: "macOS 27.2.1"))
        precondition(!SonomaAccount.available(os: "macOS 27.20"))
        precondition(!SonomaAccount.available(os: "macOS Sequoia 15.6.1"))
        for check in SonomaAccount.Check.allCases {
            let cmd = check.command
            precondition(!cmd.contains("\n") && !cmd.contains("\r") && cmd.utf8.allSatisfy { $0 >= 32 && $0 < 127 })
            let parse = Process()
            parse.executableURL = URL(fileURLWithPath: "/bin/zsh")
            parse.arguments = ["-n", "-c", cmd]
            try parse.run()
            parse.waitUntilExit()
            precondition(parse.terminationStatus == 0)
        }
        let filter = Process(), result = Pipe()
        filter.executableURL = URL(fileURLWithPath: "/bin/sh")
        filter.arguments = ["-c", "echo 'user@example.invalid private NSURLErrorDomain Code=-1009 token=private ACErrorDomain Code=4 more' | " + SonomaAccount.Check.filter]
        filter.standardOutput = result
        try filter.run()
        filter.waitUntilExit()
        let lines = String(decoding: result.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        precondition(Set(lines.split(separator: "\n").map(String.init)) == ["NSURLErrorDomain Code=-1009", "ACErrorDomain Code=4"])
        // Run only in a synthetic home. Substitute sw_vers on newer macOS runners.
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("sonoma-check-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: home) }
        let cache = home.appendingPathComponent("Library/Caches")
        let folder = cache.appendingPathComponent("com.apple.akd")
        let backup = cache.appendingPathComponent(".iDream-Sonoma-Backup")
        let marker = folder.appendingPathComponent("test")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = Data("before".utf8)
        try old.write(to: marker)
        func run(_ mode: String, _ version: String = "14.6.1", ok: Bool = true) throws {
            let code = SonomaAccount.cacheTool
                .replacingOccurrences(of: "/usr/bin/sw_vers -productVersion", with: "echo " + version)
                .replacingOccurrences(of: "/usr/bin/id -u", with: "echo 501")
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/sh")
            task.environment = ["HOME": home.path, "PATH": "/bin:/usr/bin"]
            task.arguments = ["-c", code, "test", mode]
            try task.run()
            task.waitUntilExit()
            precondition((task.terminationStatus == 0) == ok)
        }
        try run("refresh", "27.20", ok: false)
        try run("refresh", "27.2")
        let current = cache.appendingPathComponent(".iDream-27.2-Backup/com.apple.akd/test")
        precondition(!fm.fileExists(atPath: marker.path) && fm.fileExists(atPath: current.path))
        try run("refresh", "27.2", ok: false)
        try run("restore", "14.6.1", ok: false)
        try run("restore", "27.2.1")
        let previous = try Data(contentsOf: marker)
        precondition(previous == old)
        precondition(fm.fileExists(atPath: marker.path))
        try run("refresh")
        precondition(!fm.fileExists(atPath: folder.path) && fm.fileExists(atPath: backup.path))
        try run("refresh", ok: false)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: marker)
        try run("restore")
        let restored = try Data(contentsOf: marker)
        precondition(restored == old)
        let entries = try fm.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil)
        let saved = entries.first { $0.lastPathComponent.hasPrefix(".iDream-Sonoma-New.") }!
        let preserved = try Data(contentsOf: saved.appendingPathComponent("com.apple.akd/test"))
        precondition(preserved == Data("new".utf8))
        try fm.createSymbolicLink(at: cache.appendingPathComponent("CloudKit"), withDestinationURL: home)
        try run("refresh", ok: false)
        precondition(fm.fileExists(atPath: marker.path))
        print("Sonoma local cache tests passed: OS guard, backup, repeat, restore, regenerated data and symlinks")
        print("Sonoma checks passed: guest scope, shell syntax and error redaction")
    }
}
