import Foundation
import MacMaxxingCore
import os

enum CatalogEndpoints {
    static let defaultBase = URL(string: "https://aliozzkkan.github.io/macmaxxing-widgets/")!

    /// The catalog base is fixed; only DEBUG builds can override it through `widgetCatalogBaseURL`.
    static var base: URL {
        #if DEBUG
        if let text = UserDefaults.standard.string(forKey: "widgetCatalogBaseURL"),
           let url = URL(string: text), url.scheme?.lowercased() == "https" {
            return url
        }
        #endif
        return defaultBase
    }
}

extension Notification.Name {
    static let macMaxxingWidgetCatalogDidChange = Notification.Name("macMaxxingWidgetCatalogDidChange")
}

enum CatalogClientError: Error, Equatable, Sendable {
    case network
    case httpStatus(Int)
    case tooLarge
    case redirectNotAllowed
    case rejected(CatalogError)
    case cacheWriteFailed
    case digestMismatch
    case byteCountMismatch
    case insecureURL
}

enum CatalogRefreshResult: Equatable, Sendable {
    case updated
    case notModified
    case failed(CatalogClientError)
}

struct WidgetCatalogSnapshot: Equatable, Sendable {
    let index: WidgetCatalogIndex
    let revocations: WidgetRevocationList?
    let fetchedAt: Date
    /// `true` while the last refresh failed or none has succeeded yet since launch (the data comes from the cache).
    let isStale: Bool
}

protocol WidgetCatalogRefreshing: Sendable {
    func refreshIndex() async -> CatalogRefreshResult
    func refreshRevocations() async -> CatalogRefreshResult
}

actor WidgetCatalogClient: WidgetCatalogRefreshing {
    static let maximumIndexBytes = 1_024 * 1_024
    static let maximumSignatureBytes = 1_024

    private let baseURL: URL
    private let session: URLSession
    private let cache: WidgetCatalogCache
    private let trusted: [String: Data]
    private let now: @Sendable () -> Date

    private var loaded = false
    private var index: WidgetCatalogIndex?
    private var indexETag: String?
    private var indexFetchedAt: Date?
    private var indexStale = true
    private var revocations: WidgetRevocationList?
    private var revocationETag: String?

    init(
        baseURL: URL = CatalogEndpoints.base,
        session: URLSession,
        cache: WidgetCatalogCache,
        trusted: [String: Data] = CatalogTrust.publicKeys,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.baseURL = baseURL
        self.session = session
        self.cache = cache
        self.trusted = trusted
        self.now = now
    }

    func snapshot() -> WidgetCatalogSnapshot? {
        loadCacheIfNeeded()
        guard let index else { return nil }
        return WidgetCatalogSnapshot(index: index, revocations: revocations,
                                     fetchedAt: indexFetchedAt ?? now(), isStale: indexStale)
    }

    /// The last good revocation list (cache or network), available even before an index exists; nil when none is known.
    func currentRevocations() -> WidgetRevocationList? {
        loadCacheIfNeeded()
        return revocations
    }

    func refreshIndex() async -> CatalogRefreshResult {
        loadCacheIfNeeded()
        let result = await refresh(.index)
        switch result {
        case .updated, .notModified: indexStale = false
        case .failed: indexStale = true
        }
        if result == .updated || result == .notModified { indexFetchedAt = now() }
        if result == .updated { NotificationCenter.default.post(name: .macMaxxingWidgetCatalogDidChange, object: nil) }
        return result
    }

    func refreshRevocations() async -> CatalogRefreshResult {
        loadCacheIfNeeded()
        let result = await refresh(.revocations)
        if result == .updated { NotificationCenter.default.post(name: .macMaxxingWidgetCatalogDidChange, object: nil) }
        return result
    }

    /// Fetches the package bytes for `entry` and checks them against the signed index values.
    func download(_ entry: WidgetCatalogEntry) async throws -> Data {
        let url: URL
        do { url = try entry.packageURL(base: baseURL) } catch { throw CatalogClientError.insecureURL }
        let response = try await fetch(url, maximumBytes: WidgetPackageV2Validator.maximumEnvelopeBytes, etag: nil)
        guard response.status == 200 else { throw CatalogClientError.httpStatus(response.status) }
        guard response.data.count == entry.byteCount else { throw CatalogClientError.byteCountMismatch }
        guard WidgetPackageStore.sha256(response.data) == entry.sha256.lowercased() else {
            throw CatalogClientError.digestMismatch
        }
        return response.data
    }

    // MARK: - Refresh

    private func refresh(_ kind: WidgetCatalogCache.Kind) async -> CatalogRefreshResult {
        let currentETag = kind == .index ? indexETag : revocationETag
        let hasCopy = kind == .index ? index != nil : revocations != nil
        do {
            let dataURL = baseURL.appendingPathComponent(kind.dataName)
            let first = try await fetch(dataURL, maximumBytes: Self.maximumIndexBytes, etag: hasCopy ? currentETag : nil)
            if first.status == 304 {
                guard hasCopy else { return .failed(.httpStatus(304)) }
                return .notModified
            }
            guard first.status == 200 else { return .failed(.httpStatus(first.status)) }
            let signatureURL = baseURL.appendingPathComponent(kind.signatureName)
            let second = try await fetch(signatureURL, maximumBytes: Self.maximumSignatureBytes, etag: nil)
            guard second.status == 200 else { return .failed(.httpStatus(second.status)) }

            let stored = WidgetCatalogCache.Stored(data: first.data, signature: second.data, etag: first.etag)
            switch kind {
            case .index:
                let verifier = CatalogVerifier(trusted: trusted, lastSequence: index?.sequence ?? 0)
                let verified = try verifier.verifiedIndex(data: first.data, signatureBase64: second.data)
                // Verified data goes live first: a failing disk must never keep an older list in force.
                index = verified
                indexETag = first.etag
                if !storeBestEffort(stored, kind: kind) { indexETag = nil }
            case .revocations:
                let verifier = CatalogVerifier(trusted: trusted, lastSequence: revocations?.sequence ?? 0)
                let verified = try verifier.verifiedRevocations(data: first.data, signatureBase64: second.data)
                // Verified data goes live first: a revocation must take effect even if the disk write fails.
                revocations = verified
                revocationETag = first.etag
                if !storeBestEffort(stored, kind: kind) { revocationETag = nil }
            }
            return .updated
        } catch let error as CatalogError {
            return .failed(.rejected(error))
        } catch let error as CatalogClientError {
            return .failed(error)
        } catch {
            return .failed(.network)
        }
    }

    /// Writes the cache copy; on failure logs it and returns false so the caller drops the ETag
    /// (the next refresh then refetches instead of trusting a copy that never reached the disk).
    private func storeBestEffort(_ stored: WidgetCatalogCache.Stored, kind: WidgetCatalogCache.Kind) -> Bool {
        do {
            try cache.store(stored, kind: kind)
            return true
        } catch {
            Logger(subsystem: "app.macmaxxing", category: "WidgetCatalog")
                .error("Catalog cache write failed (\(kind.dataName, privacy: .public)): \(String(describing: error), privacy: .public)")
            return false
        }
    }

    private func loadCacheIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let stored = cache.load(.index),
           let verified = try? CatalogVerifier(trusted: trusted, lastSequence: 0)
               .verifiedIndex(data: stored.data, signatureBase64: stored.signature) {
            index = verified
            indexETag = stored.etag
            indexFetchedAt = cache.fetchedAt(.index)
        }
        if let stored = cache.load(.revocations),
           let verified = try? CatalogVerifier(trusted: trusted, lastSequence: 0)
               .verifiedRevocations(data: stored.data, signatureBase64: stored.signature) {
            revocations = verified
            revocationETag = stored.etag
        }
    }

    // MARK: - Transport

    private struct FetchResponse {
        let status: Int
        let data: Data
        let etag: String?
    }

    private func fetch(_ url: URL, maximumBytes: Int, etag: String?) async throws -> FetchResponse {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
            throw CatalogClientError.insecureURL
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let guardian = RedirectGuard(host: host)
        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: guardian)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse else { throw CatalogClientError.network }
            if guardian.wasBlocked { throw CatalogClientError.redirectNotAllowed }
            guard http.url?.scheme?.lowercased() == "https", http.url?.host?.lowercased() == host else {
                throw CatalogClientError.redirectNotAllowed
            }
            let eTag = http.value(forHTTPHeaderField: "ETag")
            guard (200..<300).contains(http.statusCode) else {
                return FetchResponse(status: http.statusCode, data: Data(), etag: eTag)
            }
            guard response.expectedContentLength <= maximumBytes else { throw CatalogClientError.tooLarge }
            var data = Data()
            for try await byte in bytes {
                guard data.count < maximumBytes else { throw CatalogClientError.tooLarge }
                data.append(byte)
            }
            return FetchResponse(status: http.statusCode, data: data, etag: eTag)
        } catch let error as CatalogClientError {
            throw error
        } catch {
            if guardian.wasBlocked { throw CatalogClientError.redirectNotAllowed }
            throw CatalogClientError.network
        }
    }
}

/// Allows redirects only to https on the original host.
private final class RedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let host: String
    private let lock = NSLock()
    private var blocked = false

    init(host: String) { self.host = host }

    var wasBlocked: Bool { lock.lock(); defer { lock.unlock() }; return blocked }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let url = request.url, url.scheme?.lowercased() == "https",
              url.host?.lowercased() == host, url.port == nil || url.port == 443 else {
            lock.lock(); blocked = true; lock.unlock()
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
