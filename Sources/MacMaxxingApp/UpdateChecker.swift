import MacMaxxingCore
import Foundation

struct UpdateState: Equatable {
    enum Status: Equatable {
        case idle
        case checking
        case upToDate
        case available
        case failed
        case permission, downloading, extracting, ready, installing, installed
    }

    var isBusy: Bool {
        [.checking, .downloading, .extracting, .installing].contains(status)
    }

    var status: Status
    var message: String
    static var idle: UpdateState { UpdateState(status: .idle, message: L10n.tr("Sparkle hazır")) }
    static var checking: UpdateState { UpdateState(status: .checking, message: L10n.tr("Kontrol ediliyor")) }
}

enum UpdateFeedAvailability: Equatable, Sendable {
    case available
    case unavailable(String)
}

enum UpdateFeedChecker {
    static let maximumFeedBytes = 2 * 1_024 * 1_024

    static func check(url: URL, configuration: URLSessionConfiguration = .ephemeral) async -> UpdateFeedAvailability {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = 8

        do {
            let result = try await BoundedHTTPReader.read(request, maximumBytes: maximumFeedBytes,
                timeout: 8, requireSuccess: false, configuration: configuration)
            return validate(data: result.data, statusCode: result.response.statusCode)
        } catch let error as URLError where error.code == .notConnectedToInternet {
            return .unavailable(L10n.tr("İnternet bağlantısı olmadığı için güncellemeler denetlenemedi"))
        } catch {
            return .unavailable(L10n.tr("Güncelleme sunucusuna şu anda ulaşılamıyor"))
        }
    }

    static func validate(data: Data, statusCode: Int) -> UpdateFeedAvailability {
        guard (200..<300).contains(statusCode) else {
            if statusCode == 404 {
                return .unavailable(L10n.tr("Güncelleme kanalı henüz yayınlanmamış"))
            }
            return .unavailable(L10n.tr("Güncelleme sunucusuna ulaşılamadı (HTTP \(statusCode))"))
        }

        guard data.count <= maximumFeedBytes,
              let contents = String(data: data, encoding: .utf8),
              contents.range(of: "<rss", options: .caseInsensitive) != nil else {
            return .unavailable(L10n.tr("Güncelleme sunucusu geçersiz yanıt verdi"))
        }

        return .available
    }
}
