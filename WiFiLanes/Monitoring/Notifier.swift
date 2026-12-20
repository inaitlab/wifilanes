import Foundation
import UserNotifications
import os

/// Pure rules deciding when an alert is warranted. No notification APIs, so they're testable.
enum AlertRules {
    /// A new neighbor must be at least this strong to alert.
    static let newInterfererThresholdDBm = -70
    /// SNR must stay under the threshold for this many consecutive scans.
    static let lowSNRScans = 3

    /// Networks overlapping our channel in `latest`, stronger than the threshold, that were not
    /// overlapping in any of the `recent` scans before it (one scan often misses a network that is
    /// still there). Only scans on the same channel and with the same BSSID visibility count:
    /// networks are identified differently once Location is granted, so all would look new. Empty
    /// when no such scan exists, e.g. on the first scan or right after a channel change.
    static func newInterferers(recent: [ScanSnapshot], latest: ScanSnapshot) -> [AggregatedNetwork] {
        guard let conn = latest.connection else { return [] }
        let comparable = recent.filter {
            $0.connection?.channel == conn.channel
                && ($0.hasBSSIDs == nil || latest.hasBSSIDs == nil || $0.hasBSSIDs == latest.hasBSSIDs)
        }
        guard !comparable.isEmpty else { return [] }
        let span = ChannelMath.span(of: conn.channel)

        func overlapping(_ s: ScanSnapshot) -> [AggregatedNetwork] {
            ChannelScorer.aggregate(history: [s], connection: s.connection).filter {
                !$0.isOwn && $0.channel.band == conn.channel.band
                    && ChannelMath.overlapMHz($0.span, span) > 0
            }
        }
        let before = Set(comparable.flatMap { overlapping($0).map(\.id) })
        return overlapping(latest)
            .filter { !before.contains($0.id) && $0.latestRSSI > newInterfererThresholdDBm }
            .sorted { $0.latestRSSI > $1.latestRSSI }
    }

    /// Consecutive-scan counter for low SNR. Returns the new streak.
    static func lowSNRStreak(previous: Int, snr: Int?, threshold: Int) -> Int {
        guard let snr else { return 0 }
        return snr < threshold ? previous + 1 : 0
    }

    static func newInterferenceMessage(_ net: AggregatedNetwork, channel: WiFiChannel, recommendation: Recommendation?) -> (title: String, body: String) {
        var body = "\(net.name) appeared at \(ChannelScorer.format(dBm: net.latestRSSI)), overlapping your network."
        if let rec = recommendation, rec.shouldSwitch {
            let ch = rec.option.channel
            body += rec.option.overlapping.isEmpty
                ? " Channel \(ch.number) at \(ch.width.label) is clear."
                : " Channel \(ch.number) at \(ch.width.label) is cleaner (score \(rec.option.score))."
        }
        return ("New interference on channel \(channel.number)", body)
    }

    static func lowSNRMessage(_ conn: ConnectionInfo, threshold: Int) -> (title: String, body: String) {
        let now = conn.snr.map { "\($0) dB" } ?? "unknown"
        let noise = conn.noise.map { ChannelScorer.format(dBm: $0) } ?? "not reported"
        return ("Weak Wi-Fi signal on channel \(conn.channel.number)",
                "SNR has been below \(threshold) dB for \(lowSNRScans) scans in a row (now \(now): signal \(ChannelScorer.format(dBm: conn.rssi)), noise \(noise)).")
    }
}

/// Posts user notifications, at most one per kind every 30 minutes.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    enum Kind: String { case newInterference, lowSNR }

    static let debounce: TimeInterval = 30 * 60

    private var lastSent: [Kind: Date] = [:]
    private let deliver: (_ id: String, _ title: String, _ body: String) -> Void
    private let log = Logger(subsystem: "io.github.inaitlab.wifilanes", category: "notifier")

    /// `deliver` is injectable for tests; the default posts through UNUserNotificationCenter.
    init(deliver: ((String, String, String) -> Void)? = nil) {
        self.deliver = deliver ?? { id, title, body in
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
        super.init()
    }

    func requestAuthorization() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { [log] granted, error in
            if let error { log.error("Notification authorization failed: \(error.localizedDescription, privacy: .public)") }
            log.info("Notifications granted: \(granted)")
        }
    }

    /// Returns whether the notification was sent (false when debounced).
    @discardableResult
    func post(_ kind: Kind, title: String, body: String, now: Date = .now) -> Bool {
        if let last = lastSent[kind], now.timeIntervalSince(last) < Self.debounce {
            log.info("Debounced \(kind.rawValue, privacy: .public): \(title, privacy: .public)")
            return false
        }
        lastSent[kind] = now
        deliver("\(kind.rawValue)-\(Int(now.timeIntervalSince1970))", title, body)
        return true
    }

    // Show banners even though a menu-bar app counts as "active".
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
