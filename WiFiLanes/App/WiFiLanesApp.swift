import SwiftUI

@main
enum Main {
    @MainActor static func main() {
        // `"WiFi Lanes" --scan-once` prints one scan to stdout and exits (debugging aid), without
        // starting the app: no window, prompts or second scan.
        if CommandLine.arguments.contains("--scan-once") {
            WiFiLanesApp.scanOnceAndExit()
        }
        WiFiLanesApp.main()
    }
}

struct WiFiLanesApp: App {
    @State private var monitor: Monitor
    @State private var navigation = AppNavigation()

    /// Xcode previews launch the whole app; don't scan, prompt or add a menu-bar icon there.
    private static let isPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"

    init() {
        // `--mock` runs against the sample environment instead of the real Wi-Fi radio.
        let useMock = Self.isPreview || CommandLine.arguments.contains("--mock")
        // `--mock-dense=100` runs against a crowded generated environment (stress/UX checks).
        let dense = CommandLine.arguments.lazy.compactMap { $0.hasPrefix("--mock-dense=") ? Int($0.dropFirst(13)) : nil }.first
        let scanner: WiFiScanning = dense.map { DenseMockScanner(count: $0) } ?? (useMock ? MockScanner() as WiFiScanning : WiFiScanner())
        let realRadio = dense == nil && !useMock
        let monitor = Monitor(scanner: scanner, settings: AppSettings(), location: LocationAuthorizer(),
                              events: realRadio ? WiFiEventMonitor() : nil)
        _monitor = State(initialValue: monitor)
        guard !Self.isPreview else { return }
        monitor.location.requestIfNeeded()
        monitor.notifier.requestAuthorization()
        monitor.start()
    }

    var body: some Scene {
        Window("WiFi Lanes", id: MainWindow.id) {
            MainWindow()
                .environment(monitor)
                .environment(navigation)
        }
        .defaultSize(width: 960, height: 680)
        .windowResizability(.contentMinSize)

        MenuBarExtra(isInserted: Binding(
            get: { monitor.settings.showMenuBarIcon && !Self.isPreview },
            set: { monitor.settings.showMenuBarIcon = $0 }
        )) {
            MenuBarPopover()
                .environment(monitor)
                .environment(navigation)
        } label: {
            MenuBarLabel(channel: monitor.connection?.channel.number, health: monitor.health?.level)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(monitor)
        }
    }

    static func scanOnceAndExit() -> Never {
        Task {
            do {
                let snap = try await WiFiScanner().scan()
                if let c = snap.connection {
                    print("Connected: \(c.ssid ?? "<redacted>") \(c.bssid ?? "") \(c.channel.band.label) ch \(c.channel.shortLabel) rssi \(c.rssi) noise \(c.noise.map(String.init) ?? "-") tx \(c.txRate) \(c.phyMode.label)")
                }
                for n in snap.networks.sorted(by: { $0.rssi > $1.rssi }) {
                    print("  \(n.channel.band.label)\tch \(n.channel.shortLabel)\t\(n.rssi) dBm\t\(n.bssid ?? "-")\t\(n.ssid ?? (n.isHidden ? "<hidden>" : "<nil ssid>"))")
                }
                let region = ResolvedRegion.resolve(.automatic, latest: snap)
                print("Region: \(region.displayName ?? "unknown") · country code \(snap.countryCode ?? "-")")
                if let band = snap.connection?.channel.band {
                    let a = ChannelScorer.analyze(history: [snap], band: band, region: region)
                    if let cur = a.current { print("Current \(cur.channel.shortLabel): score \(cur.score), \(cur.summary)") }
                    for o in a.options.prefix(5) { print("  #\(o.channel.shortLabel)\tscore \(o.score)\t\(o.summary)") }
                    if let r = a.recommendation { print("\(r.headline)\n\(r.reason)\nWhy: \(r.explanation)") }
                }
            } catch {
                print("Scan failed: \(error.localizedDescription)")
            }
            exit(0)
        }
        dispatchMain()
    }
}
