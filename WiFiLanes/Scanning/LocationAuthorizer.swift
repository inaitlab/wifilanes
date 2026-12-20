import CoreLocation
import Observation

/// Location permission is only used to un-redact SSID/BSSID in CoreWLAN results.
/// The app never starts location updates.
@MainActor
@Observable
final class LocationAuthorizer: NSObject, CLLocationManagerDelegate {
    enum State { case notDetermined, authorized, denied }

    private(set) var state: State = .notDetermined
    /// Called when access goes from not granted to granted.
    @ObservationIgnored var onAuthorized: (() -> Void)?
    /// macOS showed no prompt after the user asked for access. It ignores requests without an error
    /// when it has a decision on file for a copy of the app with a different signature.
    private(set) var requestUnanswered = false
    private let manager = CLLocationManager()

    private let live: Bool

    /// `live: false` never asks macOS or hears from it, so tests control the state.
    init(live: Bool = true) {
        self.live = live
        super.init()
        guard live else { return }
        manager.delegate = self
        state = Self.map(manager.authorizationStatus)
    }

    func requestIfNeeded() {
        if live, manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    /// The banner's state: an unanswered request needs the same way out as a denied one, System Settings.
    var bannerState: State { state == .notDetermined && requestUnanswered ? .denied : state }

    /// For the Allow button: asks, and if nothing has changed after `timeout`, offers System Settings.
    func requestFromUser(timeout: Duration = .seconds(2)) {
        requestIfNeeded()
        Task {
            try? await Task.sleep(for: timeout)
            if state == .notDetermined { requestUnanswered = true }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        // Delivered on the main thread: the manager is created there.
        MainActor.assumeIsolated { update(Self.map(status)) }
    }

    func update(_ new: State) {
        let granted = new == .authorized && state != .authorized
        state = new
        if granted { onAuthorized?() }
    }

    private static func map(_ status: CLAuthorizationStatus) -> State {
        switch status {
        case .authorizedAlways, .authorizedWhenInUse: .authorized
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!
}
