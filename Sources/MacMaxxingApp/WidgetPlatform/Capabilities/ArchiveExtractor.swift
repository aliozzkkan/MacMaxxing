import Foundation
import MacMaxxingCore

/// Why an extraction stopped. `code` is what the package script sees (it localizes the text).
enum ArchiveExtractionError: Error, Equatable {
    case unsupported
    case encrypted
    /// An entry would leave the destination (`..`, absolute path).
    case unsafe
    case failed(String)

    var code: String {
        switch self {
        case .unsupported: return "unsupported"
        case .encrypted: return "encrypted"
        case .unsafe: return "unsafe"
        case .failed: return "failed"
        }
    }
}

/// Extracts one archive on-device into a fresh, uniquely named folder next to it.
///
/// `.zip` goes through `ditto -x -k`; tar family, 7z, RAR, xar and cpio go through the system
/// `bsdtar` (libarchive), never with `-P`. Before anything is written, the archive's listing gives the total
/// uncompressed size, which must stay under `maximumExtractedBytes` and fit the free space at the destination.
/// The archive is unpacked into a hidden, owner-only (0700) staging folder first; after checking that nothing
/// escaped it, the result is moved to its visible name.
enum ArchiveExtractor {
    enum Kind: Equatable { case zip, bsdtar }

    struct Output: Equatable {
        let folder: URL
        let itemCount: Int
    }

    /// Longest suffixes first, so `.tar.gz` wins over a bare extension.
    private static let suffixes: [(suffix: String, kind: Kind)] = [
        (".tar.gz", .bsdtar), (".tar.bz2", .bsdtar), (".tar.xz", .bsdtar),
        (".zip", .zip), (".tar", .bsdtar), (".tgz", .bsdtar), (".tbz2", .bsdtar), (".tbz", .bsdtar),
        (".txz", .bsdtar), (".7z", .bsdtar), (".rar", .bsdtar), (".xar", .bsdtar), (".cpio", .bsdtar)
    ]

    /// Extensions the open panel offers (a `.tar.gz` ends in `gz`).
    static let panelExtensions = ["zip", "tar", "tgz", "gz", "tbz", "tbz2", "bz2", "txz", "xz", "7z", "rar", "xar", "cpio"]

    private static func matchedSuffix(of url: URL) -> (suffix: String, kind: Kind)? {
        let name = url.lastPathComponent.lowercased()
        return suffixes.first { name.hasSuffix($0.suffix) && name.count > $0.suffix.count }
    }

    static func kind(of url: URL) -> Kind? { matchedSuffix(of: url)?.kind }

    /// The archive's file name without its archive extension(s): `a.tar.gz` → `a`.
    static func folderName(for url: URL) -> String {
        let name = url.lastPathComponent
        let stripped: String
        if let matched = matchedSuffix(of: url) {
            stripped = String(name.dropLast(matched.suffix.count))
        } else {
            stripped = url.deletingPathExtension().lastPathComponent
        }
        let trimmed = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? L10n.tr("Arşiv") : trimmed.replacingOccurrences(of: "/", with: "-")
    }

    /// Upper bound for the archive's total uncompressed size (10 GiB).
    static let maximumExtractedBytes: UInt64 = 10 * 1_073_741_824
    /// The size listing of one archive is read up to this many bytes; a longer one is refused.
    private static let maximumListingBytes = 67_108_864

    /// `directory` defaults to the archive's folder, or Downloads when that is not writable.
    /// `maximumBytes` caps the total uncompressed size (tests lower it).
    static func extract(
        _ archive: URL,
        outputDirectory directory: URL? = nil,
        maximumBytes: UInt64 = ArchiveExtractor.maximumExtractedBytes
    ) async throws -> Output {
        guard let kind = kind(of: archive) else { throw ArchiveExtractionError.unsupported }
        guard FileManager.default.isReadableFile(atPath: archive.path) else {
            throw ArchiveExtractionError.failed("unreadable")
        }
        let destination = directory ?? FileShelfTransformService.outputDirectory(for: archive)
        if let total = try await uncompressedSize(of: archive) {
            try verifySize(total, limit: maximumBytes, availableSpace: availableSpace(at: destination))
        }
        try Task.checkCancellation()
        let staging = destination.appendingPathComponent(".MacMaxxing-Extract-\(UUID().uuidString)", isDirectory: true)
        let fileManager = FileManager.default
        do {
            // Owner-only while untrusted content is being unpacked; opened up again before it is placed.
            try fileManager.createDirectory(
                at: staging,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw ArchiveExtractionError.failed(error.localizedDescription)
        }
        var finished = false
        defer { if !finished { try? fileManager.removeItem(at: staging) } }

        switch kind {
        case .zip: try await extractZip(archive, into: staging)
        case .bsdtar: try await extractWithBsdtar(archive, into: staging)
        }
        try Task.checkCancellation()
        try removeEscapingLinks(in: staging)
        try Task.checkCancellation()
        // The staging folder itself becomes the result when the archive has several top-level items.
        try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staging.path)

        let result = try place(staging: staging, in: destination, name: folderName(for: archive))
        finished = true
        return Output(folder: result, itemCount: countItems(in: result))
    }

    // MARK: Size limits

    /// Total uncompressed bytes from `bsdtar -tv` (every format it reads), or nil when the archive cannot be
    /// listed (encrypted header, unreadable): extraction then reports the real problem.
    private static func uncompressedSize(of archive: URL) async throws -> UInt64? {
        let listing = try await run("/usr/bin/bsdtar", ["-tvf", archive.path] + noPrompt, maximumOutputBytes: maximumListingBytes)
        try Task.checkCancellation()
        guard listing.status == 0 else { return nil }
        if listing.output.utf8.count >= maximumListingBytes { throw ArchiveExtractionError.failed("listing too large") }
        return totalSize(inListing: listing.output)
    }

    /// Sums the size column of a `bsdtar -tv` listing (`perms links owner group size month day time name`).
    static func totalSize(inListing listing: String) -> UInt64 {
        var total: UInt64 = 0
        for line in listing.split(separator: "\n") {
            let fields = Array(line.split(whereSeparator: { $0 == " " || $0 == "\t" }).prefix(5))
            guard fields.count == 5, fields[0].count >= 10, let kind = fields[0].first, "-dlcbps".contains(kind),
                  let size = UInt64(fields[4]) else { continue }
            let (sum, overflow) = total.addingReportingOverflow(size)
            total = overflow ? UInt64.max : sum
        }
        return total
    }

    /// Refuses a total above `limit`, or one that does not fit the free space (when known).
    static func verifySize(_ total: UInt64, limit: UInt64, availableSpace: Int64?) throws {
        if total > limit { throw ArchiveExtractionError.failed("archive too large") }
        if let availableSpace, total > UInt64(max(availableSpace, 0)) { throw ArchiveExtractionError.failed("not enough space") }
    }

    private static func availableSpace(at directory: URL) -> Int64? {
        let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    // MARK: Engines

    private static func extractZip(_ archive: URL, into staging: URL) async throws {
        // ditto trusts entry names less than libarchive does; list them first.
        let listing = try await run("/usr/bin/bsdtar", ["-tf", archive.path] + noPrompt)
        try Task.checkCancellation()
        if listing.status == 0, listing.output.split(separator: "\n").contains(where: { isUnsafe(entry: String($0)) }) {
            throw ArchiveExtractionError.unsafe
        }
        let result = try await run("/usr/bin/ditto", ["-x", "-k", archive.path, staging.path])
        try Task.checkCancellation()
        if result.status == 0 { return }
        if looksEncrypted(result.errors) { throw ArchiveExtractionError.encrypted }
        throw ArchiveExtractionError.failed(result.errors)
    }

    private static func extractWithBsdtar(_ archive: URL, into staging: URL) async throws {
        let result = try await run("/usr/bin/bsdtar", ["-xf", archive.path, "-C", staging.path] + noPrompt)
        try Task.checkCancellation()
        guard result.status == 0 else {
            if looksEncrypted(result.errors) { throw ArchiveExtractionError.encrypted }
            if result.errors.contains("..") && result.errors.lowercased().contains("path") { throw ArchiveExtractionError.unsafe }
            throw ArchiveExtractionError.failed(result.errors)
        }
    }

    /// bsdtar would ask on the terminal for a password; hand it one that never matches, so an
    /// encrypted archive fails with "Incorrect passphrase" instead of waiting for input.
    private static let noPrompt = ["--passphrase", "macmaxxing-no-passphrase"]

    static func looksEncrypted(_ errors: String) -> Bool {
        let text = errors.lowercased()
        return text.contains("passphrase") || text.contains("encrypted") || text.contains("password") || text.contains("encryption")
    }

    static func isUnsafe(entry: String) -> Bool {
        let name = entry.trimmingCharacters(in: .whitespaces)
        if name.hasPrefix("/") { return true }
        return name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains("..")
    }

    // MARK: Safety

    /// Removes symlinks whose target is outside `root` (absolute targets included) and fails when a
    /// real item resolves outside it. Symlinks are never followed while walking.
    static func removeEscapingLinks(in root: URL) throws {
        let fileManager = FileManager.default
        let base = root.resolvingSymlinksInPath().standardizedFileURL.path
        guard let walker = fileManager.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey], options: []) else { return }
        var escaping: [URL] = []
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                guard let target = try? fileManager.destinationOfSymbolicLink(atPath: url.path), !target.hasPrefix("/") else {
                    escaping.append(url)
                    continue
                }
                let real = url.deletingLastPathComponent().appendingPathComponent(target)
                    .resolvingSymlinksInPath().standardizedFileURL.path
                if !(real == base || real.hasPrefix(base + "/")) { escaping.append(url) }
            } else {
                let real = url.resolvingSymlinksInPath().standardizedFileURL.path
                if !(real == base || real.hasPrefix(base + "/")) { throw ArchiveExtractionError.unsafe }
            }
        }
        for url in escaping { try? fileManager.removeItem(at: url) }
    }

    // MARK: Placement

    /// Moves the staged result to `<name>` (` 2`, ` 3`… when taken). A single top-level folder is
    /// unwrapped so the result is not `name/name/...`.
    private static func place(staging: URL, in directory: URL, name: String) throws -> URL {
        let fileManager = FileManager.default
        let children = ((try? fileManager.contentsOfDirectory(at: staging, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? [])
            .filter { !["__MACOSX", ".DS_Store"].contains($0.lastPathComponent) }
        var source = staging
        var unwrapped = false
        if children.count == 1, let child = children.first,
           let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
           values.isDirectory == true, values.isSymbolicLink != true {
            source = child
            unwrapped = true
        }
        var lastError: Error?
        for _ in 0..<5 {
            let target = FileShelfTransformService.uniqueURL(in: directory, base: name, pathExtension: "")
            do {
                try fileManager.moveItem(at: source, to: target)
                if unwrapped { try? fileManager.removeItem(at: staging) }
                return target
            } catch {
                lastError = error
            }
        }
        throw ArchiveExtractionError.failed(lastError?.localizedDescription ?? "move failed")
    }

    static func countItems(in folder: URL) -> Int {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: []) else { return 0 }
        var count = 0
        for _ in walker { count += 1 }
        return count
    }

    // MARK: Process

    private final class ProcessRun: @unchecked Sendable {
        let process = Process()
        private let lock = NSLock()
        private var errorData = Data()
        private var outputData = Data()
        private let outputLimit: Int

        init(outputLimit: Int) { self.outputLimit = outputLimit }

        func appendError(_ data: Data) { lock.withLock { if errorData.count < 65_536 { errorData.append(data) } } }
        func appendOutput(_ data: Data) { lock.withLock { if outputData.count < outputLimit { outputData.append(data) } } }
        var errors: String { lock.withLock { String(decoding: errorData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) } }
        var output: String { lock.withLock { String(decoding: outputData, as: UTF8.self) } }
    }

    struct ProcessResult {
        let status: Int32
        let errors: String
        let output: String
    }

    /// Runs a tool and waits. Cancelling the task terminates it (and throws `CancellationError`).
    private static func run(
        _ executable: String,
        _ arguments: [String],
        maximumOutputBytes: Int = 4_194_304
    ) async throws -> ProcessResult {
        try Task.checkCancellation()
        let run = ProcessRun(outputLimit: maximumOutputBytes)
        run.process.executableURL = URL(fileURLWithPath: executable)
        run.process.arguments = arguments
        let errorPipe = Pipe()
        let outputPipe = Pipe()
        run.process.standardInput = FileHandle.nullDevice
        run.process.standardError = errorPipe
        run.process.standardOutput = outputPipe
        errorPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { run.appendError(data) }
        }
        outputPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { run.appendOutput(data) }
        }
        let signalled = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, Error>) in
                run.process.terminationHandler = { process in
                    errorPipe.fileHandleForReading.readabilityHandler = nil
                    outputPipe.fileHandleForReading.readabilityHandler = nil
                    if let rest = try? errorPipe.fileHandleForReading.readToEnd() { run.appendError(rest) }
                    if let rest = try? outputPipe.fileHandleForReading.readToEnd() { run.appendOutput(rest) }
                    continuation.resume(returning: process.terminationReason == .uncaughtSignal)
                }
                do {
                    try run.process.run()
                    if Task.isCancelled, run.process.isRunning { run.process.terminate() }
                } catch {
                    errorPipe.fileHandleForReading.readabilityHandler = nil
                    outputPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if run.process.isRunning { run.process.terminate() }
        }
        if signalled || Task.isCancelled { throw CancellationError() }
        return ProcessResult(status: run.process.terminationStatus, errors: run.errors, output: run.output)
    }
}
