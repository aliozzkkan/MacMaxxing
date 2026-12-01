import CryptoKit
import XCTest
@testable import MacMaxxingCore

final class CatalogSignatureTests: XCTestCase {
    private let key = Curve25519.Signing.PrivateKey()
    private var rawPublic: Data { key.publicKey.rawRepresentation }
    private var keyID: String { CatalogTrust.keyID(for: rawPublic) }

    private func entry(_ id: String = "com.example.clock", version: String = "1.0.0") -> WidgetCatalogEntry {
        WidgetCatalogEntry(
            id: WidgetPackageID(rawValue: id), version: version, packagePath: "packages/\(id)/\(version).mxwidget",
            sha256: String(repeating: "ab", count: 32), byteCount: 1234, minimumHostVersion: "1.2.0",
            title: "Clock", summary: "A clock", category: "tools", systemImageName: "clock",
            author: WidgetPackageAuthor(name: "Ada", url: URL(string: "https://example.com")),
            githubLogin: "ada", isOfficial: false, sourceURL: URL(string: "https://github.com/ada/clock")!,
            capabilities: ["network"], networkHosts: ["api.example.com"], releaseNotes: ["en": "First"],
            previewPaths: ["2x3": "previews/\(id)/2x3.png"], publishedAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    private func index(sequence: Int = 5, schema: Int = 2, keyID: String? = nil) -> WidgetCatalogIndex {
        WidgetCatalogIndex(schemaVersion: schema, sequence: sequence, generatedAt: Date(timeIntervalSince1970: 1_700_000_100),
                           keyID: keyID ?? self.keyID, packages: [entry()])
    }

    private func signed<T: Encodable>(_ value: T) throws -> (Data, Data) {
        let data = try CatalogCoding.encoder.encode(value)
        return (data, CatalogSignature.sign(data, with: key).base64EncodedData())
    }

    private var verifier: CatalogVerifier { CatalogVerifier(trusted: [keyID: rawPublic], lastSequence: 0) }

    func testSignedIndexVerifies() throws {
        let original = index()
        let (data, sig) = try signed(original)
        XCTAssertEqual(try verifier.verifiedIndex(data: data, signatureBase64: sig), original)
    }

    func testTamperedIndexByteFailsSignature() throws {
        let (data, sig) = try signed(index())
        let text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "A clock", with: "B clock")
        XCTAssertThrowsError(try verifier.verifiedIndex(data: Data(text.utf8), signatureBase64: sig)) {
            XCTAssertEqual($0 as? CatalogError, .badSignature)
        }
    }

    func testUnknownKeyIDRejected() throws {
        let (data, sig) = try signed(index(keyID: "deadbeef"))
        XCTAssertThrowsError(try verifier.verifiedIndex(data: data, signatureBase64: sig)) {
            XCTAssertEqual($0 as? CatalogError, .unknownKey)
        }
    }

    func testLowerSequenceIsRejected() throws {
        let (data, sig) = try signed(index(sequence: 4))
        let strict = CatalogVerifier(trusted: [keyID: rawPublic], lastSequence: 5)
        XCTAssertThrowsError(try strict.verifiedIndex(data: data, signatureBase64: sig)) {
            XCTAssertEqual($0 as? CatalogError, .staleSequence(current: 5, received: 4))
        }
    }

    func testEqualSequenceAccepted() throws {
        let (data, sig) = try signed(index(sequence: 5))
        let strict = CatalogVerifier(trusted: [keyID: rawPublic], lastSequence: 5)
        XCTAssertEqual(try strict.verifiedIndex(data: data, signatureBase64: sig).sequence, 5)
    }

    func testSchemaVersion3Rejected() throws {
        let (data, sig) = try signed(index(schema: 3))
        XCTAssertThrowsError(try verifier.verifiedIndex(data: data, signatureBase64: sig)) {
            XCTAssertEqual($0 as? CatalogError, .unsupportedSchema)
        }
    }

    func testMalformedSignatureReturnsFalseWithoutCrashing() {
        XCTAssertFalse(CatalogSignature.verify(Data("x".utf8), signature: Data([1, 2, 3]), publicKey: rawPublic))
        XCTAssertFalse(CatalogSignature.verify(Data("x".utf8), signature: Data(count: 64), publicKey: Data([9])))
    }

    func testRevocationListSignatureRequired() throws {
        let list = WidgetRevocationList(sequence: 1, generatedAt: Date(timeIntervalSince1970: 1_700_000_000), keyID: keyID, revoked: [])
        let (data, sig) = try signed(list)
        let foreign = CatalogSignature.sign(data, with: Curve25519.Signing.PrivateKey()).base64EncodedData()
        XCTAssertThrowsError(try verifier.verifiedRevocations(data: data, signatureBase64: foreign)) {
            XCTAssertEqual($0 as? CatalogError, .badSignature)
        }
        XCTAssertEqual(try verifier.verifiedRevocations(data: data, signatureBase64: sig), list)
    }

    func testKeyIDIsFirst8HexOfSHA256() {
        let raw = Data(repeating: 7, count: 32)
        let expected = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined().prefix(8)
        XCTAssertEqual(CatalogTrust.keyID(for: raw), String(expected))
        XCTAssertEqual(CatalogTrust.keyID(for: raw).count, 8)
    }
}
