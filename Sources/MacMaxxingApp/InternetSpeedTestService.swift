import Foundation
import MacMaxxingCore
import WebKit

@MainActor
final class InternetSpeedTestService {
    typealias Measurement = @MainActor (@escaping @MainActor (Double) -> Void) async throws -> InternetSpeedMeasurement
    private static let automaticInterval: TimeInterval = 30 * 60

    private(set) var latestMeasurement: InternetSpeedMeasurement?
    private(set) var isTesting = false
    private(set) var currentDownloadMbps: Double?
    private(set) var lastError: String?
    var onStateChange: (() -> Void)?
    var onProgress: (() -> Void)?

    private var testTask: Task<Void, Never>?
    private var generation = UUID()
    private let measure: Measurement
    private let storageURL: URL?

    init(measure: Measurement? = nil, storageURL: URL? = InternetSpeedTestService.defaultStorageURL) {
        self.measure = measure ?? { try await InternetSpeedTestEngine.measure(onProgress: $0) }
        self.storageURL = storageURL
        latestMeasurement = Self.loadMeasurement(from: storageURL)
    }

    var shouldRunAutomatically: Bool {
        guard !isTesting else { return false }
        guard let latestMeasurement else { return true }
        return Date().timeIntervalSince(latestMeasurement.timestamp) >= Self.automaticInterval
    }

    func start() {
        guard !isTesting else { return }

        generation = UUID()
        let ticket = generation
        isTesting = true
        currentDownloadMbps = nil
        lastError = nil
        let measure = measure
        testTask = Task { [weak self] in
            guard let self, self.generation == ticket, !Task.isCancelled else { return }
            defer {
                if self.generation == ticket {
                    self.isTesting = false
                    self.testTask = nil
                    self.onStateChange?()
                }
            }
            do {
                let measurement = try await measure { [weak self] speedMbps in
                    guard let self, self.generation == ticket, self.isTesting,
                          speedMbps.isFinite, speedMbps > 0 else { return }
                    self.currentDownloadMbps = speedMbps
                    self.onProgress?()
                }
                guard self.generation == ticket, !Task.isCancelled else { return }
                guard Self.isValid(measurement) else { throw InternetSpeedTestError.badResponse }
                latestMeasurement = measurement
                currentDownloadMbps = measurement.downloadMbps
                Self.saveMeasurement(measurement, to: storageURL)
                lastError = nil
            } catch is CancellationError {
                return
            } catch {
                guard self.generation == ticket, !Task.isCancelled else { return }
                if (error as? URLError)?.code == .cancelled { return }
                lastError = error.localizedDescription
            }
        }
        // Store the task before notifying: a callback may cancel or restart it.
        onStateChange?()
    }

    func cancel() {
        generation = UUID()
        testTask?.cancel()
        testTask = nil
        isTesting = false
        currentDownloadMbps = nil
        onStateChange?()
    }

    nonisolated private static var defaultStorageURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("MacMaxxing", isDirectory: true)
            .appendingPathComponent("internet-speed.json")
    }

    private static func loadMeasurement(from storageURL: URL?) -> InternetSpeedMeasurement? {
        guard let storageURL,
              let data = try? BoundedFileReader.read(storageURL, maximumBytes: 1_024 * 1_024) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let value = try? decoder.decode(InternetSpeedMeasurement.self, from: data), Self.isValid(value) else { return nil }
        return value
    }

    private static func isValid(_ measurement: InternetSpeedMeasurement) -> Bool {
        measurement.downloadMbps.isFinite && measurement.downloadMbps > 0
            && measurement.durationSeconds.isFinite && measurement.durationSeconds > 0
            && measurement.bytesDownloaded >= 0 && measurement.timestamp.timeIntervalSince1970.isFinite
    }

    private static func saveMeasurement(_ measurement: InternetSpeedMeasurement, to storageURL: URL?) {
        guard let storageURL else { return }
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(measurement)
            try PrivateFileWriter.write(data, to: storageURL)
        } catch {
            // Hız sonucu ek bir kolaylıktır; diske yazılamaması uygulamayı durdurmamalıdır.
        }
    }
}

@MainActor
enum InternetSpeedTestEngine {
    private static let fastConfigurationURL = URL(
        string: "https://api.fast.com/netflix/speedtest/v2?https=true&token=YXNkZmFzZGxmbnNkYWZoYXNkZmhrYWxm&urlCount=3"
    )!
    private static let fallbackBytesPerStream = 8 * 1_024 * 1_024

    static func measure(onProgress: @escaping (Double) -> Void) async throws -> InternetSpeedMeasurement {
        do {
            return try await measureWithFastDotCom(onProgress: onProgress)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            if (error as? URLError)?.code == .cancelled { throw CancellationError() }
            return try await measureWithDirectProbe(onProgress: onProgress)
        }
    }

    private static func measureWithFastDotCom(
        onProgress: @escaping (Double) -> Void
    ) async throws -> InternetSpeedMeasurement {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 1_024, height: 768),
            configuration: configuration
        )
        defer { webView.stopLoading() }
        var request = URLRequest(url: URL(string: "https://fast.com")!)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        guard webView.load(request) != nil else {
            throw InternetSpeedTestError.couldNotStart
        }

        let clock = ContinuousClock()
        let start = clock.now
        while start.duration(to: clock.now) < .seconds(60) {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(200))

            do {
                let value = try await webView.evaluateJavaScript(
                    """
                    (() => {
                        const speedElement = document.querySelector('#speed-value');
                        const unitElement = document.querySelector('#speed-units');
                        const downloadedElement = document.querySelector('#down-mb-value');
                        return {
                            speed: Number(speedElement?.textContent) || 0,
                            unit: unitElement?.textContent?.trim() || 'Mbps',
                            downloadedMB: Number(downloadedElement?.textContent?.trim()) || 0,
                            succeeded: Boolean(speedElement?.classList.contains('succeeded'))
                        };
                    })()
                    """
                )

                guard let result = value as? [String: Any],
                      let speed = (result["speed"] as? NSNumber)?.doubleValue,
                      let unit = result["unit"] as? String else { continue }

                let speedMbps = convertToMbps(speed, unit: unit)
                if speedMbps.isFinite, speedMbps > 0 {
                    onProgress(speedMbps)
                }

                guard (result["succeeded"] as? NSNumber)?.boolValue == true,
                      speedMbps.isFinite, speedMbps > 0 else { continue }

                let duration = start.duration(to: clock.now).timeInterval
                let downloadedMB = (result["downloadedMB"] as? NSNumber)?.doubleValue ?? 0
                guard downloadedMB.isFinite, downloadedMB >= 0,
                      downloadedMB < Double(Int.max) / 1_000_000 else { throw InternetSpeedTestError.badResponse }
                return InternetSpeedMeasurement(
                    downloadMbps: speedMbps,
                    source: "Fast.com",
                    bytesDownloaded: Int(downloadedMB * 1_000_000),
                    durationSeconds: duration
                )
            } catch {
                try Task.checkCancellation()
                // Sayfa yüklenirken JavaScript hazır olmayabilir; genel süre dolana kadar yeniden dene.
            }
        }

        throw InternetSpeedTestError.timedOut
    }

    private static func measureWithDirectProbe(
        onProgress: @escaping (Double) -> Void
    ) async throws -> InternetSpeedMeasurement {
        do {
            let targets = try await fetchFastTargets()
            let result = try await downloadInParallel(from: Array(targets.prefix(2)))
            onProgress(result.megabitsPerSecond)
            return InternetSpeedMeasurement(
                downloadMbps: result.megabitsPerSecond,
                source: L10n.tr("FAST yedek ölçüm"),
                bytesDownloaded: result.bytes,
                durationSeconds: result.duration
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            if (error as? URLError)?.code == .cancelled { throw CancellationError() }
            let url = URL(string: "https://speed.cloudflare.com/__down?bytes=\(fallbackBytesPerStream)")!
            let result = try await timedDownload(from: url, range: nil)
            onProgress(result.megabitsPerSecond)
            return InternetSpeedMeasurement(
                downloadMbps: result.megabitsPerSecond,
                source: L10n.tr("Cloudflare yedek ölçüm"),
                bytesDownloaded: result.bytes,
                durationSeconds: result.duration
            )
        }
    }

    static func fetchFastTargets(configurationURL: URL = fastConfigurationURL,
                                 configuration: URLSessionConfiguration = .ephemeral) async throws -> [URL] {
        var request = URLRequest(url: configurationURL)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let result = try await BoundedHTTPReader.read(request, maximumBytes: 1_024 * 1_024,
            timeout: 15, configuration: configuration)
        let configuration = try JSONDecoder().decode(FastConfiguration.self, from: result.data)
        let targets = configuration.targets.compactMap { URL(string: $0.url) }
            .filter { $0.scheme?.lowercased() == "https" }
        guard !targets.isEmpty else { throw InternetSpeedTestError.noTargets }
        return targets
    }

    private static func downloadInParallel(from targets: [URL]) async throws -> DownloadResult {
        guard !targets.isEmpty else { throw InternetSpeedTestError.noTargets }
        let clock = ContinuousClock()
        let start = clock.now
        let totalBytes = try await withThrowingTaskGroup(of: Int.self) { group in
            for target in targets {
                group.addTask {
                    let result = try await timedDownload(
                        from: target,
                        range: 0..<fallbackBytesPerStream
                    )
                    return result.bytes
                }
            }
            var bytes = 0
            for try await count in group { bytes += count }
            return bytes
        }
        let duration = start.duration(to: clock.now).timeInterval
        guard duration > 0, totalBytes > 0 else { throw InternetSpeedTestError.emptyDownload }
        return DownloadResult(bytes: totalBytes, duration: duration)
    }

    static func timedDownload(from url: URL, range: Range<Int>?,
                              configuration: URLSessionConfiguration = .ephemeral) async throws -> DownloadResult {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let range {
            request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        }
        let clock = ContinuousClock()
        let start = clock.now
        let result = try await BoundedHTTPReader.read(request,
            maximumBytes: range?.count ?? fallbackBytesPerStream, timeout: 30,
            mode: .countedPrefix, configuration: configuration)
        let duration = start.duration(to: clock.now).timeInterval
        guard result.byteCount > 0, duration > 0 else { throw InternetSpeedTestError.emptyDownload }
        return DownloadResult(bytes: result.byteCount, duration: duration)
    }

    private static func convertToMbps(_ value: Double, unit: String) -> Double {
        switch unit {
        case "Gbps": return value * 1_000
        case "Kbps": return value / 1_000
        case "Bps": return value / 1_000_000
        default: return value
        }
    }
}

private struct FastConfiguration: Decodable {
    let targets: [FastTarget]
}

private struct FastTarget: Decodable {
    let url: String
}

struct DownloadResult {
    let bytes: Int
    let duration: TimeInterval

    var megabitsPerSecond: Double {
        (Double(bytes) * 8) / duration / 1_000_000
    }
}

private enum InternetSpeedTestError: LocalizedError {
    case noTargets
    case badResponse
    case emptyDownload
    case couldNotStart
    case timedOut

    var errorDescription: String? {
        switch self {
        case .noTargets: return L10n.tr("Hız testi sunucusu bulunamadı.")
        case .badResponse: return L10n.tr("Hız testi sunucusu geçersiz yanıt verdi.")
        case .emptyDownload: return L10n.tr("Hız testi veri indiremedi.")
        case .couldNotStart: return L10n.tr("Fast.com testi başlatılamadı.")
        case .timedOut: return L10n.tr("Fast.com testi zaman aşımına uğradı.")
        }
    }
}

private extension Duration {
    var timeInterval: TimeInterval {
        let parts = components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }
}
