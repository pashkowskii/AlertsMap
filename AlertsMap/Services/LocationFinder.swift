import BaseCore
import CoreLocation

/// Asks macOS where this Mac is, once per request. The position is used at once and kept nowhere.
final class LocationFinder: NSObject, CLLocationManagerDelegate {
    enum Failure: Error { case denied, unavailable }
    struct Position: Sendable { var point: GeoPoint; var accuracy: Double }

    private lazy var manager: CLLocationManager = {
        let manager = CLLocationManager()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        return manager
    }()
    private var onStatus: ((CLAuthorizationStatus) -> Void)?
    private var onPosition: ((Position?) -> Void)?

    var isAsked: Bool { manager.authorizationStatus != .notDetermined }
    var isAllowed: Bool { CLLocationManager().authorizationStatus == .authorizedAlways }

    /// The question of macOS. Returns when it is answered.
    func ask() async {
        guard !isAsked, onStatus == nil else { return }
        await withCheckedContinuation { continuation in
            onStatus = { [weak self] status in
                guard status != .notDetermined else { return }
                self?.onStatus = nil
                continuation.resume()
            }
            manager.requestWhenInUseAuthorization()
        }
    }

    func find() async -> Result<Position, Failure> {
        guard isAllowed else { return .failure(.denied) }
        guard onPosition == nil else { return .failure(.unavailable) }
        let position = await withCheckedContinuation { continuation in
            let timeout = Task { [weak self] in
                guard (try? await Task.sleep(for: .seconds(10))) != nil else { return }
                self?.onPosition?(nil)
            }
            onPosition = { [weak self] position in
                self?.onPosition = nil
                timeout.cancel()
                self?.manager.stopUpdatingLocation()
                continuation.resume(returning: position)
            }
            manager.requestLocation()
        }
        return position.map(Result.success) ?? .failure(isAllowed ? .unavailable : .denied)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated { onStatus?(status) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // An old place is worse than none.
        let last = locations.last { $0.horizontalAccuracy >= 0 && -$0.timestamp.timeIntervalSinceNow < 600 }
        let position = last.map { Position(point: GeoPoint(lat: $0.coordinate.latitude, lon: $0.coordinate.longitude), accuracy: $0.horizontalAccuracy) }
        MainActor.assumeIsolated { onPosition?(position) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { onPosition?(nil) }
    }
}
