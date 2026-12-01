import CryptoKit
import Foundation
import MacMaxxingCore

public enum KeyToolError: Error, Equatable, LocalizedError {
    case outsideLocalDirectory
    case keyAlreadyExists

    public var errorDescription: String? {
        switch self {
        case .outsideLocalDirectory: return L10n.tr("Özel anahtar yalnızca .local/ klasörü altına yazılabilir.")
        case .keyAlreadyExists: return L10n.tr("Bu klasörde zaten bir imza anahtarı var; üzerine yazılmaz.")
        }
    }
}

public enum KeyTool {
    public static let privateKeyFileName = "catalog-signing.key"
    public static let publicKeyFileName = "catalog-signing.pub"

    /// Generates an Ed25519 key pair. The private key (base64 of the raw 32 bytes) is written with 0600
    /// into `directory`, which must live under a `.local/` folder; it is never part of the return value.
    public static func generate(into directory: URL) throws -> (keyID: String, publicKeyBase64: String) {
        let standardized = directory.standardizedFileURL
        guard standardized.pathComponents.contains(".local") else { throw KeyToolError.outsideLocalDirectory }

        let fileManager = FileManager.default
        let privateURL = standardized.appendingPathComponent(privateKeyFileName)
        guard !fileManager.fileExists(atPath: privateURL.path) else { throw KeyToolError.keyAlreadyExists }
        try fileManager.createDirectory(at: standardized, withIntermediateDirectories: true)

        let key = Curve25519.Signing.PrivateKey()
        let publicRaw = key.publicKey.rawRepresentation
        let privateText = Data(key.rawRepresentation.base64EncodedString().utf8)
        guard fileManager.createFile(atPath: privateURL.path, contents: privateText, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let publicBase64 = publicRaw.base64EncodedString()
        try Data(publicBase64.utf8).write(to: standardized.appendingPathComponent(publicKeyFileName))
        return (CatalogTrust.keyID(for: publicRaw), publicBase64)
    }

    /// Reads a base64 raw Ed25519 private key (an environment value or a key file's text).
    public static func privateKey(base64: String) throws -> Curve25519.Signing.PrivateKey {
        guard let raw = Data(base64Encoded: base64.trimmingCharacters(in: .whitespacesAndNewlines)),
              let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else {
            throw CatalogError.malformed
        }
        return key
    }
}
