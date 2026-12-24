import CoreLocation
import Foundation
import MapKit

/// A coarse device position shared by the tools. Weather does not need
/// street-level accuracy, so one fix is cached for ten minutes.
nonisolated struct DeviceFix: Sendable {
    let latitude: Double
    let longitude: Double
}

nonisolated enum LocationFailure: LocalizedError {
    case denied
    case unavailable

    var errorDescription: String? {
        switch self {
        case .denied:
            return String(
                localized:
                    "Доступ к геопозиции выключен. Разрешите его в настройках или укажите город."
            )
        case .unavailable:
            return String(
                localized: "Не удалось определить местоположение. Укажите город или район.")
        }
    }
}

/// Asks CoreLocation for a single fix when the model needs the user's place.
/// The permission alert appears on the first such request; a denial is final
/// and the weather tool falls back to asking for a city.
@MainActor
final class DeviceLocation: NSObject, CLLocationManagerDelegate {
    static let shared = DeviceLocation()

    private let manager = CLLocationManager()
    private var waiters: [CheckedContinuation<DeviceFix, Error>] = []
    private var timeoutTask: Task<Void, Never>?
    private var cachedFix: (fix: DeviceFix, date: Date)?
    private var isRequesting = false
    private var didRequestLocation = false

    private let cacheLifetime: TimeInterval = 10 * 60
    /// Long enough to read and answer the system permission alert.
    private let requestTimeout: TimeInterval = 15

    private override init() {
        super.init()
        manager.delegate = self
        // A city-level fix is enough for weather and keeps the radio short.
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func fix() async throws -> DeviceFix {
        if let cachedFix, Date().timeIntervalSince(cachedFix.date) < cacheLifetime {
            return cachedFix.fix
        }
        return try await withCheckedThrowingContinuation { continuation in
            waiters.append(continuation)
            startRequestIfNeeded()
        }
    }

    /// City-level name for a fix. MapKit may fail offline; the caller then
    /// uses a neutral label and the weather still arrives.
    func placeName(for fix: DeviceFix) async -> String? {
        let location = CLLocation(latitude: fix.latitude, longitude: fix.longitude)
        guard let request = MKReverseGeocodingRequest(location: location) else {
            return nil
        }
        request.preferredLocale = Locale.current
        guard let items = try? await request.mapItems,
            let representations = items.first?.addressRepresentations
        else { return nil }
        return representations.cityName ?? representations.cityWithContext
    }

    // MARK: - Request lifecycle

    private func startRequestIfNeeded() {
        guard !isRequesting, !waiters.isEmpty else { return }
        isRequesting = true
        didRequestLocation = false

        let timeout = requestTimeout
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            self?.finish(.failure(LocationFailure.unavailable))
        }

        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            requestLocationOnce()
        case .denied, .restricted:
            finish(.failure(LocationFailure.denied))
        @unknown default:
            requestLocationOnce()
        }
    }

    private func requestLocationOnce() {
        guard !didRequestLocation else { return }
        didRequestLocation = true
        manager.requestLocation()
    }

    private func handleAuthorizationChange() {
        guard isRequesting else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            break
        case .authorizedAlways, .authorizedWhenInUse:
            requestLocationOnce()
        case .denied, .restricted:
            finish(.failure(LocationFailure.denied))
        @unknown default:
            requestLocationOnce()
        }
    }

    private func finish(_ result: Result<DeviceFix, Error>) {
        timeoutTask?.cancel()
        timeoutTask = nil
        isRequesting = false
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.resume(with: result)
        }
    }

    // MARK: - CLLocationManagerDelegate

    // CoreLocation delivers callbacks on the run loop the manager was created
    // on, which is the main actor; hop explicitly so the isolation matches.

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            self.handleAuthorizationChange()
        }
    }

    nonisolated func locationManager(
        _ manager: CLLocationManager,
        didUpdateLocations locations: [CLLocation]
    ) {
        let fix = locations.last.map {
            DeviceFix(
                latitude: $0.coordinate.latitude,
                longitude: $0.coordinate.longitude)
        }
        Task { @MainActor in
            guard let fix else {
                self.finish(.failure(LocationFailure.unavailable))
                return
            }
            self.cachedFix = (fix, Date())
            self.finish(.success(fix))
        }
    }

    nonisolated func locationManager(
        _ manager: CLLocationManager,
        didFailWithError error: Error
    ) {
        let denied = (error as? CLError)?.code == .denied
        Task { @MainActor in
            self.finish(
                .failure(denied ? LocationFailure.denied : LocationFailure.unavailable))
        }
    }
}
