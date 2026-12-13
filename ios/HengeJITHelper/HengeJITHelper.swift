// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import StikJIT

/// The debugger half of Built-in StikJIT (docs/06-built-in-jit.md).
///
/// A process cannot synchronously debug itself, so Henge starts this extension,
/// sends it its PID, the pairing file and henge-jit.js, and StikJIT attaches over
/// LocalDevVPN and services the script's trap requests until Henge detaches.
private enum HengeJITWork {
    /// One request at a time: enabling JIT holds this queue while the debugger is attached.
    static let queue = DispatchQueue(label: "com.henge.app.jit-helper")

    static func handle(_ request: HengeJITRequest) -> HengeJITRequest.Response {
        let manager = FileManager.default
        let root = manager.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StikJIT", isDirectory: true)
        let paths = DDIPaths.default(in: root)
        var configuration = StikJIT.Configuration.default
        /// Appended to the reply so Henge's log shows how the port was chosen.
        var portNote = ""
        var needsScan = false
        let scoped = request.useLocalTunnel && request.operation != .resetDDI
        if scoped {
            // LocalDevVPN may still be bringing the interface up on return
            // from its app. Wait on this serial worker, never on the UI.
            var index = JITRoute.tunnelIndex
            for _ in 0..<12 {
                if index != nil { break }
                Thread.sleep(forTimeInterval: 0.2)
                index = JITRoute.tunnelIndex
            }
            guard let index else {
                return .init(success: false, message: "LocalDevVPN interface unavailable. Connect LocalDevVPN on this iPhone and retry.", txmPresent: nil)
            }
            configuration.localDeviceInterface = index
            // Without a local advertisement only reuse a previously verified
            // port or the SDK default. Never enumerate ports on cellular.
            let saved = UInt16(exactly: UserDefaults.standard.integer(forKey: lastPortKey))
            configuration.rsdPort = request.rsdPort ?? saved.flatMap { $0 == 0 ? nil : $0 } ?? configuration.rsdPort
            portNote = " [LocalDevVPN, \(request.rsdPort != nil ? "local service" : saved != nil ? "last working port" : "default port")]"
        } else if let rsdPort = request.rsdPort {
            configuration.rsdPort = rsdPort
        } else if request.operation != .resetDDI {
            // Henge found no advertised port. StikJIT's 49152 is closed when the device picked another at boot.
            let lookup = RSDPortResolver.resolve()
            NSLog("[HengeJIT] RemotePairing port: %@", lookup.detail)
            if let port = lookup.port { configuration.rsdPort = port } else { needsScan = true }
            portNote = " [helper port lookup: \(lookup.detail); using \(configuration.rsdPort)]"
        }

        do {
            try manager.createDirectory(at: root, withIntermediateDirectories: true)
            if request.operation == .resetDDI {
                try StikJIT.resetCachedDDI(at: paths)
                return .init(success: true, message: "Developer Disk Image (DDI) cache has been reset.",
                             txmPresent: StikJIT.isTXMPresent)
            }

            guard let pairingData = request.pairingData, !pairingData.isEmpty else {
                throw NSError(domain: "HengeJITHelper", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "No pairing file provided."])
            }
            let pairingURL = root.appendingPathComponent("pairingFile-\(UUID().uuidString).plist")
            try pairingData.write(to: pairingURL, options: .atomic)
            defer { try? manager.removeItem(at: pairingURL) }
            if needsScan {
                if let port = findRSDPort(pairingFile: pairingURL, base: configuration) {
                    configuration.rsdPort = port
                    portNote += " [port scan: using \(port)]"
                } else {
                    portNote += " [port scan: no RemotePairing port found]"
                }
            }

            switch request.operation {
            case .prepare:
                let readiness = StikJIT.prepareDevice(
                    pairingFile: pairingURL, paths: paths, configuration: configuration,
                    progress: { NSLog("[HengeJIT] prepare: %@", String(describing: $0)) })
                switch readiness {
                case .ready(let security):
                    UserDefaults.standard.set(Int(configuration.rsdPort), forKey: lastPortKey)
                    return .init(success: true,
                                 message: "LocalDevVPN is connected and Developer Disk Image (DDI) is ready." + portNote,
                                 txmPresent: security.isTXMPresent)
                case .unreachable(let reason), .preparationFailed(let reason):
                    if scoped && request.rsdPort == nil { UserDefaults.standard.removeObject(forKey: lastPortKey) }
                    return .init(success: false, message: reason + portNote, txmPresent: StikJIT.isTXMPresent)
                @unknown default:
                    return .init(success: false, message: "StikJIT returned an unknown preparation state.",
                                 txmPresent: StikJIT.isTXMPresent)
                }
            case .enable:
                guard let targetPID = request.targetPID,
                      let scriptBase64 = request.scriptBase64, !scriptBase64.isEmpty else {
                    throw NSError(domain: "HengeJITHelper", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey:
                                    "Target process or JIT script was not provided."])
                }
                try StikJIT.enableJIT(
                    targetPID: targetPID,
                    pairingFile: pairingURL,
                    ddiPaths: paths,
                    configuration: configuration,
                    script: .customBase64(scriptBase64),
                    forceScript: true,
                    preparationProgress: { NSLog("[HengeJIT] prepare: %@", String(describing: $0)) },
                    progress: { NSLog("[HengeJIT] %@", $0) })
                UserDefaults.standard.set(Int(configuration.rsdPort), forKey: lastPortKey)
                return .init(success: true, message: "iDream detached cleanly from its built-in JIT helper." + portNote,
                             txmPresent: StikJIT.isTXMPresent)
            case .resetDDI:
                preconditionFailure("Handled above")
            }
        } catch {
            if scoped && request.rsdPort == nil { UserDefaults.standard.removeObject(forKey: lastPortKey) }
            return .init(success: false, message: error.localizedDescription + portNote,
                         txmPresent: StikJIT.isTXMPresent)
        }
    }

    private static let lastPortKey = "henge.lastRSDPort"

    /// The last port that worked, then every open port in iOS's range, each probed with a real StikJIT call.
    /// The port changes at each reboot of the device, so a stale remembered one just falls through to the scan.
    private static func findRSDPort(pairingFile: URL, base: StikJIT.Configuration) -> UInt16? {
        func works(_ port: UInt16) -> Bool {
            var probe = base
            probe.rsdPort = port
            probe.connectionTimeout = 2
            return (try? StikJIT.isDDIMounted(pairingFile: pairingFile, configuration: probe)) != nil
        }
        let last = UInt16(exactly: UserDefaults.standard.integer(forKey: lastPortKey)) ?? 0
        if last != 0, works(last) { return last }
        let open = RSDPortScanner.openPorts(host: base.deviceAddress)
        NSLog("[HengeJIT] open ports: %@", open.map(String.init).joined(separator: ","))
        guard let port = open.first(where: works) else { return nil }
        UserDefaults.standard.set(Int(port), forKey: lastPortKey)
        return port
    }
}

/// NSExtensionPrincipalClass (Info.plist). The request arrives as JSON in the
/// first input item; the response goes back as JSON in the item the request
/// completes with. Enable completes only once Henge's script has detached, so
/// the request, and this process, last as long as the debugger does.
@objc(HengeJITHelperHandler)
final class HengeJITHelperHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let info = (context.inputItems.first as? NSExtensionItem)?.userInfo
        let data = info?[HengeJITRequest.itemKey] as? Data
        HengeJITWork.queue.async {
            let response: HengeJITRequest.Response
            if let data, let request = try? JSONDecoder().decode(HengeJITRequest.self, from: data) {
                response = HengeJITWork.handle(request)
            } else {
                response = .init(success: false, message: "iDream JIT Helper did not receive request data.",
                                 txmPresent: nil)
            }
            let item = NSExtensionItem()
            item.userInfo = [HengeJITRequest.Response.itemKey: (try? JSONEncoder().encode(response)) ?? Data()]
            context.completeRequest(returningItems: [item], completionHandler: nil)
        }
    }
}
