// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Codable messages shared by Henge and its JIT helper extension. Compiled into
/// both targets. Each travels as JSON in an extension request's item
/// (userInfo[itemKey]), to the helper and back.
struct HengeJITRequest: Codable, Sendable {
    static let itemKey = "henge-jit-request"

    enum Operation: String, Codable, Sendable {
        /// Check LocalDevVPN and download, mount and verify the Developer Disk Image.
        case prepare
        /// Attach to `targetPID` and run the JIT script until it detaches.
        case enable
        case resetDDI
    }

    let operation: Operation
    let targetPID: Int32?
    let pairingData: Data?
    let scriptBase64: String?
    /// The port the device is currently advertising for RemotePairing. iOS picks
    /// a new one when it boots; nil means StikJIT's default.
    let rsdPort: UInt16?
    var useLocalTunnel: Bool = false

    static func prepare(pairingData: Data, rsdPort: UInt16? = nil) -> HengeJITRequest {
        HengeJITRequest(operation: .prepare, targetPID: nil,
                       pairingData: pairingData, scriptBase64: nil, rsdPort: rsdPort)
    }

    static func enable(targetPID: Int32, pairingData: Data,
                       scriptBase64: String, rsdPort: UInt16? = nil) -> HengeJITRequest {
        HengeJITRequest(operation: .enable, targetPID: targetPID,
                       pairingData: pairingData, scriptBase64: scriptBase64, rsdPort: rsdPort)
    }

    static var resetDDI: HengeJITRequest {
        HengeJITRequest(operation: .resetDDI, targetPID: nil,
                       pairingData: nil, scriptBase64: nil, rsdPort: nil)
    }

    struct Response: Codable, Sendable {
        static let itemKey = "henge-jit-response"
        let success: Bool
        let message: String
        let txmPresent: Bool?
    }
}

/// Select the local peer only when there is a single matching active tunnel.
/// A cellular PDP interface, Wi-Fi or an unrelated VPN must never qualify.
enum JITRoute {
    static let preferenceKey = "duo.cellularJIT"

    static func useTunnel(enabled: Bool, wifi: Bool, wired: Bool) -> Bool {
        enabled && !wifi && !wired
    }

    static func matches(name: String, address: UInt32) -> Bool {
        name.hasPrefix("utun") && (address == 0x0a070101 || address == 0x0a070000)
    }

    static func select(_ candidates: Set<UInt32>) -> UInt32? {
        guard candidates.count == 1, let index = candidates.first, index != 0 else { return nil }
        return index
    }

    #if canImport(Darwin)
    static var tunnelIndex: UInt32? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(first) }
        var indices = Set<UInt32>()
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let item = p.pointee
            guard item.ifa_flags & UInt32(IFF_UP) != 0, let address = item.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET) else { continue }
            let ip = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
            }
            if matches(name: String(cString: item.ifa_name), address: ip) {
                indices.insert(if_nametoindex(item.ifa_name))
            }
        }
        return select(indices)
    }
    #endif
}
