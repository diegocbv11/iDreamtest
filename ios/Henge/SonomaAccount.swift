import Foundation
import CryptoKit

/// Local checks for the native account pane. No sign-in requests or user input.
/// These fixed lines never submit Return. The guest remains the only place
/// that evaluates them, displays results or handles account authentication.
enum SonomaAccount {
    static func available(os: String?) -> Bool {
        guard let os, !os.isEmpty else { return true } // Imported Mac without a release label.
        let version = os.split(separator: " ").last.map(String.init) ?? ""
        if version == "27.2" || version.hasPrefix("27.2.") || os.hasPrefix("macOS 27.2 ") { return true }
        return os.localizedCaseInsensitiveContains("Sonoma") || os == "macOS 14" || os.hasPrefix("macOS 14.")
    }

    // The guest requests this immutable tool from the built-in share. No
    // account database, keychain, system provisioning store or privileged action.
    static let cacheTool = #"""
    set -eu
    umask 077
    case "$(/usr/bin/sw_vers -productVersion)" in
        14.*) base=.iDream-Sonoma-Backup ;;
        27.2|27.2.*) base=.iDream-27.2-Backup ;;
        *) echo "Somente para macOS Sonoma 14 ou macOS 27.2."; exit 1 ;;
    esac
    [ "$(/usr/bin/id -u)" != 0 ] || { echo "Use sua conta normal, sem sudo."; exit 1; }
    case "$1" in refresh|restore) ;; *) exit 1 ;; esac
    cd "$HOME/Library/Caches" || exit 1
    [ ! -L "$HOME/Library/Caches" ] && [ ! -L CloudKit ] || exit 1
    [ ! -L "$base" ] || exit 1
    setname="$1"
    if [ "$setname" = refresh ]; then
        [ ! -e "$base" ] || { echo "Backup ja existe. Nao foi substituido."; exit 1; }
    else
        [ -d "$base" ] || { echo "Nenhum backup para restaurar."; exit 1; }
    fi
    # Only ordinary cache directories. Never move a link or its target.
    set -- com.apple.akd com.apple.authkit com.apple.AppleMediaServices CloudKit/com.apple.akd
    found=0
    for cache in "$@"; do
        name="${cache##*/}"
        [ "$cache" != CloudKit/com.apple.akd ] || name=CloudKit-akd
        for path in "$cache" "$base/$name"; do
            [ ! -L "$path" ] && { [ ! -e "$path" ] || [ -d "$path" ]; } || exit 1
        done
        if [ "$setname" = refresh ]; then
            if [ -d "$cache" ]; then found=1; fi
        elif [ -d "$base/$name" ]; then
            found=1
        fi
    done
    [ "$found" = 1 ] || { echo "Nenhum cache aplicavel. Nada foi alterado."; exit 0; }
    if [ "$setname" = refresh ]; then
        /bin/mkdir "$base"
    else
        newer=$(/usr/bin/mktemp -d "${base%-Backup}-New.XXXXXX")
    fi
    for cache in "$@"; do
        name="${cache##*/}"
        [ "$cache" != CloudKit/com.apple.akd ] || name=CloudKit-akd
        if [ "$setname" = refresh ]; then
            [ -d "$cache" ] || continue
            /bin/mv -n "$cache" "$base/$name"
        else
            [ -d "$base/$name" ] || continue
            if [ "$cache" = CloudKit/com.apple.akd ]; then /bin/mkdir -p CloudKit; fi
            if [ -d "$cache" ]; then /bin/mv -n "$cache" "$newer/$name"; fi
            [ ! -e "$cache" ] || { echo "Cache em uso. Reinicie o Mac e tente restaurar."; exit 1; }
            /bin/mv -n "$base/$name" "$cache"
        fi
    done
    if [ "$setname" = restore ]; then
        /bin/rmdir "$base"
        /bin/rmdir "$newer" 2>/dev/null || :
    fi
    echo "Operacao concluida. Reinicie o Mac e tente entrar nos Ajustes do Sistema."
    """#

    static var toolHash: String {
        SHA256.hash(data: Data(cacheTool.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Check the exact bytes before passing the in-memory script to sh.
    /// No temporary script, no proxy, no redirect, no submission of Return.
    static func cacheCommand(restore: Bool) -> String {
        let mode = restore ? "restore" : "refresh"
        return #"(s=$(/usr/bin/curl -qfsS --noproxy '*' -m 10 http://10.0.2.4/.henge/sonoma) && [ "$(printf %s "$s" | /usr/bin/shasum -a 256 | /usr/bin/cut -c1-64)" = "\#(toolHash)" ] && printf %s "$s" | /bin/sh -s -- \#(mode) || echo 'Falha. Confira a rede e o comando.')"#
    }

    enum Check: CaseIterable {
        case connection, errors, refresh, restore
        var command: String {
            switch self {
            case .refresh: return SonomaAccount.cacheCommand(restore: false)
            case .restore: return SonomaAccount.cacheCommand(restore: true)
            case .connection:
                // curl -q ignores any user curlrc (including cookies and custom headers).
                // Never follow redirects, skip TLS checks or submit credentials.
                return #"/bin/date -u; for h in account.apple.com idmsa.apple.com setup.icloud.com www.icloud.com; do echo "$h"; /usr/bin/curl -q -sSI -o /dev/null --connect-timeout 5 --max-time 12 -w 'HTTPS %{http_code}\n' "https://$h/"; done"#
            case .errors:
                // Only print an allowlisted error family and its integer value.
                return #"(/usr/bin/log show --last 3m --style compact --predicate 'process IN {"akd","accountsd","appleaccountd","cloudd","apsd","AppleIDAuthAgent"}' 2>/dev/null | "# + Self.filter + ")"
            }
        }

        static let filter = #"/usr/bin/grep -Eo '(NSURLErrorDomain|kCFErrorDomainCFNetwork|AKAuthenticationError(Domain)?|ACErrorDomain|AAErrorDomain|CKErrorDomain) Code=-?[0-9]{1,8}' | /usr/bin/sort -u"#
    }
}
