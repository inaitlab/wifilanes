import Foundation
@testable import WiFiLanes

enum Fixtures {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    static func net(_ ssid: String?, _ bssid: String?, _ band: Band, _ ch: Int, _ w: ChannelWidth, _ rssi: Int) -> ScannedNetwork {
        ScannedNetwork(ssid: ssid, bssid: bssid, channel: WiFiChannel(band: band, number: ch, width: w), rssi: rssi, noise: nil)
    }

    static func connection(_ band: Band, _ ch: Int, _ w: ChannelWidth, rssi: Int = -58, noise: Int = -92, bssid: String? = "aa:aa:aa:aa:aa:01") -> ConnectionInfo {
        ConnectionInfo(interfaceName: "en0", ssid: "Mine", bssid: bssid,
                       channel: WiFiChannel(band: band, number: ch, width: w),
                       rssi: rssi, noise: noise, txRate: 400, phyMode: .ax)
    }

    /// The sample environment, repeated `count` times one minute apart.
    static func sampleHistory(count: Int = 5) -> [ScanSnapshot] {
        (0..<count).map { MockScanner.sampleSnapshot(date: t0.addingTimeInterval(Double($0) * 60)) }
    }

    /// Sample environment with SSID/BSSID stripped, as macOS returns it without Location permission.
    static func redactedHistory(count: Int = 5) -> [ScanSnapshot] {
        sampleHistory(count: count).map { snap in
            var s = snap
            s.connection?.ssid = nil
            s.connection?.bssid = nil
            s.networks = s.networks.map { var n = $0; n.ssid = nil; n.bssid = nil; return n }
            return s
        }
    }

    static func snapshot(_ connection: ConnectionInfo?, _ networks: [ScannedNetwork], minute: Int = 0) -> ScanSnapshot {
        ScanSnapshot(date: t0.addingTimeInterval(Double(minute) * 60), connection: connection, networks: networks)
    }
}
