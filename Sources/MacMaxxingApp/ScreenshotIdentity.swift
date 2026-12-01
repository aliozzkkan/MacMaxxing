import Darwin
import Foundation

/// The macOS capture flag survives a rename and does not depend on Spotlight
/// indexing. Missing flags use a conservative, word-boundary filename fallback.
enum ScreenshotIdentity {
    static let markerAttribute = "com.apple.metadata:kMDItemIsScreenCapture"
    static let maximumMarkerBytes = 512

    static func marker(for url: URL) -> Bool? {
        let length = url.path.withCString { path in
            markerAttribute.withCString { key in getxattr(path, key, nil, 0, 0, XATTR_NOFOLLOW) }
        }
        guard length > 0, length <= maximumMarkerBytes else { return nil }
        var bytes = Data(count: length)
        let read = bytes.withUnsafeMutableBytes { buffer in
            url.path.withCString { path in
                markerAttribute.withCString { key in
                    getxattr(path, key, buffer.baseAddress, length, 0, XATTR_NOFOLLOW)
                }
            }
        }
        guard read == length,
              let value = try? PropertyListSerialization.propertyList(from: bytes, options: [], format: nil),
              let number = value as? NSNumber else { return nil }
        if number == NSNumber(value: true) { return true }
        if number == NSNumber(value: false) { return false }
        return nil
    }

    static func setMarker(_ marker: Bool, on url: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: marker, format: .binary, options: 0)
        let result = data.withUnsafeBytes { buffer in
            url.path.withCString { path in
                markerAttribute.withCString { key in setxattr(path, key, buffer.baseAddress, data.count, 0, XATTR_NOFOLLOW) }
            }
        }
        guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    static func hasScreenshotName(_ name: String) -> Bool {
        let normalized = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "\u{00AD}", with: "")
            .replacingOccurrences(of: "’", with: "'")
            .precomposedStringWithCanonicalMapping
        return prefixes.contains { prefix in
            guard normalized.hasPrefix(prefix) else { return false }
            let suffix = normalized.dropFirst(prefix.count)
            guard let next = suffix.first else { return true }
            return next.isWhitespace || next.isNumber || ["-", "_", ".", "("].contains(next)
        }
    }

    // Current system labels and older capture names for the app's 16 languages.
    // These are filename identities, not user-visible localization keys.
    private static let prefixes: [String] = [
        "Screenshot", "Screen Shot", "Ekran Resmi", "Ekran Görüntüsü", "Bildschirmfoto",
        "Capture d’écran", "Capture d'ecran", "Captura de Pantalla", "Captura de Tela", "Captura de Ecrã",
        "Scherm­afbeelding", "Zrzut ekranu", "Снимок экрана", "Знімок екрана",
        "スクリーンショット", "스크린샷", "截屏", "截圖", "螢幕截圖", "螢幕快照", "屏幕快照", "لقطة شاشة"
    ].map {
        $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "\u{00AD}", with: "")
            .replacingOccurrences(of: "’", with: "'")
            .precomposedStringWithCanonicalMapping
    }
}
