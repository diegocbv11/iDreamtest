import Foundation

/// Local checks for the native account pane. No sign-in requests or user input.
/// These fixed lines never submit Return. The guest remains the only place
/// that evaluates them, displays results or handles account authentication.
enum SonomaAccount {
    static func available(os: String?) -> Bool {
        guard let os, !os.isEmpty else { return true } // Imported Mac without a release label.
        return os.localizedCaseInsensitiveContains("Sonoma") || os == "macOS 14" || os.hasPrefix("macOS 14.")
    }

    enum Check: CaseIterable {
        case connection, errors
        var command: String {
            switch self {
            case .connection:
                // curl -q ignores any user curlrc (including cookies and custom headers).
                // Never follow redirects, skip TLS checks or submit credentials.
                return #"/bin/date -u; for h in account.apple.com www.icloud.com; do echo "$h"; /usr/bin/curl -q -sSI -o /dev/null --max-time 12 -w 'HTTPS %{http_code}\n' "https://$h/"; done"#
            case .errors:
                // Only print an allowlisted error family and its integer value.
                return #"(/usr/bin/log show --last 3m --style compact --predicate 'process IN {"akd","accountsd","appleaccountd","cloudd"}' 2>/dev/null | "# + Self.filter + ")"
            }
        }

        static let filter = #"/usr/bin/grep -Eo '(NSURLErrorDomain|kCFErrorDomainCFNetwork|AKAuthenticationError(Domain)?|ACErrorDomain|AAErrorDomain|CKErrorDomain) Code=-?[0-9]{1,8}' | /usr/bin/sort -u"#
    }
}
