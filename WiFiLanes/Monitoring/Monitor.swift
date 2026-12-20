import Foundation
import Observation
import os

/// App-wide observable state: runs the scan loop, keeps the history and the derived analysis.
@MainActor
@Observable
final class Monitor {
    private(set) var history: [ScanSnapshot] = []
    private(set) var analysis: BandAnalysis?
    private(set) var health: HealthStatus?
    private(set) var isScanning = false
    private(set) var lastError: String?

    let settings: AppSettings
    let location: LocationAuthorizer
    let notifier: Notifier
    private let scanner: WiFiScanning
    private let events: WiFiEventSource?
    private var lowSNRStreak = 0
    private var loop: Task<Void, Never>?
    private var eventLoop: Task<Void, Never>?
    private var eventDebounce: Task<Void, Never>?
    private let log = Logger(subsystem: "io.github.inaitlab.wifilanes", category: "monitor")

    /// How long to let Wi-Fi settle after an event (power on, joining a network) before scanning,
    /// so the scan sees the new connection rather than a half-joined state.
    let eventSettle: Duration
    /// Event-triggered and warm-up scans may come this soon after the previous one finished (instead
    /// of 30 s): waiting 30 s after turning Wi-Fi on feels broken. Any sooner and macOS doesn't
    /// scan: within about 5 s it returns the previous results again.
    let scanRest: TimeInterval
    /// One scan often misses networks, so the first ones after a start or a move come quickly.
    static let warmUpScans = 3
    /// Scans older than this when a new one arrives (the Mac slept) no longer describe the air.
    static let historyMaxGap: TimeInterval = 15 * 60

    init(scanner: WiFiScanning, settings: AppSettings, location: LocationAuthorizer, notifier: Notifier = Notifier(),
         events: WiFiEventSource? = nil, eventSettle: Duration = .seconds(3),
         scanRest: TimeInterval = 8) {
        self.scanRest = scanRest
        self.scanner = scanner
        self.events = events
        self.eventSettle = eventSettle
        self.settings = settings
        self.location = location
        self.notifier = notifier
    }

    var latest: ScanSnapshot? { history.last }
    var connection: ConnectionInfo? { latest?.connection }
    /// The latest real scan. nil while only the system's recent results are showing.
    var lastScanDate: Date? { realScans == 0 ? nil : latest?.date }

    /// Whether `history` starts with the system's recent results instead of a scan of ours. They
    /// fill in what the first scans miss, and are dropped once there are enough of those.
    private var startsWithCached = false
    private var realScans: Int { history.count - (startsWithCached ? 1 : 0) }

    /// Names can be visible although the app's own status says otherwise, so go by the scan too.
    var showsLocationBanner: Bool { location.state != .authorized && latest?.hasBSSIDs != true }

    /// Last scan attempt, successful or not. Drives the timer so failures don't retry in a tight loop.
    private var lastAttempt: Date?
    /// Whether the last attempt failed before reaching the radio (Wi-Fi off, no interface).
    private var lastAttemptSkipped = false
    /// Last scan that actually reached the radio. Enforces the 30 s floor.
    private var lastRadioScan: Date?
    private var lastRadioScanEnd: Date?
    private var lastSNRCheck: Date?

    /// Earliest time another scan is allowed (scans are never closer than 30 s apart). An attempt
    /// that found Wi-Fi off didn't scan, so it doesn't count.
    var nextAllowedScan: Date {
        (lastRadioScan ?? .distantPast).addingTimeInterval(Double(AppSettings.minimumScanInterval))
    }

    private enum Trigger { case timer, manual, event }

    func analysis(for band: Band) -> BandAnalysis {
        if let analysis, analysis.band == band { return analysis }
        return ChannelScorer.analyze(history: history, band: band, router: settings.routerLimits(for: band),
                                     region: region)
    }

    /// Region rules in effect: the user's pick, or (Automatic) what the latest scan reports.
    var region: ResolvedRegion { ResolvedRegion.resolve(settings.regionChoice, latest: latest) }

    // MARK: Loop

    func start() {
        guard loop == nil else { return }
        restartLoop()
        // Names and BSSIDs become readable: rescan instead of showing "hidden" until the next timer.
        location.onAuthorized = { [weak self] in
            Task { await self?.showCached() }
            self?.wifiStateChanged()
        }
        if let events, eventLoop == nil {
            let stream = events.events()
            eventLoop = Task { [weak self] in
                for await _ in stream {
                    self?.wifiStateChanged()
                }
            }
        }
    }

    /// (Re)starts the timer, e.g. after the interval setting changes. With `scanNow`, the first
    /// scan happens as soon as the 30 s floor allows instead of waiting a full interval.
    func restartLoop(scanNow: Bool = false) {
        restartLoop(trigger: scanNow ? .manual : .timer)
    }

    private func restartLoop(trigger: Trigger) {
        loop?.cancel()
        loop = Task { [weak self] in
            var trigger = trigger
            while !Task.isCancelled {
                guard let self else { return }
                // A scan from the previous loop may still be running; time the next one after it.
                while self.isScanning, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
                let due = self.nextScanDate(trigger)
                trigger = .timer
                let wait = due.timeIntervalSinceNow
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled else { return }
                await self.scanNow()
            }
        }
    }

    private func nextScanDate(_ trigger: Trigger) -> Date {
        switch trigger {
        case .manual:
            return nextAllowedScan
        case .event:
            return (lastRadioScanEnd ?? .distantPast).addingTimeInterval(scanRest)
        case .timer:
            if lastError == nil, (1 ..< Self.warmUpScans).contains(realScans), let end = lastRadioScanEnd {
                return end.addingTimeInterval(scanRest)
            }
            // Wi-Fi off: check again after 30 s as a fallback (events normally come sooner),
            // instead of waiting a full interval that may be 5 min.
            let interval = lastAttemptSkipped ? AppSettings.minimumScanInterval : settings.effectiveScanInterval
            let scheduled = (lastAttempt ?? .distantPast).addingTimeInterval(Double(interval))
            return max(scheduled, nextAllowedScan)
        }
    }

    /// Wi-Fi was turned on/off, joined/left a network or roamed, or Location was granted: rescan
    /// once things settle.
    /// Events often come in bursts (power, then link, then SSID), so they are debounced.
    func wifiStateChanged() {
        eventDebounce?.cancel()
        eventDebounce = Task { [weak self, eventSettle] in
            try? await Task.sleep(for: eventSettle)
            guard !Task.isCancelled, let self else { return }
            self.restartLoop(trigger: .event)
        }
    }

    /// Manual rescan. Ignored if the last scan was under 30 s ago.
    func rescan() {
        guard Date.now >= nextAllowedScan, !isScanning else { return }
        restartLoop(scanNow: true)
    }

    private func scanNow() async {
        guard !isScanning else { return }
        isScanning = true
        lastAttempt = .now
        defer { isScanning = false }
        await showCached()
        let previousRadioScan = lastRadioScan
        do {
            lastRadioScan = .now
            let snapshot = try await scanner.scan()
            lastRadioScanEnd = .now
            lastAttemptSkipped = false
            ingest(snapshot)
            lastError = nil
        } catch {
            if error is WiFiScanError {
                // Wi-Fi off or no interface: nothing was scanned.
                lastRadioScan = previousRadioScan
                lastAttemptSkipped = true
                clearResults()
            } else {
                lastAttemptSkipped = false
                lastRadioScanEnd = .now
            }
            lastError = error.localizedDescription
            log.error("Scan failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Shows the system's recent results right away when there is nothing (or nothing with names) to
    /// show, so the window isn't empty during the first scan.
    private func showCached() async {
        func wanted() -> Bool { history.isEmpty || latest?.hasBSSIDs == false }
        guard wanted(), let snapshot = await scanner.cached() else { return }
        // Things may have changed while waiting.
        guard wanted(), history.isEmpty || snapshot.hasBSSIDs == true else { return }
        history = [snapshot]
        startsWithCached = true
        reanalyze()
    }

    /// With Wi-Fi off there is no connection to show; keeping the last scan would look connected.
    private func clearResults() {
        history.removeAll()
        startsWithCached = false
        analysis = nil
        health = nil
        lowSNRStreak = 0
    }

    /// Whether `new` is a different place in the air than `old`: another channel, access point or
    /// network. Names and BSSIDs only count when both are known (they may be redacted).
    private static func moved(from old: ConnectionInfo, to new: ConnectionInfo) -> Bool {
        func differ(_ a: String?, _ b: String?) -> Bool { a != nil && b != nil && a != b }
        return old.channel != new.channel || differ(old.bssid, new.bssid) || differ(old.ssid, new.ssid)
    }

    func ingest(_ snapshot: ScanSnapshot) {
        // Moving to a new channel or network invalidates the history (our own network's old entries
        // would otherwise look like a neighbor), and so does a long gap. A scan with no connection
        // (a brief drop) doesn't count as a move, so reconnecting to the same network keeps it.
        let lastConnection = history.last(where: { $0.connection != nil })?.connection
        let hasMoved = if let old = lastConnection, let new = snapshot.connection { Self.moved(from: old, to: new) } else { false }
        let isStale = history.last.map { snapshot.date.timeIntervalSince($0.date) > Self.historyMaxGap } ?? false
        if hasMoved || isStale {
            history.removeAll()
            startsWithCached = false
            lowSNRStreak = 0
        }
        let recent = history
        let warmedUp = realScans >= Self.warmUpScans
        history.append(snapshot)
        if startsWithCached, realScans >= Self.warmUpScans {
            history.removeFirst()
            startsWithCached = false
        }
        if history.count > AppSettings.historyLength {
            history.removeFirst(history.count - AppSettings.historyLength)
        }

        let result = reanalyze()
        if let rec = result.recommendation, let cur = result.current {
            log.info("Current \(cur.channel.shortLabel, privacy: .public) score \(cur.score); best \(rec.option.channel.shortLabel, privacy: .public) score \(rec.option.score)")
        }
        evaluateAlerts(recent: recent, warmedUp: warmedUp, latest: snapshot, analysis: result)
    }

    /// Recomputes the analysis from the current history, e.g. after the router settings change.
    @discardableResult
    func reanalyze() -> BandAnalysis {
        let connection = history.last?.connection
        let band = connection?.channel.band ?? analysis?.band ?? .ghz5
        let result = ChannelScorer.analyze(history: history, band: band, router: settings.routerLimits(for: band),
                                           region: region)
        analysis = result
        health = connection.map { ChannelScorer.health(current: result.current, snr: $0.snr) }
        return result
    }

    private func evaluateAlerts(recent: [ScanSnapshot], warmedUp: Bool, latest: ScanSnapshot, analysis: BandAnalysis) {
        guard let conn = latest.connection else {
            lowSNRStreak = 0
            return
        }
        // Until a few scans are in, a "new" network is usually one the first scan missed.
        if settings.notifyNewInterference, warmedUp,
           let net = AlertRules.newInterferers(recent: recent, latest: latest).first {
            let msg = AlertRules.newInterferenceMessage(net, channel: conn.channel, recommendation: analysis.recommendation)
            notifier.post(.newInterference, title: msg.title, body: msg.body)
        }

        // Warm-up scans are seconds apart: count them as one, so the streak still means minutes.
        if let last = lastSNRCheck, lowSNRStreak > 0,
           abs(latest.date.timeIntervalSince(last)) < Double(AppSettings.minimumScanInterval) - 5 { return }
        lastSNRCheck = latest.date
        lowSNRStreak = AlertRules.lowSNRStreak(previous: lowSNRStreak, snr: conn.snr, threshold: settings.snrThreshold)
        if settings.notifyLowSNR, lowSNRStreak >= AlertRules.lowSNRScans {
            let msg = AlertRules.lowSNRMessage(conn, threshold: settings.snrThreshold)
            notifier.post(.lowSNR, title: msg.title, body: msg.body)
        }
    }
}

extension Monitor {
    /// Monitor pre-filled with the sample environment, for previews.
    static func preview(scans: Int = AppSettings.historyLength) -> Monitor {
        let m = Monitor(scanner: MockScanner(), settings: AppSettings(defaults: UserDefaults(suiteName: "preview")!),
                        location: LocationAuthorizer(), notifier: Notifier { _, _, _ in })
        for i in 0..<scans {
            m.ingest(MockScanner.sampleSnapshot(date: .now.addingTimeInterval(Double(i - scans) * 60 + 48)))
        }
        return m
    }
}
