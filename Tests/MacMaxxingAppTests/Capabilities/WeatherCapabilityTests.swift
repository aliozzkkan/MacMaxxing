import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

private final class FakeLocator: WeatherLocating, @unchecked Sendable {
    var accessValue: WeatherLocationAccess = .authorized
    var requested = 0
    var place: WeatherPlace? = WeatherPlace(latitude: 41.01, longitude: 28.97, name: "İstanbul")
    var cities: [String: WeatherPlace] = ["Ankara": WeatherPlace(latitude: 39.93, longitude: 32.85, name: "Ankara")]
    var geocodes = 0
    var cityError: Error?
    var locationFails = false

    func access() async -> WeatherLocationAccess { accessValue }
    func requestAccess() async -> WeatherLocationAccess {
        requested += 1
        return accessValue
    }
    func currentPlace() async -> WeatherPlace? { locationFails ? nil : place }
    func place(forCity city: String) async throws -> WeatherPlace? {
        geocodes += 1
        if let cityError { throw cityError }
        return cities[city]
    }
}

private final class FakeFetcher: WeatherFetching, @unchecked Sendable {
    var responses: [Result<Data, Error>] = []
    var urls: [URL] = []
    func data(from url: URL) async throws -> Data {
        urls.append(url)
        guard !responses.isEmpty else { throw URLError(.notConnectedToInternet) }
        return try responses.count > 1 ? responses.removeFirst().get() : responses[0].get()
    }
}

private final class MutableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date
    init(_ value: Date) { self.value = value }
    var now: Date { lock.withLock { value } }
    func advance(_ seconds: TimeInterval) { lock.withLock { value = value.addingTimeInterval(seconds) } }
}

final class WeatherCapabilityTests: LocalizedTestCase {
    private static let start = Date(timeIntervalSince1970: 1_790_000_000)

    /// A trimmed Open-Meteo answer (`timeformat=unixtime`, `utc_offset_seconds` 10800 = Istanbul).
    private static func sample(temperature: Double = 21.4, code: Int = 2, currentOffset: Int = 0) -> Data {
        let base = 1_790_000_000
        let times = (0..<13).map { String(base + $0 * 3600) }.joined(separator: ",")
        let temps = (0..<13).map { String(20 - $0 / 3) }.joined(separator: ",")
        let codes = (0..<13).map { $0 == 4 ? "61" : "2" }.joined(separator: ",")
        let days = (0..<13).map { _ in "1" }.joined(separator: ",")
        return Data("""
        {"utc_offset_seconds":10800,
         "current":{"time":\(base + currentOffset),"temperature_2m":\(temperature),"apparent_temperature":18.6,"relative_humidity_2m":58,"weather_code":\(code),"wind_speed_10m":13.7,"is_day":1},
         "hourly":{"time":[\(times)],"temperature_2m":[\(temps)],"weather_code":[\(codes)],"is_day":[\(days)]},
         "daily":{"temperature_2m_max":[24.2],"temperature_2m_min":[14.6]}}
        """.utf8)
    }

    private func capability(
        locator: FakeLocator = FakeLocator(), fetcher: FakeFetcher = FakeFetcher(), clock: MutableClock = MutableClock(WeatherCapabilityTests.start)
    ) -> WeatherCapability {
        WeatherCapability(locator: locator, fetcher: fetcher, clock: { clock.now })
    }

    // MARK: WMO mapping

    func testIdentityAndConsentCategory() {
        XCTAssertEqual(WeatherCapability.name, "weather.current")
        XCTAssertEqual(WeatherCapability.version, 1)
        XCTAssertEqual(WeatherCapability.permission, .location)
        XCTAssertTrue(WidgetPackageCapability.location.isSensitive)
        XCTAssertEqual(WeatherCapability.minimumRefreshInterval, 20 * 60)
    }

    func testEveryDocumentedWMOCodeHasASymbolAndATurkishName() {
        let codes = [0, 1, 2, 3, 45, 48, 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 71, 73, 75, 77, 80, 81, 82, 85, 86, 95, 96, 99]
        for code in codes {
            let condition = WeatherCondition.describe(code: code)
            XCTAssertFalse(condition.name.isEmpty, "\(code)")
            XCTAssertNotEqual(condition.group, .unknown, "\(code)")
            XCTAssertNotNil(NSImage(systemSymbolName: condition.symbol, accessibilityDescription: nil), "\(code): \(condition.symbol)")
        }
    }

    func testWMOMappingExamples() {
        XCTAssertEqual(WeatherCondition.describe(code: 0), WeatherCondition(symbol: "sun.max", name: "Açık", group: .clear))
        XCTAssertEqual(WeatherCondition.describe(code: 0, isDay: false).symbol, "moon.stars")
        XCTAssertEqual(WeatherCondition.describe(code: 2).name, "Parçalı bulutlu")
        XCTAssertEqual(WeatherCondition.describe(code: 2, isDay: false).symbol, "cloud.moon")
        XCTAssertEqual(WeatherCondition.describe(code: 3).symbol, "cloud")
        XCTAssertEqual(WeatherCondition.describe(code: 45).name, "Sisli")
        XCTAssertEqual(WeatherCondition.describe(code: 63), WeatherCondition(symbol: "cloud.rain", name: "Yağmur", group: .rain))
        XCTAssertEqual(WeatherCondition.describe(code: 65).symbol, "cloud.heavyrain")
        XCTAssertEqual(WeatherCondition.describe(code: 73).group, .snow)
        XCTAssertEqual(WeatherCondition.describe(code: 95).name, "Gök gürültülü fırtına")
        XCTAssertEqual(WeatherCondition.describe(code: 99).symbol, "cloud.bolt.rain")
        XCTAssertEqual(WeatherCondition.describe(code: 1234), WeatherCondition(symbol: "cloud", name: "Bilinmiyor", group: .unknown))
        XCTAssertTrue(WeatherCondition.Group.rain.isPrecipitation)
        XCTAssertFalse(WeatherCondition.Group.cloudy.isPrecipitation)
    }

    // MARK: Parsing and request

    func testForecastURLAsksOpenMeteoForTheDocumentedFieldsAndUnits() throws {
        let place = WeatherPlace(latitude: 41.01, longitude: 28.97, name: "x")
        let metric = try WeatherCapability.forecastURL(place: place, units: .metric)
        XCTAssertEqual(metric.host, "api.open-meteo.com")
        XCTAssertEqual(metric.path, "/v1/forecast")
        let items = URLComponents(url: metric, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        XCTAssertEqual(value("latitude"), "41.0100")
        XCTAssertEqual(value("temperature_unit"), "celsius")
        XCTAssertEqual(value("wind_speed_unit"), "kmh")
        XCTAssertEqual(value("forecast_hours"), "13")
        XCTAssertEqual(value("timeformat"), "unixtime")
        XCTAssertTrue(value("current")?.contains("apparent_temperature") == true)
        let imperial = try WeatherCapability.forecastURL(place: place, units: .imperial)
        let imperialItems = URLComponents(url: imperial, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(imperialItems.first { $0.name == "temperature_unit" }?.value, "fahrenheit")
        XCTAssertEqual(imperialItems.first { $0.name == "wind_speed_unit" }?.value, "mph")
    }

    func testParseBuildsCurrentHourlyAndDailyFields() throws {
        let place = WeatherPlace(latitude: 0, longitude: 0, name: "İstanbul")
        let payload = try WeatherCapability.parse(Self.sample(), place: place, units: .metric, fetchedAt: Self.start)
        XCTAssertEqual(payload["status"], .string("ok"))
        XCTAssertEqual(payload["place"], .string("İstanbul"))
        XCTAssertEqual(payload["temperature"], .number(21))
        XCTAssertEqual(payload["feelsLike"], .number(19))
        XCTAssertEqual(payload["windSpeed"], .number(14))
        XCTAssertEqual(payload["humidity"], .number(58))
        XCTAssertEqual(payload["symbol"], .string("cloud.sun"))
        XCTAssertEqual(payload["condition"], .string("Parçalı bulutlu"))
        XCTAssertEqual(payload["high"], .number(24))
        XCTAssertEqual(payload["low"], .number(15))
        guard case .array(let hourly)? = payload["hourly"] else { return XCTFail("no hourly") }
        XCTAssertEqual(hourly.count, 12)
        XCTAssertEqual(hourly[0]["temperature"], .number(20))
        XCTAssertEqual(hourly[4]["symbol"], .string("cloud.drizzle"))
        // 1_790_000_000 is 14:13 UTC; the +3 h offset gives local hour 17.
        XCTAssertEqual(hourly[0]["hour"], .string("17"))
    }

    func testParseRejectsAnswersWithoutCurrentData() {
        let place = WeatherPlace(latitude: 0, longitude: 0, name: "x")
        XCTAssertThrowsError(try WeatherCapability.parse(Data("{}".utf8), place: place, units: .metric, fetchedAt: Self.start))
        XCTAssertThrowsError(try WeatherCapability.parse(Data("not json".utf8), place: place, units: .metric, fetchedAt: Self.start))
    }

    // MARK: Snapshot behaviour

    func testSnapshotUsesDeviceLocationAndCachesForTwentyMinutes() async throws {
        let fetcher = FakeFetcher()
        fetcher.responses = [.success(Self.sample())]
        let clock = MutableClock(Self.start)
        let weather = capability(fetcher: fetcher, clock: clock)

        let first = try await weather.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(first["status"], .string("ok"))
        XCTAssertEqual(first["place"], .string("İstanbul"))
        XCTAssertEqual(fetcher.urls.count, 1)

        clock.advance(19 * 60)
        _ = try await weather.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(fetcher.urls.count, 1, "within 20 minutes the cache answers")

        clock.advance(2 * 60)
        _ = try await weather.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(fetcher.urls.count, 2, "after 20 minutes the network is used again")
    }

    func testChangingUnitsBypassesTheCacheOfAnotherUnitSystem() async throws {
        let fetcher = FakeFetcher()
        fetcher.responses = [.success(Self.sample())]
        let weather = capability(fetcher: fetcher)
        _ = try await weather.invoke(method: "snapshot", arguments: .object(["units": .string("metric")]))
        let imperial = try await weather.invoke(method: "snapshot", arguments: .object(["units": .string("imperial")]))
        XCTAssertEqual(fetcher.urls.count, 2)
        XCTAssertEqual(imperial["units"], .string("imperial"))
    }

    func testTypedCityWinsOverLocationAndIsGeocodedOnce() async throws {
        let locator = FakeLocator()
        locator.accessValue = .denied
        let fetcher = FakeFetcher()
        fetcher.responses = [.success(Self.sample())]
        let weather = capability(locator: locator, fetcher: fetcher)
        let reply = try await weather.invoke(method: "snapshot", arguments: .object(["city": .string("Ankara")]))
        XCTAssertEqual(reply["status"], .string("ok"))
        XCTAssertEqual(reply["place"], .string("Ankara"))
        XCTAssertEqual(locator.requested, 0, "a typed city never asks for location access")
        _ = try await weather.invoke(method: "snapshot", arguments: .object(["city": .string("Ankara")]))
        XCTAssertEqual(locator.geocodes, 1)
    }

    func testUnknownCityReportsNotFound() async throws {
        let weather = capability()
        let reply = try await weather.invoke(method: "snapshot", arguments: .object(["city": .string("Nowhereville")]))
        XCTAssertEqual(reply["status"], .string("notFound"))
    }

    func testLocationAccessStates() async throws {
        let locator = FakeLocator()
        locator.accessValue = .notDetermined
        let weather = capability(locator: locator)
        let asked = try await weather.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(locator.requested, 1, "the first snapshot shows the system prompt")
        XCTAssertEqual(asked["status"], .string("needsLocation"))

        locator.accessValue = .denied
        let denied = try await weather.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(denied["status"], .string("denied"))
        XCTAssertEqual(locator.requested, 1, "a refusal is not asked again")
    }

    func testNetworkFailureFallsBackToTheCachedReadingMarkedStale() async throws {
        let fetcher = FakeFetcher()
        fetcher.responses = [.success(Self.sample())]
        let clock = MutableClock(Self.start)
        let weather = capability(fetcher: fetcher, clock: clock)
        _ = try await weather.invoke(method: "snapshot", arguments: .object([:]))
        fetcher.responses = [.failure(URLError(.notConnectedToInternet))]
        clock.advance(30 * 60)
        let stale = try await weather.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(stale["status"], .string("ok"))
        XCTAssertEqual(stale["isStale"], .bool(true))
    }

    func testNetworkFailureWithoutCacheIsOffline() async throws {
        let fetcher = FakeFetcher()
        fetcher.responses = [.failure(URLError(.notConnectedToInternet))]
        let reply = try await capability(fetcher: fetcher).invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(reply["status"], .string("offline"))
    }

    func testMalformedAnswerIsTreatedAsAFailure() async throws {
        let fetcher = FakeFetcher()
        fetcher.responses = [.success(Data("{\"oops\":1}".utf8))]
        let reply = try await capability(fetcher: fetcher).invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(reply["status"], .string("offline"))
    }

    func testHourlyKeepsTheRunningHourAtFortyFiveMinutesPast() throws {
        let place = WeatherPlace(latitude: 0, longitude: 0, name: "x")
        let payload = try WeatherCapability.parse(
            Self.sample(currentOffset: 45 * 60), place: place, units: .metric, fetchedAt: Self.start
        )
        guard case .array(let hourly)? = payload["hourly"] else { return XCTFail("no hourly") }
        XCTAssertEqual(hourly[0]["t"], .number(1_790_000_000), "the running hour stays first")
        XCTAssertEqual(hourly[0]["isCurrent"], .bool(true))
        XCTAssertEqual(hourly[1]["t"], .number(1_790_003_600))
        XCTAssertEqual(hourly[1]["isCurrent"], .bool(false))
    }

    func testTwoPlacesDoNotEvictEachOther() async throws {
        let fetcher = FakeFetcher()
        fetcher.responses = [.success(Self.sample())]
        let locator = FakeLocator()
        let weather = capability(locator: locator, fetcher: fetcher)
        let ankara = JSONValue.object(["city": .string("Ankara")])
        _ = try await weather.invoke(method: "snapshot", arguments: ankara)
        _ = try await weather.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(fetcher.urls.count, 2)
        _ = try await weather.invoke(method: "snapshot", arguments: ankara)
        _ = try await weather.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(fetcher.urls.count, 2, "both places are still cached")
    }

    func testGeocodingWhileOfflineReportsOfflineNotNotFound() async throws {
        let locator = FakeLocator()
        locator.cityError = URLError(.notConnectedToInternet)
        let reply = try await capability(locator: locator).invoke(
            method: "snapshot", arguments: .object(["city": .string("Ankara")])
        )
        XCTAssertEqual(reply["status"], .string("offline"))
    }

    func testStaleFallbackNeverCrossesPlaces() async throws {
        let fetcher = FakeFetcher()
        fetcher.responses = [.success(Self.sample())]
        let locator = FakeLocator()
        let weather = capability(locator: locator, fetcher: fetcher)
        // Only Ankara is cached; the device location then fails.
        _ = try await weather.invoke(method: "snapshot", arguments: .object(["city": .string("Ankara")]))
        locator.locationFails = true
        let reply = try await weather.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(reply["status"], .string("offline"))

        // Once the device place has been read, a later location failure may show that same place as stale.
        locator.locationFails = false
        _ = try await weather.invoke(method: "snapshot", arguments: .object([:]))
        locator.locationFails = true
        let stale = try await weather.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(stale["status"], .string("ok"))
        XCTAssertEqual(stale["place"], .string("İstanbul"))
        XCTAssertEqual(stale["isStale"], .bool(true))
    }

    func testCacheIsBounded() async throws {
        let fetcher = FakeFetcher()
        fetcher.responses = [.success(Self.sample())]
        let locator = FakeLocator()
        let weather = capability(locator: locator, fetcher: fetcher)
        for index in 0..<(WeatherCapability.maximumCacheEntries + 3) {
            locator.cities["C\(index)"] = WeatherPlace(latitude: Double(index), longitude: 1, name: "C\(index)")
            _ = try await weather.invoke(method: "snapshot", arguments: .object(["city": .string("C\(index)")]))
        }
        XCTAssertEqual(fetcher.urls.count, WeatherCapability.maximumCacheEntries + 3)
    }

    func testRequestAccessAndUnknownMethod() async throws {
        let locator = FakeLocator()
        locator.accessValue = .authorized
        let weather = capability(locator: locator)
        let reply = try await weather.invoke(method: "requestAccess", arguments: .object([:]))
        XCTAssertEqual(reply["access"], .string("authorized"))
        XCTAssertTrue(WeatherCapability.userActionMethods.contains("requestAccess"))
        do {
            _ = try await weather.invoke(method: "nope", arguments: .null)
            XCTFail("unknown method must throw")
        } catch let error as WidgetCapabilityError {
            XCTAssertEqual(error, .unknownMethod("nope"))
        }
    }
}
