import Foundation

/// Built-in Wi-Fi channel rules for common regulatory regions. Used when the user picks a region
/// in Settings, or in Automatic mode when the Mac doesn't report its own channel list.
///
/// These are the usual licence-exempt indoor rules, simplified to "which 20 MHz channels may an
/// access point use". Power limits, indoor/outdoor and per-country exceptions aren't modeled.
struct RegulatoryRegion: Sendable, Hashable, Identifiable {
    var id: String
    var name: String
    /// ISO 3166 country codes this region covers, for matching the Mac's reported country.
    var countryCodes: Set<String>
    /// 20 MHz channels an access point may use, per band. A band missing here is not allowed.
    var channels: [Band: Set<Int>]
    /// 5 GHz channels in the weather-radar range (5600–5650 MHz), where the router must listen
    /// for 10 minutes before using the channel instead of 1 minute.
    var weatherRadarChannels: Set<Int> = []
    /// Shown under the picker in Settings.
    var note: String?

    func allowed(_ band: Band) -> Set<Int> { channels[band] ?? [] }
}

/// What the user chose in Settings: follow the Mac, or a fixed region.
enum RegionChoice: Sendable, Hashable {
    case automatic
    case fixed(RegulatoryRegion)

    var id: String {
        switch self {
        case .automatic: Regions.automaticID
        case .fixed(let r): r.id
        }
    }
}

enum Regions {
    static let automaticID = "auto"

    private static func r(_ ranges: ClosedRange<Int>..., step: Int = 4) -> Set<Int> {
        Set(ranges.flatMap { Array(stride(from: $0.lowerBound, through: $0.upperBound, by: step)) })
    }

    private static let weatherRadar: Set<Int> = [120, 124, 128]

    static let unitedStates = RegulatoryRegion(
        id: "US", name: "United States / Canada",
        countryCodes: ["US", "CA", "PR", "GU", "VI", "AS", "MP"],
        channels: [.ghz2_4: r(1...11, step: 1), .ghz5: r(36...64, 100...144, 149...165), .ghz6: r(1...233)],
        note: "Channels 169–177 (U-NII-4) are legal in the US but few routers and devices support them yet. Automatic mode includes them if your Mac does."
    )

    static let europe = RegulatoryRegion(
        id: "EU", name: "Europe (EU / EEA / Switzerland)",
        countryCodes: ["AT", "BE", "BG", "HR", "CY", "CZ", "DK", "EE", "FI", "FR", "DE", "GR", "HU", "IE", "IT",
                       "LV", "LT", "LU", "MT", "NL", "PL", "PT", "RO", "SK", "SI", "ES", "SE",
                       "IS", "LI", "NO", "CH"],
        channels: [.ghz2_4: r(1...13, step: 1), .ghz5: r(36...64, 100...140), .ghz6: r(1...93)],
        weatherRadarChannels: weatherRadar,
        note: "5 GHz stops at 140; 6 GHz is the lower band only (1–93)."
    )

    static let unitedKingdom = RegulatoryRegion(
        id: "GB", name: "United Kingdom",
        countryCodes: ["GB", "UK"],
        channels: [.ghz2_4: r(1...13, step: 1), .ghz5: r(36...64, 100...140, 149...165), .ghz6: r(1...93)],
        weatherRadarChannels: weatherRadar,
        note: "149–165 are allowed indoors at low power; check that your router offers them."
    )

    static let japan = RegulatoryRegion(
        id: "JP", name: "Japan",
        countryCodes: ["JP"],
        channels: [.ghz2_4: r(1...13, step: 1), .ghz5: r(36...64, 100...144), .ghz6: r(1...93)],
        note: "5 GHz is W52/W53/W56 (36–144), with no 149–165. Channel 14 is 802.11b only and not suggested."
    )

    static let china = RegulatoryRegion(
        id: "CN", name: "China",
        countryCodes: ["CN"],
        channels: [.ghz2_4: r(1...13, step: 1), .ghz5: r(36...64, 149...165)],
        note: "No 100–144 and no 6 GHz."
    )

    static let australia = RegulatoryRegion(
        id: "AU", name: "Australia / New Zealand",
        countryCodes: ["AU", "NZ"],
        channels: [.ghz2_4: r(1...13, step: 1), .ghz5: r(36...64, 100...116, 132...144, 149...165), .ghz6: r(1...93)],
        note: "120–128 are reserved for weather radar."
    )

    static let india = RegulatoryRegion(
        id: "IN", name: "India",
        countryCodes: ["IN"],
        channels: [.ghz2_4: r(1...13, step: 1), .ghz5: r(36...64, 100...140, 149...165)],
        note: "6 GHz is not modeled for India."
    )

    /// No restrictions: every standard channel in every band. Useful for planning.
    static let unrestricted = RegulatoryRegion(
        id: "ALL", name: "All channels (no restrictions)",
        countryCodes: [],
        channels: [.ghz2_4: Set(ChannelMath.channels24), .ghz5: Set(ChannelMath.channels5), .ghz6: Set(ChannelMath.channels6)],
        note: "Shows every standard channel. Use it for planning only."
    )

    static let all: [RegulatoryRegion] = [unitedStates, europe, unitedKingdom, japan, china, australia, india, unrestricted]

    static func region(id: String) -> RegulatoryRegion? { all.first { $0.id == id } }

    static func region(countryCode: String?) -> RegulatoryRegion? {
        guard let code = countryCode?.uppercased(), !code.isEmpty else { return nil }
        return all.first { $0.countryCodes.contains(code) }
    }

    static func choice(id: String) -> RegionChoice {
        region(id: id).map(RegionChoice.fixed) ?? .automatic
    }

    /// Localized country name for an ISO code, e.g. "JP" → "Japan".
    static func countryName(_ code: String?) -> String? {
        guard let code, !code.isEmpty else { return nil }
        return Locale.current.localizedString(forRegionCode: code.uppercased()) ?? code.uppercased()
    }
}

/// The region rules actually applied to one analysis.
struct ResolvedRegion: Sendable, Hashable {
    /// Channels allowed per band; nil for a band means "unknown, assume every standard channel".
    var allowed: [Band: Set<Int>]?
    var weatherRadarChannels: Set<Int>
    /// e.g. "Japan" or "Japan (from your Mac)". nil when nothing is known.
    var displayName: String?
    /// Short form for chart labels, e.g. "Japan". nil when unknown ("your region").
    var shortName: String?

    static let unknown = ResolvedRegion(allowed: nil, weatherRadarChannels: [], displayName: nil, shortName: nil)

    /// Resolves a choice against the latest scan.
    /// - Fixed region: its table, whatever the Mac says.
    /// - Automatic: the Mac's own channel list (it reflects the region the radio is in), named
    ///   after the Mac's country code; falling back to the table for that country.
    static func resolve(_ choice: RegionChoice, latest: ScanSnapshot?) -> ResolvedRegion {
        switch choice {
        case .fixed(let region):
            // A band missing from a fixed region's table is not allowed at all (not "unknown").
            let allowed = Dictionary(uniqueKeysWithValues: Band.allCases.map { ($0, region.allowed($0)) })
            return ResolvedRegion(allowed: allowed, weatherRadarChannels: region.weatherRadarChannels,
                                  displayName: region.name, shortName: region.name)
        case .automatic:
            let code = latest?.countryCode
            let table = Regions.region(countryCode: code)
            let country = Regions.countryName(code)
            if let fromMac = latest?.allowedChannels {
                return ResolvedRegion(allowed: fromMac, weatherRadarChannels: table?.weatherRadarChannels ?? [],
                                      displayName: country.map { "\($0) (from your Mac)" } ?? "From your Mac",
                                      shortName: country)
            }
            if let table {
                let allowed = Dictionary(uniqueKeysWithValues: Band.allCases.map { ($0, table.allowed($0)) })
                return ResolvedRegion(allowed: allowed, weatherRadarChannels: table.weatherRadarChannels,
                                      displayName: "\(country ?? table.name) (built-in rules)", shortName: country ?? table.name)
            }
            return .unknown
        }
    }
}
