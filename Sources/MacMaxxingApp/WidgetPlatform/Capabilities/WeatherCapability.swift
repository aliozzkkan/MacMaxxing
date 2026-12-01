import CoreLocation
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

// MARK: - WMO weather codes

/// Open-Meteo reports WMO weather interpretation codes. Maps a code to an SF Symbol and a condition name.
struct WeatherCondition: Equatable, Sendable {
    enum Group: String, Sendable {
        case clear, cloudy, fog, drizzle, rain, snow, thunderstorm, unknown

        /// True when precipitation is falling (used for the "rain expected" comment).
        var isPrecipitation: Bool {
            switch self {
            case .drizzle, .rain, .snow, .thunderstorm: return true
            default: return false
            }
        }
    }

    let symbol: String
    let name: String
    let group: Group

    static func describe(code: Int, isDay: Bool = true) -> WeatherCondition {
        switch code {
        case 0:
            return WeatherCondition(symbol: isDay ? "sun.max" : "moon.stars", name: L10n.tr("Açık"), group: .clear)
        case 1:
            return WeatherCondition(symbol: isDay ? "sun.max" : "moon.stars", name: L10n.tr("Çoğunlukla açık"), group: .clear)
        case 2:
            return WeatherCondition(symbol: isDay ? "cloud.sun" : "cloud.moon", name: L10n.tr("Parçalı bulutlu"), group: .cloudy)
        case 3:
            return WeatherCondition(symbol: "cloud", name: L10n.tr("Kapalı"), group: .cloudy)
        case 45, 48:
            return WeatherCondition(symbol: "cloud.fog", name: L10n.tr("Sisli"), group: .fog)
        case 51, 53, 55:
            return WeatherCondition(symbol: "cloud.drizzle", name: L10n.tr("Çiseleme"), group: .drizzle)
        case 56, 57:
            return WeatherCondition(symbol: "cloud.sleet", name: L10n.tr("Donan çiseleme"), group: .drizzle)
        case 61:
            return WeatherCondition(symbol: "cloud.drizzle", name: L10n.tr("Hafif yağmur"), group: .rain)
        case 63:
            return WeatherCondition(symbol: "cloud.rain", name: L10n.tr("Yağmur"), group: .rain)
        case 65:
            return WeatherCondition(symbol: "cloud.heavyrain", name: L10n.tr("Şiddetli yağmur"), group: .rain)
        case 66, 67:
            return WeatherCondition(symbol: "cloud.sleet", name: L10n.tr("Donan yağmur"), group: .rain)
        case 71:
            return WeatherCondition(symbol: "cloud.snow", name: L10n.tr("Hafif kar"), group: .snow)
        case 73:
            return WeatherCondition(symbol: "cloud.snow", name: L10n.tr("Kar"), group: .snow)
        case 75:
            return WeatherCondition(symbol: "snowflake", name: L10n.tr("Yoğun kar"), group: .snow)
        case 77:
            return WeatherCondition(symbol: "cloud.snow", name: L10n.tr("Kar taneleri"), group: .snow)
        case 80:
            return WeatherCondition(symbol: "cloud.drizzle", name: L10n.tr("Hafif sağanak"), group: .rain)
        case 81:
            return WeatherCondition(symbol: "cloud.rain", name: L10n.tr("Sağanak"), group: .rain)
        case 82:
            return WeatherCondition(symbol: "cloud.heavyrain", name: L10n.tr("Şiddetli sağanak"), group: .rain)
        case 85, 86:
            return WeatherCondition(symbol: "cloud.snow", name: L10n.tr("Kar sağanağı"), group: .snow)
        case 95:
            return WeatherCondition(symbol: "cloud.bolt", name: L10n.tr("Gök gürültülü fırtına"), group: .thunderstorm)
        case 96, 99:
            return WeatherCondition(symbol: "cloud.bolt.rain", name: L10n.tr("Dolulu fırtına"), group: .thunderstorm)
        default:
            return WeatherCondition(symbol: "cloud", name: L10n.tr("Bilinmiyor"), group: .unknown)
        }
    }
}

// MARK: - Sources

struct WeatherPlace: Equatable, Sendable {
    var latitude: Double
    var longitude: Double
    var name: String
}

enum WeatherLocationAccess: String, Sendable {
    case notDetermined, denied, authorized
}

/// Where the weather is for. Tests inject a fake; no test touches CoreLocation.
protocol WeatherLocating: Sendable {
    func access() async -> WeatherLocationAccess
    /// Shows the When-In-Use prompt when it was never asked.
    func requestAccess() async -> WeatherLocationAccess
    func currentPlace() async -> WeatherPlace?
    /// Forward geocoding of a typed city name.
    /// Returns nil when the city does not exist; throws when the lookup could not be made (offline, timeout).
    func place(forCity city: String) async throws -> WeatherPlace?
}

/// One bounded GET. Tests return canned JSON.
protocol WeatherFetching: Sendable {
    func data(from url: URL) async throws -> Data
}

struct OpenMeteoFetcher: WeatherFetching {
    static let maximumBytes = 256 * 1_024

    func data(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = 10
        let result = try await BoundedHTTPReader.read(
            request, maximumBytes: Self.maximumBytes, timeout: 10,
            redirectPolicy: .httpsHosts(["api.open-meteo.com"])
        )
        return result.data
    }
}

/// CoreLocation + CLGeocoder. The manager lives on the main thread, as CoreLocation requires.
@MainActor
final class CoreLocationWeatherLocator: NSObject, WeatherLocating, CLLocationManagerDelegate {
    private var manager: CLLocationManager?
    private var accessWaiters: [CheckedContinuation<WeatherLocationAccess, Never>] = []
    private var locationWaiters: [CheckedContinuation<CLLocation?, Never>] = []
    private let geocoder = CLGeocoder()

    private func locationManager() -> CLLocationManager {
        if let manager { return manager }
        let created = CLLocationManager()
        created.delegate = self
        created.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        manager = created
        return created
    }

    nonisolated func access() async -> WeatherLocationAccess {
        await MainActor.run { Self.map(self.locationManager().authorizationStatus) }
    }

    nonisolated func requestAccess() async -> WeatherLocationAccess {
        await withCheckedContinuation { (continuation: CheckedContinuation<WeatherLocationAccess, Never>) in
            Task { @MainActor in
                let manager = self.locationManager()
                guard manager.authorizationStatus == .notDetermined else {
                    continuation.resume(returning: Self.map(manager.authorizationStatus))
                    return
                }
                self.accessWaiters.append(continuation)
                manager.requestWhenInUseAuthorization()
            }
        }
    }

    nonisolated func currentPlace() async -> WeatherPlace? {
        let location: CLLocation? = await withCheckedContinuation { continuation in
            Task { @MainActor in
                self.locationWaiters.append(continuation)
                self.locationManager().requestLocation()
            }
        }
        guard let location else { return nil }
        let name = await Self.cityName(for: location)
        return WeatherPlace(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude, name: name)
    }

    nonisolated func place(forCity city: String) async throws -> WeatherPlace? {
        let marks: [CLPlacemark]
        do {
            marks = try await CLGeocoder().geocodeAddressString(city)
        } catch {
            if WeatherCapability.isConnectivityError(error) { throw error }
            return nil
        }
        guard let mark = marks.first, let location = mark.location else { return nil }
        return WeatherPlace(
            latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
            name: mark.locality ?? mark.name ?? city
        )
    }

    private static func cityName(for location: CLLocation) async -> String {
        let marks = try? await CLGeocoder().reverseGeocodeLocation(location)
        return marks?.first?.locality ?? marks?.first?.administrativeArea ?? ""
    }

    nonisolated static func map(_ status: CLAuthorizationStatus) -> WeatherLocationAccess {
        switch status {
        case .notDetermined: return .notDetermined
        case .authorizedAlways, .authorizedWhenInUse: return .authorized
        default: return .denied
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = Self.map(manager.authorizationStatus)
        guard status != .notDetermined else { return }
        Task { @MainActor in
            let waiters = self.accessWaiters
            self.accessWaiters = []
            for waiter in waiters { waiter.resume(returning: status) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let latest = locations.last
        Task { @MainActor in
            let waiters = self.locationWaiters
            self.locationWaiters = []
            for waiter in waiters { waiter.resume(returning: latest) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            let waiters = self.locationWaiters
            self.locationWaiters = []
            for waiter in waiters { waiter.resume(returning: nil) }
        }
    }
}

// MARK: - Capability

enum WeatherUnits: String, Sendable {
    case metric, imperial
}

/// `weather.current` — current conditions and the next hours from Open-Meteo (no API key).
///
/// Methods:
/// - `snapshot({city?: String, units?: "metric"|"imperial"})` → `{status, ...}`. `status` is `ok`,
///   `needsLocation` (permission never asked and no city; the system prompt is shown), `denied`
///   (location refused and no city), `notFound` (the typed city could not be found) or `offline`
///   (no data and no cache, or the city lookup failed because the network is down). A typed `city` wins over the device location. With `ok`: `place`,
///   `units`, `temperature`, `feelsLike`, `windSpeed` (km/h or mph), `humidity` (percent), `code`
///   (WMO), `symbol`, `condition`, `isDay`, `low`, `high`, `hourly: [{t, hour: "14", temperature,
///   symbol, code, isCurrent}]` (the running hour, flagged `isCurrent`, plus the following hours; `t` epoch seconds), `fetchedAt` (epoch seconds) and
///   `isStale` when a refresh failed and the cached reading is shown.
/// - `requestAccess()` → `{access}`; shows the When-In-Use prompt (`userActionMethods`).
/// The network is only touched at most every 20 minutes per place and unit system; the last result is cached.
final class WeatherCapability: WidgetCapability, @unchecked Sendable {
    static let name = "weather.current"
    static let version = 1
    static let permission: WidgetPackageCapability? = .location
    static let runsOnlyWhileDashboardVisible = true
    static let userActionMethods: Set<String> = ["requestAccess"]
    static let minimumRefreshInterval: TimeInterval = 20 * 60
    static let hourlyCount = 12

    private struct CacheEntry {
        var key: String
        var fetchedAt: Date
        var payload: [String: JSONValue]
    }

    private let locator: any WeatherLocating
    private let fetcher: any WeatherFetching
    private let clock: @Sendable () -> Date
    private let lock = NSLock()
    static let maximumCacheEntries = 8
    static let maximumCityEntries = 32
    private var cache: [String: CacheEntry] = [:]
    private var inFlight: [String: Task<JSONValue, Never>] = [:]
    /// Cache key of the last device-location reading per unit system, for the stale fallback when location fails.
    private var lastDeviceKey: [String: String] = [:]
    private var cityCache: [String: WeatherPlace] = [:]
    private var cityOrder: [String] = []

    init(
        locator: any WeatherLocating,
        fetcher: any WeatherFetching = OpenMeteoFetcher(),
        clock: @escaping @Sendable () -> Date = Date.init
    ) {
        self.locator = locator
        self.fetcher = fetcher
        self.clock = clock
    }

    func start() async {}
    func stop() async {}

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "snapshot":
            let city = (arguments["city"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let units = WeatherUnits(rawValue: arguments["units"]?.stringValue ?? "") ?? .metric
            return await snapshot(city: String(city.prefix(80)), units: units)
        case "requestAccess":
            let access = await locator.requestAccess()
            return .object(["access": .string(access.rawValue)])
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    // MARK: Snapshot

    func snapshot(city: String, units: WeatherUnits) async -> JSONValue {
        let place: WeatherPlace
        if !city.isEmpty {
            do {
                guard let found = try await resolvedCity(city) else { return Self.status("notFound") }
                place = found
            } catch {
                return Self.status(Self.isConnectivityError(error) ? "offline" : "notFound")
            }
        } else {
            var access = await locator.access()
            if access == .notDetermined { access = await locator.requestAccess() }
            switch access {
            case .notDetermined: return Self.status("needsLocation")
            case .denied: return Self.status("denied")
            case .authorized:
                guard let current = await locator.currentPlace() else {
                    // Only the last device-location reading may be shown stale; never another place's weather.
                    let known = lock.withLock { lastDeviceKey[units.rawValue] }
                    if let known, let stale = cachedPayload(forKey: known, stale: true) { return stale }
                    return Self.status("offline")
                }
                place = current
                let deviceKey = Self.cacheKey(place: current, units: units)
                lock.withLock { lastDeviceKey[units.rawValue] = deviceKey }
            }
        }
        let key = Self.cacheKey(place: place, units: units)
        if let cached = freshCache(for: key) { return .object(cached) }
        // Concurrent callers for the same place and units share one request.
        let task: Task<JSONValue, Never> = lock.withLock {
            if let running = inFlight[key] { return running }
            let created = Task<JSONValue, Never> { [self] in
                let result = await load(place: place, units: units, key: key)
                lock.withLock { _ = inFlight.removeValue(forKey: key) }
                return result
            }
            inFlight[key] = created
            return created
        }
        return await task.value
    }

    private func load(place: WeatherPlace, units: WeatherUnits, key: String) async -> JSONValue {
        do {
            let url = try Self.forecastURL(place: place, units: units)
            let data = try await fetcher.data(from: url)
            let now = clock()
            let payload = try Self.parse(data, place: place, units: units, fetchedAt: now)
            lock.withLock { store(CacheEntry(key: key, fetchedAt: now, payload: payload)) }
            return .object(payload)
        } catch {
            return cachedPayload(forKey: key, stale: true) ?? Self.status("offline")
        }
    }

    /// Caller holds the lock. Keeps at most `maximumCacheEntries`, dropping the oldest reading.
    private func store(_ entry: CacheEntry) {
        cache[entry.key] = entry
        while cache.count > Self.maximumCacheEntries,
              let oldest = cache.values.min(by: { $0.fetchedAt < $1.fetchedAt }) {
            cache.removeValue(forKey: oldest.key)
        }
    }

    private func resolvedCity(_ city: String) async throws -> WeatherPlace? {
        let key = city.lowercased()
        if let known = lock.withLock({ cityCache[key] }) { return known }
        guard let place = try await locator.place(forCity: city) else { return nil }
        lock.withLock {
            if cityCache[key] == nil { cityOrder.append(key) }
            cityCache[key] = place
            while cityOrder.count > Self.maximumCityEntries {
                cityCache.removeValue(forKey: cityOrder.removeFirst())
            }
        }
        return place
    }

    private func freshCache(for key: String) -> [String: JSONValue]? {
        lock.withLock {
            guard let entry = cache[key],
                  clock().timeIntervalSince(entry.fetchedAt) < Self.minimumRefreshInterval,
                  clock() >= entry.fetchedAt else { return nil }
            return entry.payload
        }
    }

    private func cachedPayload(forKey key: String, stale: Bool) -> JSONValue? {
        lock.withLock {
            guard let entry = cache[key] else { return nil }
            var payload = entry.payload
            payload["isStale"] = .bool(stale)
            return .object(payload)
        }
    }

    /// True for "no usable network" errors (as opposed to "the city does not exist").
    static func isConnectivityError(_ error: Error) -> Bool {
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet, .timedOut, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
                 .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff, .secureConnectionFailed:
                return true
            default: return false
            }
        }
        if let clError = error as? CLError { return clError.code == .network }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorNotConnectedToInternet
    }

    static func status(_ value: String) -> JSONValue { .object(["status": .string(value)]) }

    static func cacheKey(place: WeatherPlace, units: WeatherUnits) -> String {
        String(format: "%.2f,%.2f,%@", place.latitude, place.longitude, units.rawValue)
    }

    // MARK: Open-Meteo

    static func forecastURL(place: WeatherPlace, units: WeatherUnits) throws -> URL {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", place.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", place.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m,is_day"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "forecast_hours", value: String(hourlyCount + 1)),
            URLQueryItem(name: "forecast_days", value: "1"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "temperature_unit", value: units == .metric ? "celsius" : "fahrenheit"),
            URLQueryItem(name: "wind_speed_unit", value: units == .metric ? "kmh" : "mph")
        ]
        guard let url = components?.url else { throw URLError(.badURL) }
        return url
    }

    enum ParseError: Error { case invalid }

    /// Turns an Open-Meteo response into the capability payload. Throws on a response without current data.
    static func parse(_ data: Data, place: WeatherPlace, units: WeatherUnits, fetchedAt: Date) throws -> [String: JSONValue] {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data),
              let current = root["current"],
              let temperature = current["temperature_2m"]?.doubleValue, temperature.isFinite,
              let code = current["weather_code"]?.doubleValue else { throw ParseError.invalid }
        let isDay = (current["is_day"]?.doubleValue ?? 1) != 0
        let condition = WeatherCondition.describe(code: Int(code), isDay: isDay)

        func number(_ value: Double?) -> JSONValue { value.map { .number($0.rounded()) } ?? .null }
        let currentTime = current["time"]?.doubleValue ?? fetchedAt.timeIntervalSince1970
        // The current hour is the latest hourly stamp not after the current time (current.time is rounded to
        // 15 minutes, hourly stamps are on the hour), so :45 past the hour still keeps the running hour.
        var currentHourTime: Double?
        if case .array(let allTimes)? = root["hourly"]?["time"] {
            currentHourTime = allTimes.compactMap(\.doubleValue).filter { $0 <= currentTime + 1 }.max()
        }

        var hourly: [JSONValue] = []
        if case .array(let times)? = root["hourly"]?["time"],
           case .array(let temps)? = root["hourly"]?["temperature_2m"],
           case .array(let codes)? = root["hourly"]?["weather_code"] {
            let days: [JSONValue]
            if case .array(let values)? = root["hourly"]?["is_day"] { days = values } else { days = [] }
            for index in 0..<min(times.count, temps.count, codes.count) {
                guard let time = times[index].doubleValue, let temp = temps[index].doubleValue, temp.isFinite,
                      let hourCode = codes[index].doubleValue,
                      time >= (currentHourTime ?? currentTime) else { continue }
                let hourDay = index < days.count ? (days[index].doubleValue ?? 1) != 0 : true
                var offset = Double(root["utc_offset_seconds"]?.doubleValue ?? 0)
                if !offset.isFinite { offset = 0 }
                let hour = Int(((time + offset) / 3_600).truncatingRemainder(dividingBy: 24))
                hourly.append(.object([
                    "t": .number(time),
                    "hour": .string(String(format: "%02d", hour)),
                    "temperature": .number(temp.rounded()),
                    "symbol": .string(WeatherCondition.describe(code: Int(hourCode), isDay: hourDay).symbol),
                    "code": .number(hourCode),
                    "isCurrent": .bool(time == currentHourTime)
                ]))
                if hourly.count == hourlyCount { break }
            }
        }

        var payload: [String: JSONValue] = [
            "status": .string("ok"),
            "place": .string(place.name),
            "units": .string(units.rawValue),
            "temperature": .number(temperature.rounded()),
            "feelsLike": number(current["apparent_temperature"]?.doubleValue),
            "windSpeed": number(current["wind_speed_10m"]?.doubleValue),
            "humidity": number(current["relative_humidity_2m"]?.doubleValue),
            "code": .number(code),
            "symbol": .string(condition.symbol),
            "condition": .string(condition.name),
            "group": .string(condition.group.rawValue),
            "isDay": .bool(isDay),
            "hourly": .array(hourly),
            "fetchedAt": .number(fetchedAt.timeIntervalSince1970.rounded()),
            "isStale": .bool(false)
        ]
        if case .array(let highs)? = root["daily"]?["temperature_2m_max"], let high = highs.first?.doubleValue {
            payload["high"] = .number(high.rounded())
        }
        if case .array(let lows)? = root["daily"]?["temperature_2m_min"], let low = lows.first?.doubleValue {
            payload["low"] = .number(low.rounded())
        }
        return payload
    }
}
