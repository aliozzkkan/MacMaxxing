import CryptoKit
import Foundation
import Security

// Self-signed device identity for the LocalSend receiver. LocalSend peers do not validate a certificate chain;
// they pin the SHA-256 of the certificate DER (the "fingerprint"). So a tiny hand-written X.509 v3 encoder
// with an ECDSA P-256 / SHA-256 signature is all we need. Written from RFC 5280 and RFC 5480.

// MARK: - DER

enum LocalSendDER {
    static func length(_ count: Int) -> [UInt8] {
        if count < 0x80 { return [UInt8(count)] }
        var bytes: [UInt8] = []
        var value = count
        while value > 0 { bytes.insert(UInt8(value & 0xFF), at: 0); value >>= 8 }
        return [0x80 | UInt8(bytes.count)] + bytes
    }

    static func tlv(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] { [tag] + length(content.count) + content }
    static func sequence(_ parts: [UInt8]...) -> [UInt8] { tlv(0x30, parts.flatMap { $0 }) }
    static func set(_ content: [UInt8]) -> [UInt8] { tlv(0x31, content) }

    /// Unsigned big-endian integer; a leading zero keeps it positive.
    static func integer(unsigned bytes: [UInt8]) -> [UInt8] {
        var trimmed = Array(bytes.drop { $0 == 0 })
        if trimmed.isEmpty { trimmed = [0] }
        if trimmed[0] & 0x80 != 0 { trimmed.insert(0, at: 0) }
        return tlv(0x02, trimmed)
    }

    static func integer(_ value: Int) -> [UInt8] {
        var bytes: [UInt8] = []
        var rest = value
        repeat { bytes.insert(UInt8(rest & 0xFF), at: 0); rest >>= 8 } while rest > 0
        return integer(unsigned: bytes)
    }

    static func oid(_ arcs: [Int]) -> [UInt8] {
        precondition(arcs.count >= 2)
        var body: [UInt8] = [UInt8(arcs[0] * 40 + arcs[1])]
        for arc in arcs.dropFirst(2) {
            var chunk: [UInt8] = [UInt8(arc & 0x7F)]
            var rest = arc >> 7
            while rest > 0 { chunk.insert(UInt8(rest & 0x7F) | 0x80, at: 0); rest >>= 7 }
            body += chunk
        }
        return tlv(0x06, body)
    }

    static func utf8String(_ text: String) -> [UInt8] { tlv(0x0C, Array(text.utf8)) }
    static func bitString(_ bytes: [UInt8]) -> [UInt8] { tlv(0x03, [0] + bytes) }

    /// UTCTime for years 1950...2049, GeneralizedTime afterwards (RFC 5280 4.1.2.5).
    static func time(_ date: Date) -> [UInt8] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = c.year ?? 2000
        let tail = String(format: "%02d%02d%02d%02d%02dZ", c.month ?? 1, c.day ?? 1, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        if year < 2050 { return tlv(0x17, Array((String(format: "%02d", year % 100) + tail).utf8)) }
        return tlv(0x18, Array((String(format: "%04d", year) + tail).utf8))
    }
}

// MARK: - Certificate

enum LocalSendCertificateBuilder {
    enum BuildError: Error { case publicKeyUnavailable, signingFailed }

    static let ecPublicKeyOID = LocalSendDER.oid([1, 2, 840, 10045, 2, 1])
    static let prime256v1OID = LocalSendDER.oid([1, 2, 840, 10045, 3, 1, 7])
    static let ecdsaSHA256OID = LocalSendDER.oid([1, 2, 840, 10045, 4, 3, 2])
    static let commonNameOID = LocalSendDER.oid([2, 5, 4, 3])

    /// A DER certificate for a P-256 private key, signed with that key.
    static func makeCertificate(privateKey: SecKey, commonName: String, now: Date = Date(),
                                validFor years: Int = 10) throws -> Data {
        guard let publicKey = SecKeyCopyPublicKey(privateKey),
              let point = SecKeyCopyExternalRepresentation(publicKey, nil) as Data? else { throw BuildError.publicKeyUnavailable }

        let algorithm = LocalSendDER.sequence(ecdsaSHA256OID)
        let name = LocalSendDER.sequence(LocalSendDER.set(LocalSendDER.sequence(commonNameOID, LocalSendDER.utf8String(commonName))))
        let notBefore = now.addingTimeInterval(-24 * 3600)
        let notAfter = Calendar(identifier: .gregorian).date(byAdding: .year, value: years, to: now) ?? now.addingTimeInterval(315_360_000)
        let validity = LocalSendDER.sequence(LocalSendDER.time(notBefore), LocalSendDER.time(notAfter))
        let spki = LocalSendDER.sequence(LocalSendDER.sequence(ecPublicKeyOID, prime256v1OID), LocalSendDER.bitString([UInt8](point)))
        var serial = (0..<16).map { _ in UInt8.random(in: 0...255) }
        serial[0] &= 0x7F
        let version = LocalSendDER.tlv(0xA0, LocalSendDER.integer(2))
        let tbs = LocalSendDER.sequence(version, LocalSendDER.integer(unsigned: serial), algorithm, name, validity, name, spki)

        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(privateKey, .ecdsaSignatureMessageX962SHA256, Data(tbs) as CFData, &error) as Data? else {
            throw BuildError.signingFailed
        }
        return Data(LocalSendDER.sequence(tbs, algorithm, LocalSendDER.bitString([UInt8](signature))))
    }

    static func fingerprint(of der: Data) -> String { LocalSendCertificatePolicy.fingerprint(ofCertificateData: der) }
}

// MARK: - Keychain identity

struct LocalSendIdentity {
    let identity: SecIdentity
    let certificateData: Data
    var fingerprint: String { LocalSendCertificateBuilder.fingerprint(of: certificateData) }
}

/// Creates the identity on first use and finds it again afterwards. The private key lives in the keychain.
enum LocalSendIdentityStore {
    static let label = "MacMaxxing LocalSend"

    /// Outcome of a keychain lookup, so a transient error is not mistaken for a missing identity.
    enum LoadResult {
        case found(LocalSendIdentity)
        case missing
        /// Another OSStatus (for example `errSecInteractionNotAllowed` while the keychain is locked).
        case failed(OSStatus)
    }

    /// Returns nil without touching the stored identity when the keychain is temporarily unavailable.
    static func loadOrCreate(commonName: String = "MacMaxxing LocalSend") -> LocalSendIdentity? {
        switch lookup() {
        case .found(let existing): return existing
        case .failed: return nil
        case .missing:
            remove()
            return create(commonName: commonName)
        }
    }

    static func load() -> LocalSendIdentity? {
        if case .found(let identity) = lookup() { return identity }
        return nil
    }

    static func lookup() -> LoadResult {
        let query: [String: Any] = [kSecClass as String: kSecClassIdentity, kSecAttrLabel as String: label,
                                    kSecReturnRef as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return .missing }
        guard status == errSecSuccess, let item else { return .failed(status) }
        let identity = item as! SecIdentity
        var certificate: SecCertificate?
        let certStatus = SecIdentityCopyCertificate(identity, &certificate)
        if certStatus == errSecItemNotFound { return .missing }
        guard certStatus == errSecSuccess, let certificate else { return .failed(certStatus) }
        return .found(LocalSendIdentity(identity: identity, certificateData: SecCertificateCopyData(certificate) as Data))
    }

    static func remove() {
        for cls in [kSecClassIdentity, kSecClassCertificate, kSecClassKey] {
            SecItemDelete([kSecClass as String: cls, kSecAttrLabel as String: label] as CFDictionary)
        }
    }

    private static func create(commonName: String) -> LocalSendIdentity? {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecPrivateKeyAttrs as String: [kSecAttrIsPermanent as String: true, kSecAttrLabel as String: label],
        ]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, nil),
              let der = try? LocalSendCertificateBuilder.makeCertificate(privateKey: key, commonName: commonName),
              let certificate = SecCertificateCreateWithData(nil, der as CFData) else { return nil }
        let add: [String: Any] = [kSecClass as String: kSecClassCertificate, kSecValueRef as String: certificate,
                                  kSecAttrLabel as String: label]
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else { return nil }
        var identity: SecIdentity?
        guard SecIdentityCreateWithCertificate(nil, certificate, &identity) == errSecSuccess, let identity else { return nil }
        return LocalSendIdentity(identity: identity, certificateData: der)
    }
}
