import Foundation

@main
struct SonomaTests {
    static func main() throws {
        precondition(SonomaAccount.available(os: "macOS Sonoma 14.6.1"))
        precondition(SonomaAccount.available(os: "macOS 14.7"))
        precondition(!SonomaAccount.available(os: "macOS 27.2"))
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
        print("Sonoma checks passed: guest scope, shell syntax and error redaction")
    }
}
