import Foundation

/// A network averaged across the scan history.
struct AggregatedNetwork: Sendable, Hashable, Identifiable {
    var id: String
    var ssid: String?
    var bssid: String?
    var channel: WiFiChannel
    var span: FrequencySpan
    /// Mean of linear power across all scans (0 mW for scans it was missing from), back in dBm.
    var averageRSSI: Double
    /// Strongest RSSI in the most recent scan it appeared in.
    var latestRSSI: Int
    var seenInScans: Int
    /// The network we're connected to, or another SSID from the same radio (guest network etc.).
    var isOwn: Bool
    var isHidden: Bool = false

    var name: String { ssid ?? (isOwn ? "Your network" : isHidden ? "Hidden network" : "Unnamed network") }
    var averageMilliwatts: Double { ChannelMath.milliwatts(averageRSSI) }
}

struct ChannelOption: Sendable, Hashable, Identifiable {
    var channel: WiFiChannel
    var span: FrequencySpan
    var interferenceMilliwatts: Double
    /// Interference + noise floor, in dBm.
    var interferenceDBm: Double
    /// Strongest first.
    var overlapping: [AggregatedNetwork]
    var nearestNeighbor: AggregatedNetwork?
    var isDFS: Bool
    /// Touches the weather-radar range (120–128) in a region that requires a 10-minute radar check.
    var isWeatherRadar: Bool = false
    var isCurrent: Bool
    var score: Int
    /// History scans in which at least one foreign network overlapped this span.
    var scansWithOverlap: Int

    var id: WiFiChannel { channel }
    var strongest: AggregatedNetwork? { overlapping.first }

    /// One-line summary for option cards.
    var summary: String {
        var parts = ["\(overlapping.count) overlapping"]
        if let s = strongest {
            parts.append("strongest \(ChannelScorer.format(dBm: s.averageRSSI))")
            if isDFS { parts.append(isWeatherRadar ? "DFS, 10-min radar check" : "DFS") }
        } else if isDFS {
            parts.append(isWeatherRadar ? "DFS, 10-min radar check" : "DFS, router must support it")
        } else if let n = nearestNeighbor {
            parts.append("nearest \(ChannelScorer.format(dBm: n.averageRSSI))")
        } else {
            parts.append("nothing nearby")
        }
        return parts.joined(separator: " · ")
    }

    /// Channel numbers covered, e.g. "149–153".
    var rangeLabel: String {
        let nums = ChannelMath.channelNumbers(in: span, band: channel.band)
        guard let first = nums.first, let last = nums.last, first != last else { return "\(channel.number)" }
        return "\(first)–\(last)"
    }
}

enum Health: Int, Sendable, Comparable {
    case good, fair, poor

    static func < (a: Health, b: Health) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .good: "Good"
        case .fair: "Fair"
        case .poor: "Poor"
        }
    }
}

struct HealthStatus: Sendable, Hashable {
    var level: Health
    var reason: String
    var label: String { "\(level.label) · \(reason)" }
}

struct Recommendation: Sendable, Hashable {
    var option: ChannelOption
    var shouldSwitch: Bool
    var headline: String
    /// Short reason for the popover.
    var reason: String
    /// Longer "Why x/y:" text for the advisor.
    var explanation: String
}

/// What the user's router can do, entered in Settings. Only the 20 MHz channel list and the
/// widest width are needed: which bonded channels exist follows from the 20 MHz list (a 40/80/160
/// block is offered only when every 20 MHz channel in it is), which is how routers build their menus.
struct RouterLimits: Sendable, Hashable {
    /// 20 MHz channels missing from the router's channel menu.
    var excludedChannels: Set<Int> = []
    /// Widest width the router offers; nil means "assume 80 MHz, or the current width if wider".
    /// Ignored on 2.4 GHz, where only 20 MHz is ever suggested.
    var maxWidth: ChannelWidth?
}

struct BandAnalysis: Sendable {
    var band: Band
    var scanCount: Int
    /// Channels legal in this region, or nil if unknown.
    var allowedChannels: Set<Int>? = nil
    /// Region name for labels ("Not allowed in Japan"), or nil for "your region".
    var regionName: String? = nil
    /// Channels the router doesn't offer (from Settings).
    var routerExcluded: Set<Int> = []
    /// Every network in the band, including our own.
    var networks: [AggregatedNetwork]
    /// Ranked best first. Includes the current channel if it's in this band.
    var options: [ChannelOption]
    var current: ChannelOption?
    var recommendation: Recommendation?
    /// Strongest foreign network overlapping the current channel.
    var strongestInterferer: AggregatedNetwork? { current?.strongest }
    /// Our router may have several networks (main, guest) on one radio: the strongest represents them.
    var ownNetwork: AggregatedNetwork? { networks.filter(\.isOwn).max { $0.averageRSSI < $1.averageRSSI } }
}

/// Pure scoring: scan history in, ranked channel options and plain-language text out.
enum ChannelScorer {
    static let noiseFloorDBm = -95.0
    /// Interference at or above this level costs the full `maxInterferencePenalty`.
    static let saturationDBm = -45.0
    static let maxInterferencePenalty = 70.0
    /// Points lost per halving below the widest width considered: 0, 1, 2, 3 halvings.
    static let widthPenalties = [0, 4, 10, 18]
    static let dfsPenalty = 8
    /// Extra penalty for weather-radar channels: the router waits 10 minutes before using them.
    static let weatherRadarPenalty = 4
    /// Partial (unaligned) overlap gets no CSMA coordination, so it counts double (+3 dB).
    static let partialOverlapFactor = 2.0
    /// The best option must beat the current channel by this many points to recommend a switch.
    static let switchThreshold = 10
    /// Without BSSIDs, the scan entry on our exact channel within this many dB of the
    /// connection's RSSI is assumed to be our own network.
    static let ownMatchToleranceDB = 8

    // MARK: Aggregation

    static func aggregate(history: [ScanSnapshot], connection: ConnectionInfo?) -> [AggregatedNetwork] {
        guard !history.isEmpty else { return [] }
        let n = Double(history.count)

        struct Accumulator {
            var latest: ScannedNetwork
            var totalMW = 0.0
            var seen = 0
        }
        var acc: [String: Accumulator] = [:]
        var order: [String] = []

        for snapshot in history.sorted(by: { $0.date < $1.date }) {
            for (key, net) in keyed(withoutRepeats(snapshot.networks)) {
                if acc[key] == nil { acc[key] = Accumulator(latest: net); order.append(key) }
                acc[key]!.latest = net
                acc[key]!.totalMW += ChannelMath.milliwatts(Double(net.rssi))
                acc[key]!.seen += 1
            }
        }

        var result = order.map { key -> AggregatedNetwork in
            let a = acc[key]!
            return AggregatedNetwork(
                id: key,
                ssid: a.latest.ssid,
                bssid: a.latest.bssid,
                channel: a.latest.channel,
                span: ChannelMath.span(of: a.latest.channel),
                averageRSSI: ChannelMath.dBm(a.totalMW / n),
                latestRSSI: a.latest.rssi,
                seenInScans: a.seen,
                isOwn: false,
                isHidden: a.latest.isHidden
            )
        }
        markOwn(&result, connection: connection)
        return result
    }

    /// macOS can list one access point more than once in a scan. Keep its strongest entry, so its
    /// power isn't counted twice.
    static func withoutRepeats(_ networks: [ScannedNetwork]) -> [ScannedNetwork] {
        var index: [String: Int] = [:]
        var result: [ScannedNetwork] = []
        for n in networks {
            if let b = n.bssid, let i = index[b] {
                if n.rssi > result[i].rssi { result[i] = n }
                continue
            }
            if let b = n.bssid { index[b] = result.count }
            result.append(n)
        }
        return result
    }

    /// Stable identity across scans: the BSSID, or (when redacted) band/channel/width plus an
    /// ordinal by signal strength so several redacted networks on one channel stay distinct.
    static func keyed(_ networks: [ScannedNetwork]) -> [(String, ScannedNetwork)] {
        var ordinals: [String: Int] = [:]
        return networks.sorted { $0.rssi > $1.rssi }.map { net in
            if let bssid = net.bssid { return (bssid, net) }
            let base = "\(net.channel.band.rawValue)-\(net.channel.number)-\(net.channel.width.rawValue)"
            let i = ordinals[base, default: 0]
            ordinals[base] = i + 1
            return ("\(base)#\(i)", net)
        }
    }

    private static func markOwn(_ networks: inout [AggregatedNetwork], connection: ConnectionInfo?) {
        guard let c = connection else { return }
        if let mine = c.bssid {
            let myRadio = radioKey(bssid: mine, channel: c.channel)
            for i in networks.indices {
                guard let b = networks[i].bssid else { continue }
                if b == mine || radioKey(bssid: b, channel: networks[i].channel) == myRadio { networks[i].isOwn = true }
            }
        }
        // No BSSIDs to compare (redacted): take the entry on our exact channel whose signal is
        // closest to the connection's. An entry whose BSSID is known to differ from ours is a
        // neighbor, even if our own AP is missing from the scan list.
        if !networks.contains(where: \.isOwn) {
            let match = networks.indices
                .filter { networks[$0].channel == c.channel && (c.bssid == nil || networks[$0].bssid == nil) }
                .min { abs(networks[$0].latestRSSI - c.rssi) < abs(networks[$1].latestRSSI - c.rssi) }
            if let i = match, abs(networks[i].latestRSSI - c.rssi) <= ownMatchToleranceDB {
                networks[i].isOwn = true
            }
        }
        for i in networks.indices where networks[i].isOwn && networks[i].ssid == nil {
            networks[i].ssid = c.ssid
        }
    }

    /// Scans from before and after Location was granted identify networks differently (by
    /// channel vs by BSSID), so averaging across both would count every network twice. Keep only
    /// scans in the same state as the latest one.
    static func consistentHistory(_ history: [ScanSnapshot]) -> [ScanSnapshot] {
        guard let state = history.max(by: { $0.date < $1.date })?.hasBSSIDs else { return history }
        return history.filter { $0.hasBSSIDs == nil || $0.hasBSSIDs == state }
    }

    // MARK: Scoring

    /// - Parameter region: rules to apply. nil means "whatever the latest scan reports" (the
    ///   Mac's own channel list), which is the Automatic setting.
    static func analyze(history: [ScanSnapshot], band: Band, router: RouterLimits = RouterLimits(),
                        region: ResolvedRegion? = nil) -> BandAnalysis {
        let history = consistentHistory(history)
        let latest = history.max(by: { $0.date < $1.date })
        let region = region ?? ResolvedRegion.resolve(.automatic, latest: latest)
        let connection = latest?.connection
        let all = aggregate(history: history, connection: connection)
        let networks = all.filter { $0.channel.band == band }
        let currentChannel = connection.map(\.channel).flatMap { $0.band == band ? $0 : nil }

        // 2.4 GHz only has 20 MHz candidates, so 20 MHz is full width there, not a compromise.
        let maxWidth = band == .ghz2_4 ? .mhz20 : router.maxWidth ?? max(.mhz80, currentChannel?.width ?? .mhz20)
        let regionAllowed = region.allowed?[band]
        let usable = (regionAllowed ?? ChannelMath.defaultAllowed(band)).subtracting(router.excludedChannels)
        var channels = ChannelMath.candidates(band: band, maxWidth: maxWidth, allowed: usable)
        if let cur = currentChannel, !channels.contains(cur) {
            // Candidates name a block by its first channel. With another primary (40/80 for 36–48)
            // the same block is already listed: replace it, so it isn't its own alternative.
            let span = ChannelMath.span(of: cur)
            channels.removeAll { ChannelMath.span(of: $0) == span }
            channels.append(cur)
        }

        let ownKeys = Set(all.filter(\.isOwn).map(\.id))
        let historyKeyed = history.map { keyed($0.networks).filter { !ownKeys.contains($0.0) } }

        let foreign = foreignRadios(networks, band: band)
        var options = channels.map { ch in
            score(channel: ch, networks: networks, maxWidth: maxWidth,
                  isCurrent: ch == currentChannel, history: historyKeyed,
                  weatherRadar: region.weatherRadarChannels, foreign: foreign)
        }
        options.sort(by: rank)

        let current = options.first(where: \.isCurrent)
        let recommendation = options.first.map {
            recommend(best: $0, current: current, options: options, connection: connection, scanCount: history.count)
        }

        return BandAnalysis(band: band, scanCount: history.count, allowedChannels: regionAllowed,
                            regionName: region.shortName, routerExcluded: router.excludedChannels, networks: networks,
                            options: options, current: current, recommendation: recommendation)
    }

    /// Ranking: score, then non-DFS, then wider, then lower channel.
    static func rank(_ a: ChannelOption, _ b: ChannelOption) -> Bool {
        if a.score != b.score { return a.score > b.score }
        if a.isDFS != b.isDFS { return !a.isDFS }
        if a.channel.width != b.channel.width { return a.channel.width > b.channel.width }
        return a.channel.number < b.channel.number
    }

    /// Radio identity: the BSSID's middle four octets plus band and channel, so a router's
    /// guest/IoT SSIDs (which share one radio and its airtime) count once. Routers derive those
    /// BSSIDs by changing the last octet, or the first one (the "locally administered" bit and its
    /// neighbors). Two routers matching on the other four and on the channel is very unlikely.
    static func radioKey(bssid: String, channel: WiFiChannel) -> String {
        bssid.split(separator: ":").dropFirst().prefix(4).joined(separator: ":") + "/\(channel.band.rawValue)/\(channel.number)"
    }

    /// nil when the BSSID is redacted.
    static func radioKey(_ n: AggregatedNetwork) -> String? {
        n.bssid.map { radioKey(bssid: $0, channel: n.channel) }
    }

    /// Foreign networks in `band`, one per radio (the strongest SSID of each).
    static func foreignRadios(_ networks: [AggregatedNetwork], band: Band) -> [AggregatedNetwork] {
        var best: [String: AggregatedNetwork] = [:]
        var result: [AggregatedNetwork] = []
        for n in networks where !n.isOwn && n.channel.band == band {
            guard let key = radioKey(n) else { result.append(n); continue }
            if let cur = best[key], cur.averageRSSI >= n.averageRSSI { continue }
            best[key] = n
        }
        return result + best.values.sorted { $0.id < $1.id }
    }

    static func score(channel: WiFiChannel, networks: [AggregatedNetwork], maxWidth: ChannelWidth,
                      isCurrent: Bool, history: [[(String, ScannedNetwork)]] = [],
                      weatherRadar: Set<Int> = [], foreign precomputed: [AggregatedNetwork]? = nil) -> ChannelOption {
        let span = ChannelMath.span(of: channel)
        let foreign = precomputed ?? foreignRadios(networks, band: channel.band)

        var mw = 0.0
        var overlapping: [AggregatedNetwork] = []
        for net in foreign {
            let w = weight(network: net.span, candidate: span)
            guard w > 0 else { continue }
            mw += w * net.averageMilliwatts
            overlapping.append(net)
        }
        overlapping.sort { $0.averageRSSI > $1.averageRSSI }

        let nearest = foreign
            .filter { ChannelMath.overlapMHz($0.span, span) == 0 }
            .min { a, b in
                let ga = ChannelMath.gapMHz(a.span, span), gb = ChannelMath.gapMHz(b.span, span)
                return ga != gb ? ga < gb : a.averageRSSI > b.averageRSSI
            }

        let iDBm = ChannelMath.dBm(mw + ChannelMath.milliwatts(noiseFloorDBm))
        let isDFS = ChannelMath.isDFS(channel)
        let isWeatherRadar = ChannelMath.touchesWeatherRadar(channel, weatherRadar: weatherRadar)

        let interferencePenalty = maxInterferencePenalty
            * min(max((iDBm - noiseFloorDBm) / (saturationDBm - noiseFloorDBm), 0), 1)
        let halvings = max(0, Int(log2(Double(maxWidth.effectiveMHz) / Double(channel.width.effectiveMHz)).rounded()))
        let widthPenalty = widthPenalties[min(halvings, widthPenalties.count - 1)]
        let raw = 100 - interferencePenalty - Double(widthPenalty) - Double(isDFS ? dfsPenalty : 0)
            - Double(isWeatherRadar ? weatherRadarPenalty : 0)

        let scansWithOverlap = history.filter { scan in
            scan.contains { ChannelMath.overlapMHz(ChannelMath.span(of: $0.1.channel), span) > 0 && $0.1.channel.band == channel.band }
        }.count

        return ChannelOption(
            channel: channel, span: span,
            interferenceMilliwatts: mw, interferenceDBm: iDBm,
            overlapping: overlapping, nearestNeighbor: nearest,
            isDFS: isDFS, isWeatherRadar: isWeatherRadar, isCurrent: isCurrent,
            score: Int(min(max(raw, 0), 100).rounded()),
            scansWithOverlap: scansWithOverlap
        )
    }

    /// Fraction of a network's energy that lands in the candidate span, doubled for partial overlap.
    static func weight(network: FrequencySpan, candidate: FrequencySpan) -> Double {
        let overlap = ChannelMath.overlapMHz(network, candidate)
        guard overlap > 0 else { return 0 }
        let partial = overlap < min(network.width, candidate.width)
        return overlap / network.width * (partial ? partialOverlapFactor : 1)
    }

    // MARK: Health

    static func health(current: ChannelOption?, snr: Int?) -> HealthStatus {
        let interference: Health = switch current?.score ?? 100 {
        case 70...: .good
        case 35..<70: .fair
        default: .poor
        }
        let signal: Health = switch snr ?? 99 {
        case 25...: .good
        case 15..<25: .fair
        default: .poor
        }
        let level = max(interference, signal)
        let reason: String
        if level == .good {
            reason = "clear"
        } else if interference >= signal {
            reason = "congested"
        } else {
            reason = "weak signal"
        }
        return HealthStatus(level: level, reason: reason)
    }

    // MARK: Text

    static func format(dBm: Double) -> String { format(dBm: Int(dBm.rounded())) }
    static func format(dBm: Int) -> String { dBm < 0 ? "−\(-dBm) dBm" : "\(dBm) dBm" }

    static func recommend(best: ChannelOption, current: ChannelOption?, options: [ChannelOption],
                          connection: ConnectionInfo?, scanCount: Int) -> Recommendation {
        let shouldSwitch = current.map { best.channel != $0.channel && best.score - $0.score >= switchThreshold } ?? true
        let target = shouldSwitch ? best : current!
        let ch = target.channel

        let verb = current == nil ? "Use" : shouldSwitch ? "Switch to" : "Stay on"
        let headline = "\(verb) channel \(ch.number) at \(ch.width.label)"

        var reason: [String] = []
        if !shouldSwitch {
            let alt = options.first { !$0.isCurrent }
            if let alt {
                reason.append("No other channel is meaningfully cleaner: the best alternative, \(alt.channel.shortLabel), scores \(alt.score) vs your \(target.score).")
            } else {
                reason.append("Your channel scores \(target.score) and there is nothing better to compare against.")
            }
        } else {
            reason.append(occupancySentence(target))
            if let tradeOff = widthTradeOff(target, current: current, options: options) {
                reason.append(tradeOff)
            }
            if target.isDFS {
                reason.append("It's a DFS channel: not every router supports it, and radar checks can cause brief drops.")
            }
            if target.isWeatherRadar {
                reason.append("It's in the weather-radar range, so the router listens for 10 minutes before using it.")
            }
        }

        var why: [String] = []
        if shouldSwitch, let cur = current {
            why.append(currentProblemSentence(cur, connection: connection))
            let clean = target.scansWithOverlap == 0
                ? (scanCount == 1 ? "is empty in the latest scan" : "is empty in all \(scanCount) recent scans")
                : "had overlap in \(target.scansWithOverlap) of \(scanCount) recent scans (strongest \(target.strongest.map { format(dBm: $0.averageRSSI) } ?? "–"))"
            why.append("Channel \(ch.number) at \(ch.width.label) \(clean), scoring \(target.score) vs \(cur.score) today.")
        } else if shouldSwitch {
            why.append(occupancySentence(target))
        } else {
            why.append(contentsOf: reason)
        }
        if shouldSwitch, let tradeOff = widthTradeOff(target, current: current, options: options) {
            why.append(tradeOff)
        }
        if shouldSwitch, target.isDFS {
            why.append("DFS channels need router support, and a radar detection forces a brief channel change.")
        }
        if shouldSwitch, target.isWeatherRadar {
            why.append("Weather-radar channels (120–128) need a 10-minute radar check before the router can use them.")
        }

        return Recommendation(option: target, shouldSwitch: shouldSwitch, headline: headline,
                              reason: reason.joined(separator: " "), explanation: why.joined(separator: " "))
    }

    private static func occupancySentence(_ o: ChannelOption) -> String {
        switch o.overlapping.count {
        case 0:
            "No neighbors overlap \(o.rangeLabel)."
        case 1:
            "Only \(o.overlapping[0].name) overlaps \(o.rangeLabel), at \(format(dBm: o.overlapping[0].averageRSSI))."
        default:
            "\(o.overlapping.count) neighbors overlap \(o.rangeLabel), the strongest at \(format(dBm: o.strongest!.averageRSSI))."
        }
    }

    private static func currentProblemSentence(_ cur: ChannelOption, connection: ConnectionInfo?) -> String {
        let width = cur.channel.width.label
        let dfsNote = cur.isDFS ? ", but it's a DFS channel, so radar checks can cause brief drops" : ""
        guard let s = cur.strongest else {
            return "Your \(width) channel has no overlapping neighbors\(dfsNote.isEmpty ? ", but it scores lower than the alternatives" : dfsNote)."
        }
        // A neighbor more than 10 dB under our own router barely matters; say what does.
        if let mine = connection?.rssi, Int(s.averageRSSI.rounded()) < mine - 10 {
            return "Your \(width) channel is fairly clean (strongest neighbor \(format(dBm: s.averageRSSI)))\(dfsNote.isEmpty ? ", but another channel is cleaner still" : dfsNote)."
        }
        let others = cur.overlapping.count - 1
        let extra = others > 0 ? " and \(others) other network\(others == 1 ? "" : "s")" : ""
        guard let mine = connection?.rssi else {
            return "Your \(width) channel shares airtime with \(s.name) at \(format(dBm: s.averageRSSI))\(extra)."
        }
        let diff = Int(s.averageRSSI.rounded()) - mine
        let comparison = diff > 0 ? "\(diff) dB louder than"
            : diff == 0 ? "as loud as"
            : "\(-diff) dB quieter than"
        return "Your \(width) channel shares airtime with a neighbor \(comparison) your own router\(extra)."
    }

    /// If a wider option covers the target's block, say what the extra width would cost in
    /// interference, worded for whether the switch narrows the current width or not.
    private static func widthTradeOff(_ target: ChannelOption, current: ChannelOption?, options: [ChannelOption]) -> String? {
        let wider = options
            .filter { $0.channel.width > target.channel.width
                && $0.span.lo <= target.span.lo && $0.span.hi >= target.span.hi }
            .min { $0.channel.width < $1.channel.width }
        guard let wider, wider.interferenceDBm - target.interferenceDBm >= 3 else { return nil }

        let added = wider.overlapping.first { w in !target.overlapping.contains { $0.id == w.id } }
        let at = added.map { " (\($0.name) at \(format(dBm: $0.averageRSSI)))" } ?? ""
        let cost = "\(wider.channel.width.label) would pick up interference\(at)."

        let targetMHz = target.channel.width.effectiveMHz
        guard let currentMHz = current?.channel.width.effectiveMHz, currentMHz > targetMHz else {
            return "\(target.channel.width.label) is the cleaner choice here: \(cost)"
        }
        let narrowing = switch currentMHz / targetMHz {
        case 2: "Halving the width"
        case 4: "Going to a quarter of the width"
        default: "Narrowing to \(target.channel.width.label)"
        }
        return "\(narrowing) trades some peak speed for a cleaner channel: \(cost)"
    }
}
