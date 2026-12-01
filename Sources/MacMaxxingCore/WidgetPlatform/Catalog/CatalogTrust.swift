import CryptoKit
import Foundation

public enum CatalogTrust {
    /// keyID -> 32-byte raw Ed25519 public key. At most two entries (rotation). Public keys only; the private
    /// key lives in `.local/catalog-signing/` (git-ignored) and in the catalog repository's CI secret.
    public static let publicKeys: [String: Data] = [
        "d38baec6": Data(base64Encoded: "1V1+R8g4NCyId7EHK88UiBg89mQgCJ19zjDM1P+jPNU=")!
    ]

    /// First 8 hex characters of the SHA-256 of the raw public key.
    public static func keyID(for publicKey: Data) -> String {
        SHA256.hash(data: publicKey).prefix(4).map { String(format: "%02x", $0) }.joined()
    }
}
