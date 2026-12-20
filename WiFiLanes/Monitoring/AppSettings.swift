import Foundation
import Observation
import ServiceManagement

/// User preferences, persisted in UserDefaults.
@MainActor
@Observable
final class AppSettings {
    static let scanIntervals = [30, 60, 300]
    /// Hard floor so a bad stored value can never make us scan faster.
    static let minimumScanInterval = 30
    static let historyLength = 5

    private let defaults: UserDefaults

    var scanInterval: Int {
        didSet { defaults.set(scanInterval, forKey: Keys.scanInterval) }
    }
    var notifyNewInterference: Bool {
        didSet { defaults.set(notifyNewInterference, forKey: Keys.notifyNewInterference) }
    }
    var notifyLowSNR: Bool {
        didSet { defaults.set(notifyLowSNR, forKey: Keys.notifyLowSNR) }
    }
    /// dB
    var snrThreshold: Int {
        didSet { defaults.set(snrThreshold, forKey: Keys.snrThreshold) }
    }
    var showMenuBarIcon: Bool {
        didSet { defaults.set(showMenuBarIcon, forKey: Keys.showMenuBarIcon) }
    }

    /// "auto" (follow the Mac) or a `RegulatoryRegion.id`.
    var regionID: String {
        didSet { defaults.set(regionID, forKey: Keys.regionID) }
    }
    var regionChoice: RegionChoice { Regions.choice(id: regionID) }

    /// Per band: 20 MHz channels the router's channel menu doesn't offer.
    var routerExcludedChannels: [Band: Set<Int>] {
        didSet {
            defaults.set(Dictionary(uniqueKeysWithValues: routerExcludedChannels.map { ($0.key.rawValue, $0.value.sorted()) }),
                         forKey: Keys.routerExcludedChannels)
        }
    }
    /// Per band: widest width the router offers. Missing = automatic.
    var routerMaxWidth: [Band: ChannelWidth] {
        didSet {
            defaults.set(Dictionary(uniqueKeysWithValues: routerMaxWidth.map { ($0.key.rawValue, $0.value.rawValue) }),
                         forKey: Keys.routerMaxWidth)
        }
    }

    func routerLimits(for band: Band) -> RouterLimits {
        RouterLimits(excludedChannels: routerExcludedChannels[band] ?? [], maxWidth: routerMaxWidth[band])
    }

    var effectiveScanInterval: Int { max(scanInterval, Self.minimumScanInterval) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Keys.scanInterval: 60,
            Keys.notifyNewInterference: true,
            Keys.notifyLowSNR: true,
            Keys.snrThreshold: 20,
            Keys.showMenuBarIcon: true,
            Keys.regionID: Regions.automaticID,
        ])
        scanInterval = defaults.integer(forKey: Keys.scanInterval)
        notifyNewInterference = defaults.bool(forKey: Keys.notifyNewInterference)
        notifyLowSNR = defaults.bool(forKey: Keys.notifyLowSNR)
        snrThreshold = defaults.integer(forKey: Keys.snrThreshold)
        showMenuBarIcon = defaults.bool(forKey: Keys.showMenuBarIcon)
        regionID = defaults.string(forKey: Keys.regionID) ?? Regions.automaticID

        let excluded = defaults.dictionary(forKey: Keys.routerExcludedChannels) as? [String: [Int]] ?? [:]
        routerExcludedChannels = Dictionary(uniqueKeysWithValues: excluded.compactMap { key, value in
            Band(rawValue: key).map { ($0, Set(value)) }
        })
        let widths = defaults.dictionary(forKey: Keys.routerMaxWidth) as? [String: Int] ?? [:]
        routerMaxWidth = Dictionary(uniqueKeysWithValues: widths.compactMap { key, value in
            guard let band = Band(rawValue: key), let width = ChannelWidth(rawValue: value) else { return nil }
            return (band, width)
        })
    }

    // MARK: Launch at login

    var launchAtLogin: Bool {
        get {
            access(keyPath: \.launchAtLogin)
            return SMAppService.mainApp.status == .enabled
        }
        set {
            launchAtLoginError = nil
            withMutation(keyPath: \.launchAtLogin) {
                do {
                    if newValue {
                        try SMAppService.mainApp.register()
                    } else {
                        try SMAppService.mainApp.unregister()
                    }
                } catch {
                    launchAtLoginError = error.localizedDescription
                }
            }
        }
    }
    var launchAtLoginError: String?

    private enum Keys {
        static let scanInterval = "scanInterval"
        static let notifyNewInterference = "notifyNewInterference"
        static let notifyLowSNR = "notifyLowSNR"
        static let snrThreshold = "snrThreshold"
        static let showMenuBarIcon = "showMenuBarIcon"
        static let routerExcludedChannels = "routerExcludedChannels"
        static let routerMaxWidth = "routerMaxWidth"
        static let regionID = "regionID"
    }
}
