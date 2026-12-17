import Foundation

enum Band: String, CaseIterable, Sendable, Hashable, Codable {
    case ghz2_4, ghz5, ghz6

    var label: String {
        switch self {
        case .ghz2_4: "2.4 GHz"
        case .ghz5: "5 GHz"
        case .ghz6: "6 GHz"
        }
    }
}

/// Channel width as reported by the radio. `unknown` is treated as 20 MHz by `ChannelMath`.
enum ChannelWidth: Int, CaseIterable, Sendable, Hashable, Comparable, Codable {
    case unknown = 0
    case mhz20 = 20
    case mhz40 = 40
    case mhz80 = 80
    case mhz160 = 160

    /// Width used for spectrum math. Unknown counts as the narrowest (most conservative) width.
    var effectiveMHz: Int { self == .unknown ? 20 : rawValue }

    var label: String { self == .unknown ? "? MHz" : "\(rawValue) MHz" }

    static func < (lhs: ChannelWidth, rhs: ChannelWidth) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// A channel the radio is (or could be) operating on: primary 20 MHz channel + bonded width.
struct WiFiChannel: Sendable, Hashable, Codable {
    var band: Band
    var number: Int
    var width: ChannelWidth

    var label: String { "\(number) · \(width.label)" }
    /// Compact form used in chart labels, e.g. "149/40".
    var shortLabel: String { "\(number)/\(width.effectiveMHz)" }
}

/// One BSS seen in a scan. Everything here is plain data so it can cross actors and be used in tests.
struct ScannedNetwork: Sendable, Hashable, Codable {
    /// nil when macOS redacts it (no Location permission).
    var ssid: String?
    /// nil when macOS redacts it (no Location permission).
    var bssid: String?
    var channel: WiFiChannel
    var rssi: Int
    var noise: Int?
    /// The AP doesn't broadcast its name (empty SSID in the beacon). Distinct from `ssid == nil`
    /// with no BSSID, which is macOS redacting names because Location access is off.
    var isHidden: Bool = false

    var displayName: String { ssid ?? (isHidden ? "Hidden network" : "Unnamed network") }

    /// CoreWLAN gives hidden networks an empty (or NUL-padded) SSID rather than nil.
    static func normalizedSSID(_ raw: String?) -> (ssid: String?, hidden: Bool) {
        guard let raw else { return (nil, false) }
        let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespaces))
        return trimmed.isEmpty ? (nil, true) : (raw, false)
    }
}

struct ConnectionInfo: Sendable, Hashable, Codable {
    var interfaceName: String
    var ssid: String?
    var bssid: String?
    var channel: WiFiChannel
    var rssi: Int
    /// nil when the driver doesn't report noise (CoreWLAN returns 0).
    var noise: Int?
    /// Mbps
    var txRate: Double
    var phyMode: PHYMode

    var snr: Int? { noise.map { rssi - $0 } }
}

enum PHYMode: String, Sendable, Hashable, Codable {
    case a, b, g, n, ac, ax, be, unknown

    var label: String {
        switch self {
        case .be: "Wi-Fi 7 · 802.11be"
        case .ax: "Wi-Fi 6 · 802.11ax"
        case .ac: "Wi-Fi 5 · 802.11ac"
        case .n: "Wi-Fi 4 · 802.11n"
        case .a, .b, .g: "802.11\(rawValue)"
        case .unknown: "Unknown PHY"
        }
    }
}

struct ScanSnapshot: Sendable, Hashable, Codable {
    var date: Date
    /// nil when Wi-Fi is off or not associated.
    var connection: ConnectionInfo?
    var networks: [ScannedNetwork]
    /// 20 MHz channels the Mac may use in its current regulatory region, per band.
    /// nil when unknown (fixtures, older data); then every standard channel is assumed legal.
    var allowedChannels: [Band: Set<Int>]? = nil
    /// ISO country code the radio is operating under (802.11d), e.g. "JP". nil when unknown.
    var countryCode: String? = nil

    /// Whether macOS included BSSIDs (Location permission granted). nil for an empty scan.
    var hasBSSIDs: Bool? { networks.isEmpty ? nil : networks.contains { $0.bssid != nil } }
}
