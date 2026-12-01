import Foundation
import MacMaxxingCore

/// On-disk copy of the last verified catalog files:
/// `Application Support/MacMaxxing/Catalog/{index.json,index.json.sig,index.etag,revoked.json,revoked.json.sig,revoked.etag}`.
/// Writes are private (0600/0700) and atomic per file. Nothing is written before the signature has been verified.
struct WidgetCatalogCache: Sendable {
    enum Kind: Sendable {
        case index
        case revocations

        var dataName: String { self == .index ? "index.json" : "revoked.json" }
        var signatureName: String { dataName + ".sig" }
        var etagName: String { self == .index ? "index.etag" : "revoked.etag" }
    }

    struct Stored: Equatable, Sendable {
        let data: Data
        let signature: Data
        let etag: String?
    }

    let directory: URL

    init(directory: URL = WidgetCatalogCache.defaultDirectory) {
        self.directory = directory
    }

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("MacMaxxing", isDirectory: true)
            .appendingPathComponent("Catalog", isDirectory: true)
    }

    func load(_ kind: Kind) -> Stored? {
        guard let data = read(kind.dataName, maximumBytes: WidgetCatalogClient.maximumIndexBytes),
              let signature = read(kind.signatureName, maximumBytes: WidgetCatalogClient.maximumSignatureBytes) else { return nil }
        let etag = read(kind.etagName, maximumBytes: 1_024).flatMap { String(data: $0, encoding: .utf8) }
        return Stored(data: data, signature: signature, etag: etag?.isEmpty == true ? nil : etag)
    }

    func fetchedAt(_ kind: Kind) -> Date? {
        let url = directory.appendingPathComponent(kind.dataName)
        return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    func store(_ stored: Stored, kind: Kind) throws {
        try PrivateFileWriter.write(stored.data, to: directory.appendingPathComponent(kind.dataName))
        try PrivateFileWriter.write(stored.signature, to: directory.appendingPathComponent(kind.signatureName))
        let etagURL = directory.appendingPathComponent(kind.etagName)
        if let etag = stored.etag {
            try PrivateFileWriter.write(Data(etag.utf8), to: etagURL)
        } else {
            try? FileManager.default.removeItem(at: etagURL)
        }
    }

    private func read(_ name: String, maximumBytes: Int) -> Data? {
        try? BoundedFileReader.read(directory.appendingPathComponent(name), maximumBytes: maximumBytes)
    }
}
