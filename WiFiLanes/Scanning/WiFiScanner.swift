import CoreWLAN
import Foundation
import os

protocol WiFiScanning: Sendable {
    func scan() async throws -> ScanSnapshot
    /// What the system already knows from its own recent scans, without using the radio (~25 ms
    /// instead of 3–4 s). May be a little out of date. nil when there is nothing.
    func cached() async -> ScanSnapshot?
}

extension WiFiScanning {
    func cached() async -> ScanSnapshot? { nil }
}

enum WiFiScanError: LocalizedError {
    case noInterface
    case wifiOff

    var errorDescription: String? {
        switch self {
        case .noInterface: "No Wi-Fi interface found."
        case .wifiOff: "Wi-Fi is turned off."
        }
    }
}

/// CoreWLAN-backed scanner. `scanForNetworks` blocks for several seconds, so it runs on a private
/// serial queue rather than the main thread or Swift's cooperative pool.
final class WiFiScanner: WiFiScanning, @unchecked Sendable {
    private let queue = DispatchQueue(label: "io.github.inaitlab.wifilanes.scanner", qos: .utility)
    // Only touched on `queue`.
    private let client = CWWiFiClient.shared()
    private let log = Logger(subsystem: "io.github.inaitlab.wifilanes", category: "scanner")

    func scan() async throws -> ScanSnapshot {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try self.scanBlocking() })
            }
        }
    }

    func cached() async -> ScanSnapshot? {
        await withCheckedContinuation { continuation in
            queue.async {
                let snapshot = try? self.snapshot { $0.cachedScanResults() ?? [] }
                continuation.resume(returning: snapshot.flatMap { $0.networks.isEmpty ? nil : $0 })
            }
        }
    }

    private func scanBlocking() throws -> ScanSnapshot {
        try snapshot { try $0.scanForNetworks(withSSID: nil) }
    }

    private func snapshot(_ find: (CWInterface) throws -> Set<CWNetwork>) throws -> ScanSnapshot {
        guard let interface = client.interface() else { throw WiFiScanError.noInterface }
        guard interface.powerOn() else { throw WiFiScanError.wifiOff }

        let found = try find(interface)
        let networks = found.compactMap(Self.network(from:))
        let connection = Self.connection(from: interface)

        // Names and BSSIDs can reveal where the Mac is, so they stay private in the system log.
        log.info("Scan: \(networks.count) networks; connected to \(connection?.ssid ?? "<redacted>", privacy: .private) \(connection?.bssid ?? "<no bssid>", privacy: .private) ch \(connection?.channel.shortLabel ?? "-", privacy: .public) rssi \(connection?.rssi ?? 0) noise \(connection?.noise ?? 0) country \(interface.countryCode() ?? "-", privacy: .public)")
        for n in networks.sorted(by: { $0.rssi > $1.rssi }) {
            log.debug("  \(n.channel.band.label, privacy: .public) ch \(n.channel.shortLabel, privacy: .public) \(n.rssi) dBm \(n.ssid ?? "<redacted>", privacy: .private) \(n.bssid ?? "", privacy: .private)")
        }
        return ScanSnapshot(date: .now, connection: connection, networks: networks,
                            allowedChannels: Self.allowedChannels(from: interface),
                            countryCode: interface.countryCode().flatMap { $0.isEmpty ? nil : $0.uppercased() })
    }

    private static func network(from n: CWNetwork) -> ScannedNetwork? {
        guard let channel = n.wlanChannel.flatMap(wifiChannel(from:)) else { return nil }
        let name = ScannedNetwork.normalizedSSID(n.ssid)
        let bssid = n.bssid?.lowercased()
        // Hidden: an empty/NUL SSID, or no SSID while the BSSID is visible. (When macOS redacts
        // names for lack of Location access, the BSSID is redacted too, so that case stays "unnamed".)
        let hidden = name.hidden || (name.ssid == nil && bssid != nil)
        return ScannedNetwork(
            ssid: name.ssid,
            bssid: bssid,
            channel: channel,
            rssi: n.rssiValue,
            noise: n.noiseMeasurement == 0 ? nil : n.noiseMeasurement,
            isHidden: hidden
        )
    }

    /// The driver's channel list reflects the regulatory region (e.g. Japan has no 149–165).
    private static func allowedChannels(from i: CWInterface) -> [Band: Set<Int>]? {
        guard let supported = i.supportedWLANChannels(), !supported.isEmpty else { return nil }
        var result: [Band: Set<Int>] = [:]
        for c in supported {
            guard let ch = wifiChannel(from: c) else { continue }
            result[ch.band, default: []].insert(ch.number)
        }
        return result
    }

    private static func connection(from i: CWInterface) -> ConnectionInfo? {
        guard let channel = i.wlanChannel().flatMap(wifiChannel(from:)) else { return nil }
        return ConnectionInfo(
            interfaceName: i.interfaceName ?? "en0",
            ssid: ScannedNetwork.normalizedSSID(i.ssid()).ssid,
            bssid: i.bssid()?.lowercased(),
            channel: channel,
            rssi: i.rssiValue(),
            noise: i.noiseMeasurement() == 0 ? nil : i.noiseMeasurement(),
            txRate: i.transmitRate(),
            phyMode: phyMode(from: i.activePHYMode())
        )
    }

    static func wifiChannel(from c: CWChannel) -> WiFiChannel? {
        let band: Band
        switch c.channelBand {
        case .band2GHz: band = .ghz2_4
        case .band5GHz: band = .ghz5
        case .band6GHz: band = .ghz6
        default:
            // Older drivers report unknown band; infer from the channel number.
            guard c.channelNumber > 0 else { return nil }
            band = c.channelNumber <= 14 ? .ghz2_4 : .ghz5
        }
        let width: ChannelWidth = switch c.channelWidth {
        case .width20MHz: .mhz20
        case .width40MHz: .mhz40
        case .width80MHz: .mhz80
        case .width160MHz: .mhz160
        default: .unknown
        }
        return WiFiChannel(band: band, number: c.channelNumber, width: width)
    }

    private static func phyMode(from m: CWPHYMode) -> PHYMode {
        // Switch on raw values so newer modes (11be) don't need availability checks.
        switch m.rawValue {
        case 1: .a
        case 2: .b
        case 3: .g
        case 4: .n
        case 5: .ac
        case 6: .ax
        case 7: .be
        default: .unknown
        }
    }
}
