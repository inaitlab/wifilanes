import Foundation

/// Fixed sample environment for previews, tests and `--mock` launches.
struct MockScanner: WiFiScanning {
    var snapshot: ScanSnapshot = MockScanner.sampleSnapshot()

    func scan() async throws -> ScanSnapshot {
        var s = snapshot
        s.date = .now
        return s
    }

    static let myBSSID = "a4:2b:b0:1c:7e:90"

    static func sampleSnapshot(date: Date = .now) -> ScanSnapshot {
        func net(_ ssid: String, _ bssid: String, _ ch: Int, _ w: ChannelWidth, _ rssi: Int) -> ScannedNetwork {
            ScannedNetwork(ssid: ssid, bssid: bssid, channel: WiFiChannel(band: .ghz5, number: ch, width: w), rssi: rssi, noise: -92)
        }
        return ScanSnapshot(
            date: date,
            connection: ConnectionInfo(
                interfaceName: "en0",
                ssid: "HomeNet-5G",
                bssid: myBSSID,
                channel: WiFiChannel(band: .ghz5, number: 36, width: .mhz80),
                rssi: -58,
                noise: -92,
                txRate: 866,
                phyMode: .ax
            ),
            networks: [
                net("HomeNet-5G", myBSSID, 36, .mhz80, -58),
                net("Aterm-8F21", "10:66:82:8f:21:04", 40, .mhz80, -52),
                net("Buffalo-G-7A3C", "84:af:ec:7a:3c:11", 44, .mhz40, -63),
                net("elecom-5g-2b", "bc:5c:4c:2b:90:12", 36, .mhz20, -70),
                net("SoftBank-Air", "f8:b7:97:40:aa:31", 52, .mhz80, -75),
                net("TP-Link_5G_E1", "50:c7:bf:e1:02:77", 100, .mhz80, -82),
                net("au-home-5G", "00:3a:9d:11:57:c3", 157, .mhz20, -84),
                net("NURO-Wireless", "e0:1c:fc:65:4e:08", 165, .mhz20, -80),
            ]
        )
    }
}

/// Deterministic crowded environment for stress and UX checks (`--mock-dense=100`).
/// Roughly an apartment block: half the networks on 2.4 GHz (mostly 1/6/11), 40 % on 5 GHz at
/// mixed widths, 10 % on 6 GHz; signals skewed weak; per-scan jitter and 10 % dropouts so the
/// averaging is exercised; some radios carry a second SSID.
struct DenseMockScanner: WiFiScanning {
    var count: Int
    var seed: UInt64 = 42

    func scan() async throws -> ScanSnapshot {
        Self.snapshot(count: count, seed: seed, scan: Int(Date.now.timeIntervalSince1970 / 30))
    }

    /// SplitMix64: tiny, deterministic, good enough for fixtures.
    struct RNG: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    static let myBSSID = "02:00:00:00:00:00"

    /// The fixed population (same networks every scan).
    static func population(count: Int, seed: UInt64) -> [ScannedNetwork] {
        var rng = RNG(state: seed)
        let brands = ["Aterm", "Buffalo", "TP-Link", "elecom", "NETGEAR", "ASUS", "Linksys", "HUAWEI", "SoftBank", "au-home", "docomo", "Vodafone", "FRITZ!Box", "Livebox", "DIRECT"]
        var result: [ScannedNetwork] = []
        var i = 0
        while result.count < count {
            i += 1
            let roll = Double.random(in: 0..<1, using: &rng)
            let channel: WiFiChannel
            if roll < 0.5 {
                let ch = Double.random(in: 0..<1, using: &rng) < 0.75 ? [1, 6, 11].randomElement(using: &rng)! : Int.random(in: 1...13, using: &rng)
                channel = WiFiChannel(band: .ghz2_4, number: ch, width: Double.random(in: 0..<1, using: &rng) < 0.2 ? .mhz40 : .mhz20)
            } else if roll < 0.9 {
                let ch = ChannelMath.channels5.filter { $0 <= 165 }.randomElement(using: &rng)!
                let w: ChannelWidth = [.mhz20, .mhz40, .mhz80, .mhz80, .mhz80, .mhz160].randomElement(using: &rng)!
                channel = WiFiChannel(band: .ghz5, number: ch, width: ch >= 149 && w == .mhz160 ? .mhz80 : w)
            } else {
                channel = WiFiChannel(band: .ghz6, number: ChannelMath.channels6.randomElement(using: &rng)!,
                                      width: [.mhz80, .mhz160].randomElement(using: &rng)!)
            }
            // Skewed weak: most neighbors are far away.
            let rssi = -92 + Int(pow(Double.random(in: 0..<1, using: &rng), 2.2) * 47)
            let bssid = String(format: "%02x:%02x:%02x:%02x:%02x:10", 0x10 + i % 200, (i * 7) % 256, (i * 13) % 256, i % 256, (i / 256) % 256)
            let ssid = "\(brands.randomElement(using: &rng)!)-\(String(i, radix: 16).uppercased())"
            result.append(ScannedNetwork(ssid: ssid, bssid: bssid, channel: channel, rssi: rssi, noise: -92))
            // 15 %: a guest SSID on the same radio.
            if result.count < count, Double.random(in: 0..<1, using: &rng) < 0.15 {
                result.append(ScannedNetwork(ssid: ssid + "-guest", bssid: String(bssid.dropLast(2)) + "11",
                                             channel: channel, rssi: rssi - 1, noise: -92))
            }
        }
        return result
    }

    /// One scan: the population with ±3 dB jitter and ~10 % of networks missing.
    static func snapshot(count: Int, seed: UInt64 = 42, scan: Int, date: Date = .now,
                         connection channel: WiFiChannel = WiFiChannel(band: .ghz5, number: 36, width: .mhz80)) -> ScanSnapshot {
        var rng = RNG(state: seed &+ UInt64(truncatingIfNeeded: scan) &* 7919)
        let nets = population(count: count, seed: seed).compactMap { n -> ScannedNetwork? in
            guard Double.random(in: 0..<1, using: &rng) >= 0.1 else { return nil }
            var n = n
            n.rssi += Int.random(in: -3...3, using: &rng)
            return n
        }
        let mine = ScannedNetwork(ssid: "HomeNet", bssid: myBSSID, channel: channel, rssi: -55, noise: -92)
        return ScanSnapshot(
            date: date,
            connection: ConnectionInfo(interfaceName: "en0", ssid: "HomeNet", bssid: myBSSID, channel: channel,
                                       rssi: -55, noise: -92, txRate: 864, phyMode: .ax),
            networks: [mine] + nets,
            allowedChannels: Regions.japan.channels,
            countryCode: "JP"
        )
    }
}
