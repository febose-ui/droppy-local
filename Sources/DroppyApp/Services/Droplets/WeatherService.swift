import CoreLocation
import Foundation
import os

// MARK: - Pure weather parsing

struct WeatherReading: Equatable, Sendable {
    let temperature: Double
    let code: Int
    let isDay: Bool
    let unit: String
    let observedAt: Date?

    var description: String { WeatherParser.describe(code: code) }
    var temperatureText: String {
        let value = temperature.formatted(.number.precision(.fractionLength(0...1)))
        return "\(value)\(unit.isEmpty ? "°" : unit)"
    }
}

/// Open-Meteo's public `current` block, parsed with Foundation only. A bad or
/// partial response yields nil: the UI says it could not load rather than
/// inventing a temperature.
enum WeatherParser {
    private static let fractionalISOFormatterLock: OSAllocatedUnfairLock<ISO8601DateFormatter> = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return OSAllocatedUnfairLock(initialState: formatter)
    }()

    private static let plainISOFormatterLock: OSAllocatedUnfairLock<ISO8601DateFormatter> = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return OSAllocatedUnfairLock(initialState: formatter)
    }()

    static func parse(_ data: Data, now: Date = Date()) -> WeatherReading? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let current = object["current"] as? [String: Any],
              let temperature = current["temperature_2m"] as? Double, temperature.isFinite,
              let code = current["weather_code"] as? Int else { return nil }
        let isDay: Bool
        if let flag = current["is_day"] as? Int { isDay = flag != 0 }
        else if let flag = current["is_day"] as? Bool { isDay = flag }
        else { isDay = true }
        let units = object["current_units"] as? [String: Any]
        let unit = units?["temperature_2m"] as? String ?? "°"
        var observedAt: Date?
        if let time = current["time"] as? String {
            observedAt = parseTime(time) ?? parseTime(time + "Z") ?? (time.count == 16 ? parseTime(time + ":00Z") : nil)
        }
        _ = now
        return WeatherReading(temperature: temperature, code: code, isDay: isDay,
                              unit: unit, observedAt: observedAt)
    }

    private static func parseTime(_ string: String) -> Date? {
        fractionalISOFormatterLock.withLock { $0.date(from: string) }
            ?? plainISOFormatterLock.withLock { $0.date(from: string) }
    }

    /// WMO weather codes used by Open-Meteo. Anything unrecognised stays
    /// "Unknown conditions" — never a made-up forecast.
    static func describe(code: Int) -> String {
        switch code {
        case 0: L10n.s("Clear sky")
        case 1: L10n.s("Mostly clear")
        case 2: L10n.s("Partly cloudy")
        case 3: L10n.s("Overcast")
        case 45, 48: L10n.s("Fog")
        case 51, 53, 55: L10n.s("Drizzle")
        case 56, 57: L10n.s("Freezing drizzle")
        case 61, 63, 65: L10n.s("Rain")
        case 66, 67: L10n.s("Freezing rain")
        case 71, 73, 75, 77: L10n.s("Snow")
        case 80, 81, 82: L10n.s("Rain showers")
        case 85, 86: L10n.s("Snow showers")
        case 95: L10n.s("Thunderstorm")
        case 96, 99: L10n.s("Thunderstorm with hail")
        default: L10n.s("Unknown conditions")
        }
    }
}

/// Small bounded cache so a closed/open island does not re-fetch the same
/// forecast. Pure: the caller supplies `now`.
struct WeatherCache: Sendable {
    struct Entry: Sendable {
        let reading: WeatherReading
        let date: Date
    }

    let maxEntries: Int
    let ttl: TimeInterval
    private(set) var entries: [String: Entry] = [:]

    init(maxEntries: Int = 12, ttl: TimeInterval = 15 * 60) {
        self.maxEntries = max(1, maxEntries)
        self.ttl = max(0, ttl)
    }

    func reading(for key: String, now: Date) -> WeatherReading? {
        guard let entry = entries[key], now.timeIntervalSince(entry.date) <= ttl else { return nil }
        return entry.reading
    }

    mutating func store(_ reading: WeatherReading, for key: String, now: Date) {
        entries[key] = Entry(reading: reading, date: now)
        while entries.count > maxEntries {
            guard let oldest = entries.min(by: { $0.value.date < $1.value.date })?.key else { break }
            entries.removeValue(forKey: oldest)
        }
    }

    mutating func clear() { entries.removeAll() }
}

// MARK: - Location (opt-in only)

@MainActor
final class WeatherLocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    var onLocation: ((CLLocation) -> Void)?
    var onError: ((String) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyReduced
    }

    var statusText: String {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: L10n.s("Location allowed")
        case .notDetermined: L10n.s("Location not asked yet")
        case .denied, .restricted: L10n.s("Location denied")
        @unknown default: L10n.s("Location unavailable")
        }
    }

    /// Called only from the owner's enable action, never at launch.
    func request() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            manager.requestLocation()
        case .denied, .restricted:
            onError?(L10n.s("Location is off for Droppy. Turn it on in System Settings to see a local forecast."))
        @unknown default:
            onError?(L10n.s("This Mac can't share a location with Weather."))
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        onMain { self.onLocation?(location) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        onMain { self.onError?(L10n.f("Couldn't get your location: %@", error.localizedDescription)) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        onMain {
            switch status {
            case .authorizedAlways, .authorizedWhenInUse: self.manager.requestLocation()
            case .denied, .restricted: self.onError?(L10n.s("Location is off for Droppy, so Weather can't pick your area."))
            default: break
            }
        }
    }
}

// MARK: - Running service

@MainActor
final class WeatherService: ObservableObject, DropletStartable {
    static let shared = WeatherService()

    @Published private(set) var reading: WeatherReading?
    @Published private(set) var statusText = ""
    @Published private(set) var isLoading = false

    /// Called with a fresh reading so the lead can mirror it on the pill.
    var onReading: ((WeatherReading) -> Void)?

    let defaults: UserDefaults
    private var cache = WeatherCache()
    private var locationProvider: WeatherLocationProvider?
    private var task: Task<Void, Never>?
    private var lastCoordinate: (lat: Double, lon: Double)?

    init(defaults: UserDefaults = .droppy) { self.defaults = defaults }

    var isEnabled: Bool { defaults.bool(forKey: DropletKeys.weather) }

    func start() { settingsChanged() }

    func stop() {
        task?.cancel()
        task = nil
        isLoading = false
    }

    func settingsChanged() {
        guard isEnabled else {
            reading = nil
            statusText = ""
            cache.clear()
            stop()
            return
        }
        if let coordinate = lastCoordinate, cache.reading(for: Self.key(coordinate), now: Date()) == nil {
            Task { await fetch(lat: coordinate.lat, lon: coordinate.lon) }
        }
    }

    /// The store's install action calls this after showing
    /// `DropletPermission.location.explanation`. No permission is requested by
    /// `start()` or `settingsChanged()`.
    func enableWithLocation() {
        guard isEnabled else { return }
        let provider = WeatherLocationProvider()
        provider.onLocation = { [weak self] location in
            let coordinate = (lat: location.coordinate.latitude, lon: location.coordinate.longitude)
            Task { @MainActor [weak self] in
                self?.lastCoordinate = coordinate
                await self?.fetch(lat: coordinate.lat, lon: coordinate.lon)
            }
        }
        provider.onError = { [weak self] text in
            onMain { self?.statusText = text }
        }
        locationProvider = provider
        provider.request()
    }

    private static func key(_ coordinate: (lat: Double, lon: Double)) -> String {
        String(format: "%.2f,%.2f", coordinate.lat, coordinate.lon)
    }

    func fetch(lat: Double, lon: Double) async {
        task?.cancel()
        let coordinate = (lat: lat, lon: lon)
        let key = Self.key(coordinate)
        if let cached = cache.reading(for: key, now: Date()) {
            reading = cached
            statusText = ""
            return
        }
        isLoading = true
        let work = Task<Void, Never> { [weak self] in
            guard let self else { return }
            var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
            components.queryItems = [
                URLQueryItem(name: "latitude", value: String(format: "%.3f", lat)),
                URLQueryItem(name: "longitude", value: String(format: "%.3f", lon)),
                URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
            ]
            guard let url = components.url else { self.isLoading = false; return }
            var request = URLRequest(url: url, timeoutInterval: 10)
            request.setValue("Droppy Local", forHTTPHeaderField: "User-Agent")
            let data: Data?
            let status: Int?
            do {
                let (body, response) = try await URLSession.shared.data(for: request)
                data = body
                status = (response as? HTTPURLResponse)?.statusCode
            } catch {
                data = nil
                status = nil
            }
            guard !Task.isCancelled else { return }
            isLoading = false
            guard status == 200, let data, let result = WeatherParser.parse(data) else {
                statusText = L10n.s("Couldn't load the forecast right now. Check your connection and try again.")
                return
            }
            cache.store(result, for: key, now: Date())
            reading = result
            statusText = ""
            onReading?(result)
        }
        task = work
        await work.value
    }
}
