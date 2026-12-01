import Foundation

struct MobileSavedRecording: Identifiable, Sendable {
    let url: URL
    let date: Date
    var id: String { url.lastPathComponent }
}

struct MobileRecordingFileIdentity: Equatable, Sendable {
    let device: UInt64
    let inode: UInt64
    let bytes: UInt64
    let modifiedAt: Date
}

/// Used only by the recording storage actor. Unknown files and symbolic links are never removed.
struct MobileRecordingFiles: Sendable {
    let directory: URL

    func prepare() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: directory.path)
        #endif
    }

    func newRecordingURL() throws -> URL {
        try prepare()
        return Self.canonicalURL(directory.appendingPathComponent("MacMaxxing-\(UUID().uuidString).mov"))
    }

    func pending() throws -> [MobileSavedRecording] {
        try prepare()
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey])
            .compactMap { url in
                guard owns(url), let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]),
                      values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? 0) > 0 else { return nil }
                return MobileSavedRecording(url: Self.canonicalURL(url), date: values.contentModificationDate ?? .distantPast)
            }
            .sorted { $0.date > $1.date }
    }

    func migrateLegacyRecordings(from temporaryDirectory: URL) throws {
        try prepare()
        for url in try FileManager.default.contentsOfDirectory(at: temporaryDirectory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]) {
            guard Self.isRecordingName(url.lastPathComponent), let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? 0) > 0 else { continue }
            let destination = directory.appendingPathComponent(url.lastPathComponent)
            // Keep both originals on a collision; never replace an existing recording.
            if !FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.moveItem(at: url, to: destination)
            }
        }
    }

    /// A failed or empty Photos transaction must retain the sole local copy.
    @discardableResult
    func completePhotoExport(of url: URL, saved: Bool, assetRequested: Bool, expectedIdentity: MobileRecordingFileIdentity?) throws -> Bool {
        guard saved, assetRequested else { return false }
        guard owns(url) else { throw CocoaError(.fileWriteInvalidFileName) }
        let currentIdentity = try recordingIdentity(of: url)
        // Files exposes these recordings to the owner. Do not delete a replaced or edited copy.
        guard let expectedIdentity, currentIdentity == expectedIdentity else { return false }
        try FileManager.default.removeItem(at: url)
        return true
    }

    func recordingIdentity(of url: URL) throws -> MobileRecordingFileIdentity {
        guard owns(url) else { throw CocoaError(.fileReadInvalidFileName) }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber,
              let bytes = attributes[.size] as? NSNumber,
              let modifiedAt = attributes[.modificationDate] as? Date else { throw CocoaError(.fileReadUnknown) }
        return MobileRecordingFileIdentity(device: device.uint64Value, inode: inode.uint64Value, bytes: bytes.uint64Value, modifiedAt: modifiedAt)
    }

    func owns(_ url: URL) -> Bool {
        url.isFileURL && url.deletingLastPathComponent().resolvingSymlinksInPath().path == directory.resolvingSymlinksInPath().path && Self.isRecordingName(url.lastPathComponent)
    }

    static func canonicalURL(_ url: URL) -> URL {
        URL(fileURLWithPath: url.resolvingSymlinksInPath().path)
    }

    private static func isRecordingName(_ name: String) -> Bool {
        guard name.hasPrefix("MacMaxxing-"), name.hasSuffix(".mov") else { return false }
        return UUID(uuidString: String(name.dropFirst("MacMaxxing-".count).dropLast(4))) != nil
    }
}

/// Queue-owned capture lifecycle; a late callback cannot finish a different recording.
struct MobileRecordingLifecycle: Sendable {
    private(set) var activeURL: URL?
    private(set) var hasStarted = false
    private(set) var stopRequested = false

    mutating func begin(_ url: URL) -> Bool {
        guard activeURL == nil else { return false }
        activeURL = MobileRecordingFiles.canonicalURL(url)
        hasStarted = false
        stopRequested = false
        return true
    }

    mutating func started(_ url: URL) -> Bool {
        guard activeURL == MobileRecordingFiles.canonicalURL(url) else { return false }
        hasStarted = true
        return stopRequested
    }

    mutating func requestStop() -> Bool {
        guard activeURL != nil else { return false }
        stopRequested = true
        return hasStarted
    }

    mutating func finish(_ url: URL) -> Bool {
        guard activeURL == MobileRecordingFiles.canonicalURL(url) else { return false }
        activeURL = nil
        hasStarted = false
        stopRequested = false
        return true
    }

    static func completedSuccessfully(error: NSError?, successFlagKey: String) -> Bool {
        error == nil || (error?.userInfo[successFlagKey] as? NSNumber)?.boolValue == true
    }
}
