import Foundation
import Darwin
import MacMaxxingCore

struct PersistedClipboardPayload: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case text
        case files
        case image
    }

    let kind: Kind
    let text: String?
    let filePaths: [String]?
    let imageData: Data?

    private enum CodingKeys: String, CodingKey { case kind, text, filePaths, imageData }

    init(kind: Kind, text: String?, filePaths: [String]?, imageData: Data?) {
        self.kind = kind; self.text = text; self.filePaths = filePaths; self.imageData = imageData
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        kind = try values.decode(Kind.self, forKey: .kind)
        text = try values.decodeIfPresent(String.self, forKey: .text)
        filePaths = try values.decodeIfPresent([String].self, forKey: .filePaths)
        imageData = try values.decodeIfPresent(Data.self, forKey: .imageData)
        let valid: Bool
        switch kind {
        case .text: valid = text != nil
        case .files: valid = filePaths != nil
        case .image: valid = imageData != nil
        }
        guard valid else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Clipboard payload is missing its content"))
        }
    }

    static func text(_ value: String) -> PersistedClipboardPayload {
        PersistedClipboardPayload(kind: .text, text: value, filePaths: nil, imageData: nil)
    }

    static func files(_ paths: [String]) -> PersistedClipboardPayload {
        PersistedClipboardPayload(kind: .files, text: nil, filePaths: paths, imageData: nil)
    }

    static func image(_ data: Data) -> PersistedClipboardPayload {
        PersistedClipboardPayload(kind: .image, text: nil, filePaths: nil, imageData: data)
    }
}

struct PersistedClipboardEntry: Codable, Equatable, Sendable {
    let item: ClipboardHistoryItem
    let payload: PersistedClipboardPayload
}

struct PersistedHistoryData: Codable, Equatable, Sendable {
    var clipboardEntries: [PersistedClipboardEntry]
    var screenshots: [ScreenshotHistoryItem]
    private(set) var recoveredDamagedRecords = false

    static let empty = PersistedHistoryData(clipboardEntries: [], screenshots: [])

    private enum CodingKeys: String, CodingKey {
        case clipboardEntries
        case screenshots
    }

    init(clipboardEntries: [PersistedClipboardEntry], screenshots: [ScreenshotHistoryItem]) {
        self.clipboardEntries = clipboardEntries
        self.screenshots = screenshots
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard container.contains(.clipboardEntries) || container.contains(.screenshots) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unrecognized history document"))
        }
        // Preserve both the other widget and valid siblings of an invalid entry.
        do {
            let section = try container.decodeIfPresent(RecoverableHistorySection<PersistedClipboardEntry>.self, forKey: .clipboardEntries)
            clipboardEntries = section?.values ?? []
            recoveredDamagedRecords = section?.hadDamage ?? container.contains(.clipboardEntries)
        } catch { clipboardEntries = []; recoveredDamagedRecords = true }
        do {
            let section = try container.decodeIfPresent(RecoverableHistorySection<ScreenshotHistoryItem>.self, forKey: .screenshots)
            screenshots = section?.values ?? []
            recoveredDamagedRecords = recoveredDamagedRecords || (section?.hadDamage ?? container.contains(.screenshots))
        } catch { screenshots = []; recoveredDamagedRecords = true }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(clipboardEntries, forKey: .clipboardEntries)
        try container.encode(screenshots, forKey: .screenshots)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.clipboardEntries == rhs.clipboardEntries && lhs.screenshots == rhs.screenshots
    }
}

private struct RecoverableHistorySection<Value: Decodable>: Decodable {
    var values: [Value] = []
    var hadDamage = false
    init(from decoder: Decoder) throws {
        var array = try decoder.unkeyedContainer()
        while !array.isAtEnd {
            let entry = try array.superDecoder()
            do { values.append(try Value(from: entry)) }
            catch { hadDamage = true }
        }
    }
}

struct ScreenshotHistoryPersistenceTracker {
    private(set) var persistedItems: [ScreenshotHistoryItem]?

    mutating func didLoad(_ items: [ScreenshotHistoryItem]) {
        persistedItems = items
    }

    func needsSave(_ items: [ScreenshotHistoryItem]) -> Bool {
        persistedItems != items
    }

    mutating func didSave(_ items: [ScreenshotHistoryItem]) {
        persistedItems = items
    }
}

final class HistoryPersistenceStore: @unchecked Sendable {
    enum Issue: Equatable, Sendable {
        case damaged(URL)
        case recovered(URL)
        case failure(String)
    }
    static let maximumFileBytes = 512 * 1_024 * 1_024
    private let fileURL: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let serialize: (PersistedHistoryData) throws -> Data
    let maximumEncodedBytes: Int
    private let decoder: JSONDecoder
    private let ownsDirectory: Bool
    private let lock = NSLock()
    private var lastKnownGood: PersistedHistoryData = .empty
    private var reportedIssue: Issue?
    private var issueHandler: (@Sendable (Issue) -> Void)?

    var onIssue: (@Sendable (Issue) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return issueHandler }
        set {
            lock.lock()
            issueHandler = newValue
            let pending = reportedIssue
            lock.unlock()
            if let pending { newValue?(pending) }
        }
    }

    init(
        fileURL: URL? = nil,
        fileManager: FileManager = .default,
        maximumEncodedBytes: Int = HistoryPersistenceStore.maximumFileBytes,
        serialize: ((PersistedHistoryData) throws -> Data)? = nil
    ) {
        self.fileManager = fileManager
        self.ownsDirectory = fileURL == nil
        self.fileURL = fileURL ?? Self.defaultFileURL(fileManager: fileManager)
        let encoder = JSONEncoder()
        self.encoder = encoder
        self.maximumEncodedBytes = min(Self.maximumFileBytes, max(0, maximumEncodedBytes))
        self.decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.withoutEscapingSlashes]
        self.serialize = serialize ?? { try encoder.encode($0) }
        decoder.dateDecodingStrategy = .iso8601
    }

    func load() -> PersistedHistoryData {
        loadResult().data
    }

    struct LoadResult: Sendable {
        let data: PersistedHistoryData
        let isAvailable: Bool
    }

    func loadResult() -> LoadResult {
        lock.lock()
        var issue: Issue?
        var isAvailable = true
        let loaded: PersistedHistoryData
        do {
            switch try readSource() {
            case .missing: loaded = .empty
            case .valid(let data): loaded = data; lastKnownGood = data
            case .damaged(_, let surviving):
                loaded = surviving.recoveredDamagedRecords ? surviving : lastKnownGood
                lastKnownGood = loaded
                issue = .damaged(fileURL)
            }
        } catch {
            // A transient read failure must not discard the previously loaded snapshot.
            loaded = lastKnownGood
            issue = .failure(error.localizedDescription)
            isAvailable = false
        }
        if issue == nil { reportedIssue = nil }
        let callback = newIssue(issue)
        lock.unlock()
        callback?()
        return LoadResult(data: loaded, isAvailable: isAvailable)
    }

    @discardableResult
    func save(_ data: PersistedHistoryData) -> Bool {
        lock.lock()
        var issue: Issue?
        var succeeded = false
        do {
            // Refuse oversized JSON before allocating base64/the full document,
            // and before touching the current file or its recovery copies.
            _ = try HistoryEncodingBudget.encodedSize(of: data, maximumBytes: maximumEncodedBytes,
                                                      dateEncoder: encoder)
            // Re-read before replacing the file. Permission/IO failures abort the
            // transaction; damaged bytes need a durable recovery copy first.
            let source = try readSource()
            try fileManager.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            if ownsDirectory {
                try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fileURL.deletingLastPathComponent().path)
            }
            let encoded = try serialize(data)
            guard encoded.count <= maximumEncodedBytes else { throw CocoaError(.fileWriteOutOfSpace) }
            if case .damaged(let original, _) = source {
                let backup = fileURL.deletingLastPathComponent()
                    .appendingPathComponent("history-recovery-" + UUID().uuidString).appendingPathExtension("json")
                try writePrivateFile(original, to: backup)
                let descriptor = backup.deletingLastPathComponent().path.withCString { Darwin.open($0, O_RDONLY | O_DIRECTORY) }
                guard descriptor >= 0 else { throw POSIXError(.EIO) }
                defer { Darwin.close(descriptor) }
                guard fsync(descriptor) == 0 else { throw POSIXError(.EIO) }
                issue = .recovered(backup)
            }
            let pending = fileURL.deletingLastPathComponent().appendingPathComponent(".history-pending-" + UUID().uuidString)
            defer { try? fileManager.removeItem(at: pending) }
            try writePrivateFile(encoded, to: pending)
            let status = pending.path.withCString { source in fileURL.path.withCString { destination in Darwin.rename(source, destination) } }
            guard status == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            lastKnownGood = data
            succeeded = true
            if issue == nil { reportedIssue = nil }
        } catch {
            issue = .failure(error.localizedDescription)
        }
        let callback = newIssue(issue)
        lock.unlock()
        callback?()
        return succeeded
    }

    private enum Source {
        case missing
        case valid(PersistedHistoryData)
        case damaged(Data, PersistedHistoryData)
    }

    private func writePrivateFile(_ data: Data, to url: URL) throws {
        let descriptor = url.path.withCString { Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600) }
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        try handle.write(contentsOf: data)
        try handle.synchronize()
    }

    private func readSource() throws -> Source {
        let bytes: Data
        do { bytes = try BoundedFileReader.read(fileURL, maximumBytes: Self.maximumFileBytes) }
        catch {
            let value = error as NSError
            if value.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(value.code)
                || value.domain == NSPOSIXErrorDomain && value.code == Int(ENOENT) { return .missing }
            throw error
        }
        // Also tighten older installations, after proving the file is readable.
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        do {
            let data = try decoder.decode(PersistedHistoryData.self, from: bytes)
            return data.recoveredDamagedRecords ? .damaged(bytes, data) : .valid(data)
        } catch { return .damaged(bytes, .empty) }
    }

    private func newIssue(_ issue: Issue?) -> (() -> Void)? {
        guard let issue, issue != reportedIssue else { return nil }
        reportedIssue = issue
        guard let handler = issueHandler else { return nil }
        return { handler(issue) }
    }

    private static func defaultFileURL(fileManager: FileManager) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("MacMaxxing", isDirectory: true)
            .appendingPathComponent("history.json")
    }
}
