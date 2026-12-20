import Foundation

/// A contiguous slice of spectrum in MHz.
struct FrequencySpan: Sendable, Hashable, Codable {
    var lo: Double
    var hi: Double

    var width: Double { hi - lo }
    var center: Double { (lo + hi) / 2 }
}

/// Pure channel/frequency arithmetic for 2.4, 5 and 6 GHz. No CoreWLAN, no state.
enum ChannelMath {
    /// 5 GHz DFS range: channels 52–144 (5250–5730 MHz).
    static let dfsSpan = FrequencySpan(lo: 5250, hi: 5730)

    static let channels24 = Array(1...13)
    static let channels5: [Int] = Array(stride(from: 36, through: 64, by: 4))
        + Array(stride(from: 100, through: 144, by: 4))
        + Array(stride(from: 149, through: 177, by: 4))   // 169–177: U-NII-4 (US)
    static let channels6: [Int] = Array(stride(from: 1, through: 233, by: 4))

    /// Channels assumed legal when the region is unknown: the widely supported set
    /// (2.4 GHz 1–11, 5 GHz 36–165, all of 6 GHz). Channels 12–13 and 169–177 are only
    /// suggested when the region explicitly allows them.
    static func defaultAllowed(_ band: Band) -> Set<Int> {
        switch band {
        case .ghz2_4: Set(1...11)
        case .ghz5: Set(channels5.filter { $0 <= 165 })
        case .ghz6: Set(channels6)
        }
    }

    /// Center frequency (MHz) of a 20 MHz channel.
    static func centerFrequency(band: Band, channel: Int) -> Double {
        switch band {
        case .ghz2_4: channel == 14 ? 2484 : 2407 + 5 * Double(channel)
        case .ghz5: 5000 + 5 * Double(channel)
        case .ghz6: channel == 2 ? 5935 : 5950 + 5 * Double(channel)
        }
    }

    /// The full occupied span of a channel at its width.
    ///
    /// 5/6 GHz bonded channels are aligned blocks, so the primary channel plus the width
    /// identifies the block (e.g. ch 40 @ 80 MHz → 36–48). On 2.4 GHz, CoreWLAN does not report
    /// which side the 40 MHz secondary is on: assume above for ch 1–7 and below for ch 8–13.
    /// Unknown width is treated as 20 MHz.
    static func span(of channel: WiFiChannel) -> FrequencySpan {
        let mhz = Double(channel.width.effectiveMHz)
        let center = centerFrequency(band: channel.band, channel: channel.number)

        switch channel.band {
        case .ghz2_4:
            if mhz >= 40 {
                return channel.number <= 7
                    ? FrequencySpan(lo: center - 10, hi: center + 30)
                    : FrequencySpan(lo: center - 30, hi: center + 10)
            }
            return FrequencySpan(lo: center - 10, hi: center + 10)
        case .ghz5, .ghz6:
            guard mhz > 20 else { return FrequencySpan(lo: center - 10, hi: center + 10) }
            let base = blockBase(band: channel.band, channel: channel.number)
            let channelsPerBlock = Int(mhz) / 20
            let index = (channel.number - base) / 4
            let first = base + (index - index % channelsPerBlock) * 4
            let lo = centerFrequency(band: channel.band, channel: first) - 10
            return FrequencySpan(lo: lo, hi: lo + mhz)
        }
    }

    /// First channel of the bonding grid that `channel` belongs to.
    private static func blockBase(band: Band, channel: Int) -> Int {
        switch band {
        case .ghz6: 1
        default: channel >= 149 ? 149 : 36
        }
    }

    /// MHz shared by two spans (0 when they only touch or are apart).
    static func overlapMHz(_ a: FrequencySpan, _ b: FrequencySpan) -> Double {
        max(0, min(a.hi, b.hi) - max(a.lo, b.lo))
    }

    /// MHz of empty spectrum between two spans (0 when they touch or overlap).
    static func gapMHz(_ a: FrequencySpan, _ b: FrequencySpan) -> Double {
        max(0, max(a.lo, b.lo) - min(a.hi, b.hi))
    }

    static func isDFS(_ channel: WiFiChannel) -> Bool {
        channel.band == .ghz5 && overlapMHz(span(of: channel), dfsSpan) > 0
    }

    /// Whether any 20 MHz channel of `channel`'s block is in `weatherRadar` (10-minute radar check).
    static func touchesWeatherRadar(_ channel: WiFiChannel, weatherRadar: Set<Int>) -> Bool {
        channel.band == .ghz5 && !weatherRadar.isEmpty
            && channelNumbers(in: span(of: channel), band: .ghz5).contains(where: weatherRadar.contains)
    }

    /// Contiguous ranges of standard channels that are not in `allowed`, as spans (for shading).
    /// 2.4 GHz channels overlap, so there each one only claims the 5 MHz around its center (out to
    /// the band edge for the first and last); its full span would shade legal neighbors too.
    static func disallowedSpans(band: Band, allowed: Set<Int>?) -> [FrequencySpan] {
        guard let allowed else { return [] }
        var spans: [FrequencySpan] = []
        let valid = validChannels(band)
        // Bridges the 5 MHz hole between 144 and 149 on 5 GHz.
        let joinGap = band == .ghz2_4 ? 0.0 : 5.0
        for ch in valid where !allowed.contains(ch) {
            var s = span(of: WiFiChannel(band: band, number: ch, width: .mhz20))
            if band == .ghz2_4 {
                let center = s.center
                if ch != valid.first { s.lo = center - 2.5 }
                if ch != valid.last { s.hi = center + 2.5 }
            }
            if let last = spans.last, s.lo - last.hi <= joinGap {
                spans[spans.count - 1].hi = s.hi
            } else {
                spans.append(s)
            }
        }
        return spans
    }

    /// 20 MHz channel numbers inside a span, e.g. 149/40 → [149, 153].
    static func channelNumbers(in span: FrequencySpan, band: Band) -> [Int] {
        validChannels(band).filter {
            let c = centerFrequency(band: band, channel: $0)
            return c > span.lo && c < span.hi
        }
    }

    static func validChannels(_ band: Band) -> [Int] {
        switch band {
        case .ghz2_4: channels24
        case .ghz5: channels5
        case .ghz6: channels6
        }
    }

    /// Channel configurations worth recommending in a band, up to `maxWidth`.
    /// 2.4 GHz: 20 MHz only, on the non-overlapping plan(s): 1/6/11 everywhere, plus 1/5/9/13
    /// where channel 13 is legal (Europe, Japan, most of the world). 5/6 GHz: every complete bonded block.
    /// `allowed` limits candidates to channels legal in the current region (every 20 MHz channel
    /// of a bonded block must be allowed); nil allows every standard channel.
    static func candidates(band: Band, maxWidth: ChannelWidth, allowed: Set<Int>? = nil) -> [WiFiChannel] {
        if band == .ghz2_4 {
            let plan = (allowed?.contains(13) ?? false) ? [1, 5, 6, 9, 11, 13] : [1, 6, 11]
            return plan
                .filter { allowed?.contains($0) ?? true }
                .map { WiFiChannel(band: band, number: $0, width: .mhz20) }
        }
        let valid = validChannels(band).filter { allowed?.contains($0) ?? true }
        let validSet = Set(valid)
        var result: [WiFiChannel] = []
        for width in [ChannelWidth.mhz20, .mhz40, .mhz80, .mhz160] where width <= maxWidth {
            let perBlock = width.rawValue / 20
            for ch in valid {
                let block = (0..<perBlock).map { ch + 4 * $0 }
                // Only emit each block once, from its first channel, and only if it is complete.
                guard span(of: WiFiChannel(band: band, number: ch, width: width)).lo
                        == centerFrequency(band: band, channel: ch) - 10,
                      block.allSatisfy(validSet.contains)
                else { continue }
                result.append(WiFiChannel(band: band, number: ch, width: width))
            }
        }
        return result
    }

    /// Converts dBm to milliwatts.
    static func milliwatts(_ dBm: Double) -> Double { pow(10, dBm / 10) }

    /// Converts milliwatts to dBm.
    static func dBm(_ mw: Double) -> Double { 10 * log10(mw) }
}
