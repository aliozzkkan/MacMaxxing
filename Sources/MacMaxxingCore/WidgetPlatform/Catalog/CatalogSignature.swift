import CryptoKit
import Foundation

public enum CatalogError: Error, Equatable, Sendable {
    case badSignature
    case unknownKey
    case staleSequence(current: Int, received: Int)
    case unsupportedSchema
    case malformed
    case entryOutsideBase
}

public enum CatalogSignature {
    public static func sign(_ payload: Data, with key: Curve25519.Signing.PrivateKey) -> Data {
        // Ed25519 signing only fails on an internal CryptoKit error; an empty signature never verifies.
        (try? key.signature(for: payload)) ?? Data()
    }

    /// Malformed keys or signatures return `false`; this never traps.
    public static func verify(_ payload: Data, signature: Data, publicKey: Data) -> Bool {
        guard signature.count == 64, publicKey.count == 32,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey) else { return false }
        return key.isValidSignature(signature, for: payload)
    }
}

public struct CatalogVerifier: Sendable {
    public let trusted: [String: Data]
    public let lastSequence: Int

    public init(trusted: [String: Data], lastSequence: Int) {
        self.trusted = trusted
        self.lastSequence = lastSequence
    }

    public func verifiedIndex(data: Data, signatureBase64: Data) throws -> WidgetCatalogIndex {
        let header = try decodeHeader(data)
        try verifySignature(data, signatureBase64: signatureBase64, keyID: header.keyID)
        guard header.schemaVersion == WidgetCatalogIndex.supportedSchemaVersion else { throw CatalogError.unsupportedSchema }
        let index: WidgetCatalogIndex
        do { index = try CatalogCoding.decoder.decode(WidgetCatalogIndex.self, from: data) } catch { throw CatalogError.malformed }
        try checkSequence(index.sequence)
        return index
    }

    public func verifiedRevocations(data: Data, signatureBase64: Data) throws -> WidgetRevocationList {
        let header = try decodeHeader(data)
        try verifySignature(data, signatureBase64: signatureBase64, keyID: header.keyID)
        guard header.schemaVersion == WidgetRevocationList.supportedSchemaVersion else { throw CatalogError.unsupportedSchema }
        let list: WidgetRevocationList
        do { list = try CatalogCoding.decoder.decode(WidgetRevocationList.self, from: data) } catch { throw CatalogError.malformed }
        try checkSequence(list.sequence)
        return list
    }

    private struct Header: Decodable {
        let schemaVersion: Int
        let keyID: String
    }

    private func decodeHeader(_ data: Data) throws -> Header {
        do { return try JSONDecoder().decode(Header.self, from: data) } catch { throw CatalogError.malformed }
    }

    private func verifySignature(_ data: Data, signatureBase64: Data, keyID: String) throws {
        guard let publicKey = trusted[keyID] else { throw CatalogError.unknownKey }
        let text = String(decoding: signatureBase64, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let signature = Data(base64Encoded: text),
              CatalogSignature.verify(data, signature: signature, publicKey: publicKey) else {
            throw CatalogError.badSignature
        }
    }

    private func checkSequence(_ received: Int) throws {
        guard received >= lastSequence else {
            throw CatalogError.staleSequence(current: lastSequence, received: received)
        }
    }
}

enum CatalogCoding {
    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}
