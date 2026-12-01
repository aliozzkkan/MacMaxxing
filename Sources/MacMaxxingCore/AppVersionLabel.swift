import Foundation

/// Kullanıcıya gösterilen sürüm metni. `CFBundleShortVersionString` üç sayılı kalır
/// (yayın kontrolü ve paket uyumluluğu bunu karşılaştırır); ön sürüm durumu ayrı
/// `MacMaxxingReleaseChannel` anahtarından okunur ve yalnızca etikete eklenir.
public enum AppVersionLabel {
    public static func text(infoDictionary: [String: Any]?) -> String {
        let version = infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        guard let channel = infoDictionary?["MacMaxxingReleaseChannel"] as? String,
              !channel.isEmpty, channel.lowercased() != "stable" else {
            return version
        }
        return "\(version) \(channel.capitalized)"
    }

    public static var current: String {
        text(infoDictionary: Bundle.main.infoDictionary)
    }
}
