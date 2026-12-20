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
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        state = Self.map(manager.authorizationStatus)
    }

    func requestIfNeeded() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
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
