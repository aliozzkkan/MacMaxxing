import AppKit
import CryptoKit
import Darwin
import Foundation
import MacMaxxingCore
import Security

@MainActor
final class VideoDownloadService {
    enum ServiceError: LocalizedError {
        case invalidURL
        case checksumUnavailable
        case checksumMismatch
        case engineInstallationFailed
        case downloadFailed(String)

        var errorDescription: String? {
            switch self {
            case .invalidURL:
                return L10n.tr("Geçerli bir http veya https video bağlantısı bırakın.")
            case .checksumUnavailable:
                return L10n.tr("İndirme motorunun güvenlik doğrulaması alınamadı.")
            case .checksumMismatch:
                return L10n.tr("İndirme motorunun güvenlik doğrulaması başarısız oldu.")
            case .engineInstallationFailed:
                return L10n.tr("Video indirme motoru hazırlanamadı.")
            case .downloadFailed(let message):
                return message.isEmpty ? L10n.tr("Video indirilemedi.") : message
            }
        }
    }

    private(set) var phase: VideoDownloadPhase = .idle
    private(set) var progress: Double = 0
    private(set) var videoTitle: String?
    private(set) var destinationPath: String?
    private(set) var statusMessage = L10n.tr("Video bağlantısını buraya bırak")
    var onStateChange: (() -> Void)?
    var onDiagnostic: ((String) -> Void)?

    private var task: Task<Void, Never>?
    private var process: Process?
    private var outputReader: VideoDownloadOutputReader?
    private var activeJob: VideoDownloadJob?
    private var pendingCleanup: VideoDownloadJob?
    private var cleanupTask: Task<Bool, Never>?
    private let downloadsDirectory: URL
    private var activeFormat = VideoDownloaderFormat.compatibleMP4
    private var generation = UUID()
    private var didSweepStaleWorkspaces = false
    private var finalDestinationPath: String?
    private let prepareEngine: @Sendable () async throws -> URL
    private let prepareFFmpeg: @Sendable () async throws -> URL
    private let validateDownload: @Sendable (String?, URL) async throws -> URL

    init(
        prepareEngine: @escaping @Sendable () async throws -> URL = { try await VideoDownloadEngineInstaller.shared.resolveEngine() },
        prepareFFmpeg: @escaping @Sendable () async throws -> URL = { try await VideoDownloadEngineInstaller.shared.resolveFFmpeg() },
        downloadsDirectory: URL? = nil,
        validateDownload: @escaping @Sendable (String?, URL) async throws -> URL = { path, folder in
            try await Task.detached(priority: .utility) {
                try VideoDownloadService.validatedDestination(path: path, downloadsDirectory: folder)
            }.value
        }
    ) {
        self.prepareEngine = prepareEngine
        self.prepareFFmpeg = prepareFFmpeg
        self.validateDownload = validateDownload
        self.downloadsDirectory = downloadsDirectory ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
    }

    var isActive: Bool {
        phase == .preparing || phase == .downloading
    }

    func start(url: URL, preferences: WidgetPreferences) {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            fail(ServiceError.invalidURL)
            return
        }

        cancel(resetToIdle: false)
        let ticket = generation
        phase = .preparing
        progress = 0
        videoTitle = url.host
        destinationPath = nil
        finalDestinationPath = nil
        activeFormat = VideoDownloaderWidgetPreferences.format(in: preferences)
        statusMessage = L10n.tr("İndirme motoru hazırlanıyor")
        notifyChange()

        task = Task { [weak self] in
            guard let self else { return }
            do {
                guard await self.waitForCleanup() else { throw ServiceError.downloadFailed(L10n.tr("İndirme işlemi durdurulamadı; geçici dosyalar korunuyor.")) }
                guard self.generation == ticket else { return }
                try Task.checkCancellation()
                let executable = try await self.prepareEngine()
                guard self.generation == ticket else { return }
                try Task.checkCancellation()
                if VideoDownloaderWidgetPreferences.format(in: preferences) == .audioMP3 {
                    self.statusMessage = L10n.tr("MP3 dönüştürme motoru hazırlanıyor")
                } else {
                    self.statusMessage = L10n.tr("Video birleştirme motoru hazırlanıyor")
                }
                self.notifyChange()
                let ffmpegExecutable = try await self.prepareFFmpeg()
                guard self.generation == ticket else { return }
                try Task.checkCancellation()
                self.launchDownload(
                    executable: executable,
                    ffmpegExecutable: ffmpegExecutable,
                    url: url,
                    preferences: preferences
                )
            } catch is CancellationError {
                guard self.generation == ticket else { return }
                self.finishCancellation()
            } catch {
                guard self.generation == ticket else { return }
                self.onDiagnostic?(L10n.tr("Video motoru hazırlanamadı: \(error.localizedDescription)"))
                self.fail(error)
            }
        }
    }

    func cancel(resetToIdle: Bool = true) {
        generation = UUID()
        task?.cancel()
        task = nil
        if let activeJob { pendingCleanup = activeJob; self.activeJob = nil }
        if let reader = outputReader { Task.detached(priority: .utility) { _ = reader.finish() } }
        outputReader = nil
        process = nil
        let cleanup = startCleanup()
        guard resetToIdle else { return }
        guard let cleanup else { finishCancellation(); return }
        let ticket = generation
        statusMessage = L10n.tr("İndirme durduruluyor")
        notifyChange()
        Task { [weak self] in
            let success = await cleanup.value
            guard let self, self.generation == ticket else { return }
            if success { self.finishCancellation() }
            else { self.fail(ServiceError.downloadFailed(L10n.tr("İndirme işlemi durdurulamadı; geçici dosyalar korunuyor."))) }
        }
    }

    func cancelAndWait() async -> Bool {
        cancel(resetToIdle: false)
        return await waitForCleanup()
    }

    private func waitForCleanup() async -> Bool {
        guard let job = pendingCleanup, let cleanup = startCleanup() else { return true }
        let success = await cleanup.value
        if pendingCleanup === job {
            cleanupTask = nil
            if success { pendingCleanup = nil }
        }
        return success
    }

    private func startCleanup() -> Task<Bool, Never>? {
        if let cleanupTask { return cleanupTask }
        guard let job = pendingCleanup else { return nil }
        let cleanup = Task.detached(priority: .utility) { job.stopAndClean() }
        cleanupTask = cleanup
        Task { [weak self] in
            let success = await cleanup.value
            guard let self, self.pendingCleanup === job else { return }
            self.cleanupTask = nil
            if success { self.pendingCleanup = nil }
        }
        return cleanup
    }

    func revealLastDownload() {
        guard let destinationPath else {
            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            if let downloads { NSWorkspace.shared.open(downloads) }
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: destinationPath)])
    }

    nonisolated static let workspacePrefix = ".MacMaxxing-download-"
    nonisolated static let staleWorkspaceAge: TimeInterval = 3600

    /// Removes workspaces a crashed run left behind. Only directories with our prefix that were last touched
    /// more than `age` ago and that are not `keeping` are removed. Child processes are not tracked across
    /// launches, so none are killed.
    nonisolated static func removeStaleWorkspaces(
        in directory: URL, keeping: URL? = nil, olderThan age: TimeInterval = staleWorkspaceAge,
        now: Date = Date(), fileManager: FileManager = .default
    ) {
        guard let entries = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: []) else { return }
        for entry in entries where entry.lastPathComponent.hasPrefix(workspacePrefix) {
            if let keeping, entry.standardizedFileURL.path == keeping.standardizedFileURL.path { continue }
            guard let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey]),
                  values.isDirectory == true,
                  let modified = values.contentModificationDate,
                  now.timeIntervalSince(modified) > age else { continue }
            try? fileManager.removeItem(at: entry)
        }
    }

    private func sweepStaleWorkspacesOnce() {
        guard !didSweepStaleWorkspaces else { return }
        didSweepStaleWorkspaces = true
        let directory = downloadsDirectory
        let keeping = activeJob?.workspace
        Task.detached(priority: .utility) {
            Self.removeStaleWorkspaces(in: directory, keeping: keeping)
        }
    }

    private func launchDownload(
        executable: URL,
        ffmpegExecutable: URL?,
        url: URL,
        preferences: WidgetPreferences
    ) {
        sweepStaleWorkspacesOnce()
        let workspace = downloadsDirectory.appendingPathComponent(".MacMaxxing-download-" + UUID().uuidString, isDirectory: true)
        let process = Process()
        let pipe = Pipe()
        process.executableURL = executable
        process.standardOutput = pipe
        process.standardError = pipe
        process.arguments = Self.arguments(
            for: url,
            preferences: preferences,
            downloadsDirectory: downloadsDirectory,
            ffmpegExecutable: ffmpegExecutable,
            temporaryDirectory: workspace
        )
        let reader = VideoDownloadOutputReader(handle: pipe.fileHandleForReading)
        outputReader = reader

        pipe.fileHandleForReading.readabilityHandler = { [weak self, weak process] handle in
            guard reader.drain() else { return }
            Task { @MainActor [weak self, weak process] in
                guard let process else { return }
                self?.consume(reader.takeLines(), from: process)
            }
        }
        process.terminationHandler = { [weak self] finished in
            pipe.fileHandleForReading.readabilityHandler = nil
            let finalLines = reader.finish()
            Task { @MainActor [weak self] in
                self?.consume(finalLines, from: finished)
                self?.processFinished(finished, exitCode: finished.terminationStatus)
            }
        }

        do {
            try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try process.run()
            try? pipe.fileHandleForWriting.close()
            self.process = process
            activeJob = VideoDownloadJob(process: process, workspace: workspace)
            phase = .downloading
            statusMessage = activeFormat == .audioMP3 ? L10n.tr("Ses indiriliyor") : L10n.tr("Video indiriliyor")
            notifyChange()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            _ = reader.finish()
            outputReader = nil
            try? FileManager.default.removeItem(at: workspace)
            onDiagnostic?(L10n.tr("yt-dlp başlatılamadı: \(error.localizedDescription)"))
            fail(error)
        }
    }

    private func consume(_ lines: [String], from sourceProcess: Process) {
        guard process === sourceProcess else { return }
        for line in lines {
            if let update = Self.parseProgressLine(line) {
                phase = .downloading
                progress = update.progress
                if !update.title.isEmpty { videoTitle = update.title }
                statusMessage = activeFormat == .audioMP3 ? L10n.tr("Ses indiriliyor") : L10n.tr("Video indiriliyor")
                notifyChange()
            } else if line.hasPrefix("[download] Destination:") {
                destinationPath = String(line.dropFirst("[download] Destination:".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            } else if line.hasPrefix("[ExtractAudio] Destination:") {
                destinationPath = String(line.dropFirst("[ExtractAudio] Destination:".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            } else if line.hasPrefix("destination:") {
                finalDestinationPath = String(line.dropFirst("destination:".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                destinationPath = finalDestinationPath
            } else if line.lowercased().contains("error:") {
                statusMessage = Self.friendlyError(from: line)
                onDiagnostic?("yt-dlp: \(line)")
            }
        }
    }

    private func processFinished(_ finishedProcess: Process, exitCode: Int32) {
        guard process === finishedProcess else { return }
        pendingCleanup = activeJob
        activeJob = nil
        process = nil
        outputReader = nil
        task = nil
        let ticket = generation
        let finalPath = finalDestinationPath
        let cleanup = startCleanup()
        task = Task { [weak self] in
            let success = await cleanup?.value ?? true
            guard let self, self.generation == ticket else { return }
            if !success { self.fail(ServiceError.downloadFailed(L10n.tr("İndirme işlemi durdurulamadı; geçici dosyalar korunuyor."))) }
            else if exitCode == 0 {
                do {
                    let destination = try await self.validateDownload(finalPath, self.downloadsDirectory)
                    try Task.checkCancellation()
                    guard self.generation == ticket else { return }
                    self.destinationPath = destination.path
                    self.phase = .completed
                    self.progress = 1
                    self.statusMessage = L10n.tr("İndirilenler klasörüne kaydedildi")
                    self.task = nil
                    self.notifyChange()
                } catch {
                    guard self.generation == ticket, !Task.isCancelled else { return }
                    self.fail(error)
                }
            } else {
                self.onDiagnostic?(L10n.tr("yt-dlp \(exitCode) çıkış koduyla tamamlandı: \(self.statusMessage)"))
                self.fail(ServiceError.downloadFailed(self.statusMessage))
            }
        }
    }

    private func finishCancellation() {
        phase = .idle
        progress = 0
        statusMessage = L10n.tr("Video bağlantısını buraya bırak")
        notifyChange()
    }

    private func fail(_ error: Error) {
        phase = .failed
        progress = 0
        destinationPath = nil
        finalDestinationPath = nil
        task = nil
        statusMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        notifyChange()
    }

    private func notifyChange() {
        onStateChange?()
    }

    /// A successful process exit is insufficient: after_move must identify a
    /// readable, nonempty final file outside the job's temporary workspace.
    nonisolated static func validatedDestination(path: String?, downloadsDirectory: URL) throws -> URL {
        try Task.checkCancellation()
        let unavailable = ServiceError.downloadFailed(
            L10n.tr("İndirme tamamlandı ancak son dosya doğrulanamadı. İndirilenler klasörünü kontrol edin.")
        )
        guard let path, !path.isEmpty, (path as NSString).isAbsolutePath else { throw unavailable }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let folder = downloadsDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let resolved = url.resolvingSymlinksInPath()
        guard resolved.path.hasPrefix(folder.path + "/"),
              !resolved.pathComponents.dropFirst(folder.pathComponents.count)
                .contains(where: { $0.hasPrefix(".MacMaxxing-download-") }),
              !["part", "ytdl"].contains(url.pathExtension.lowercased()) else { throw unavailable }
        let descriptor = url.path.withCString { Darwin.open($0, O_RDONLY | O_NONBLOCK | O_NOFOLLOW) }
        guard descriptor >= 0 else { throw unavailable }
        defer { Darwin.close(descriptor) }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0,
              metadata.st_mode & S_IFMT == S_IFREG, metadata.st_size > 0 else { throw unavailable }
        try Task.checkCancellation()
        return url
    }

    nonisolated static func arguments(
        for url: URL,
        preferences: WidgetPreferences,
        downloadsDirectory: URL,
        ffmpegExecutable: URL? = nil,
        temporaryDirectory: URL? = nil
    ) -> [String] {
        let maximumHeight = VideoDownloaderWidgetPreferences.maximumHeight(in: preferences)
        let heightFilter = maximumHeight == 0 ? "" : "[height<=\(maximumHeight)]"
        let format: String
        switch VideoDownloaderWidgetPreferences.format(in: preferences) {
        case .compatibleMP4:
            format = "bestvideo[vcodec^=avc1]\(heightFilter)+bestaudio[acodec^=mp4a]/best[ext=mp4]\(heightFilter)/bestvideo\(heightFilter)+bestaudio/best\(heightFilter)/best"
        case .original:
            format = "bestvideo\(heightFilter)+bestaudio/best\(heightFilter)/best"
        case .audioMP3:
            format = "bestaudio/best"
        }

        var arguments = [
            // Kullanıcı/çalışma dizini yt-dlp yapılandırma dosyaları (ör. --exec) yüklenmesin.
            "--ignore-config",
            "--newline",
            "--no-playlist",
            "--no-warnings",
            "--progress",
            "--progress-template", "download:download:%(progress._percent_str)s|%(info.title)s",
            "--paths", downloadsDirectory.path,
            "--output", "%(title).180B [%(id)s].%(ext)s",
            "--print", "after_move:destination:%(filepath)s",
            "--format", format,
        ]
        switch VideoDownloaderWidgetPreferences.format(in: preferences) {
        case .compatibleMP4:
            arguments += ["--merge-output-format", "mp4"]
        case .audioMP3:
            arguments += ["--extract-audio", "--audio-format", "mp3", "--audio-quality", "0"]
        case .original:
            break
        }
        if let temporaryDirectory { arguments += ["--paths", "temp:" + temporaryDirectory.path] }
        if let ffmpegExecutable {
            arguments += ["--ffmpeg-location", ffmpegExecutable.path]
        }
        arguments += ["--", url.absoluteString]
        return arguments
    }

    nonisolated static func parseProgressLine(_ line: String) -> (progress: Double, title: String)? {
        guard line.hasPrefix("download:") else { return nil }
        let body = line.dropFirst("download:".count)
        let parts = body.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        guard let rawPercent = parts.first else { return nil }
        let cleaned = rawPercent.replacingOccurrences(of: "%", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let percent = Double(cleaned), percent.isFinite else { return nil }
        return (min(max(percent / 100, 0), 1), parts.count > 1 ? String(parts[1]) : "")
    }

    nonisolated static func friendlyError(from line: String) -> String {
        let lower = line.lowercased()
        if lower.contains("drm") { return L10n.tr("Bu video DRM ile korunuyor ve indirilemiyor.") }
        if lower.contains("login") || lower.contains("sign in") { return L10n.tr("Bu video için oturum açmak gerekiyor.") }
        if lower.contains("unsupported url") { return L10n.tr("Bu site veya bağlantı henüz desteklenmiyor.") }
        if lower.contains("requested format is not available") {
            return L10n.tr("Seçilen kalite bu videoda bulunamadı; başka bir kalite deneyin.")
        }
        if lower.contains("private video") { return L10n.tr("Bu video özel olduğu için indirilemiyor.") }
        return L10n.tr("Video indirilemedi; bağlantıyı ve erişim iznini kontrol edin.")
    }

    /// Expected Developer ID team identifier per downloaded tool name ("yt-dlp_macos", "ffmpeg").
    ///
    /// EMPTY BY DEFAULT: a same-origin SHA-256 sidecar cannot protect against a compromised origin,
    /// and a code signature would, but only if the upstream build is Developer-ID signed. To turn
    /// the check on, download the official macOS build, run
    /// `codesign -dv --verbose=4 <binary> 2>&1 | grep TeamIdentifier` and add
    /// `"yt-dlp_macos": "<TeamIdentifier>"` here. A listed tool is then rejected unless its
    /// signature validates against `anchor apple generic and certificate leaf[subject.OU] = "<team>"`.
    /// Tools not listed keep the checksum-only flow. Residual risk while a table is empty:
    /// a compromised origin can serve a binary together with a matching checksum.
    nonisolated static let expectedSignerTeams: [String: String] = [:]

    /// The code requirement a tool signed by `team` must satisfy; nil for a malformed team id.
    nonisolated static func signerRequirement(team: String) -> String? {
        guard !team.isEmpty, team.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
    }

    /// Passes when `toolName` has no expected team in `teams`; otherwise the file's signature must validate.
    nonisolated static func verifyCodeSignature(
        of file: URL, toolName: String, teams: [String: String] = VideoDownloadService.expectedSignerTeams
    ) -> Bool {
        guard let team = teams[toolName] else { return true }
        guard let requirementText = signerRequirement(team: team) else { return false }
        var staticCode: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(file as CFURL, [], &staticCode) == errSecSuccess, let staticCode,
              SecRequirementCreateWithString(requirementText as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecStaticCodeCheckValidity(staticCode, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), requirement) == errSecSuccess
    }

    nonisolated fileprivate static func installEngine() async throws -> URL {
        let fileManager = FileManager.default
        // Uygulama paketindeki kopya kod imzasıyla korunur; kullanıcı yazılabilir yollar kullanılmaz.
        if let path = Bundle.main.path(forResource: "yt-dlp_macos", ofType: nil, inDirectory: "Tools"),
           fileManager.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }

        let toolsDirectory = try toolsDirectory(fileManager: fileManager)
        let installedURL = toolsDirectory.appendingPathComponent("yt-dlp_macos")
        if verifiedInstalledTool(at: installedURL, fileManager: fileManager) {
            return installedURL
        }

        let releaseURL = URL(string: "https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest")!
        let (release, _) = try await BoundedNetworkDownload.data(from: releaseURL, maximumBytes: 1_024 * 1_024)
        guard let metadata = try JSONSerialization.jsonObject(with: release) as? [String: Any],
              let tag = metadata["tag_name"] as? String,
              tag.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else {
            throw ServiceError.checksumUnavailable
        }
        // Pin binary and checksum to one release even if "latest" changes mid-install.
        let base = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/download/")!.appendingPathComponent(tag)
        let binaryURL = base.appendingPathComponent("yt-dlp_macos")
        let checksumsURL = base.appendingPathComponent("SHA2-256SUMS")
        async let binaryResponse = BoundedNetworkDownload.data(from: binaryURL, maximumBytes: 128 * 1_024 * 1_024)
        async let checksumResponse = BoundedNetworkDownload.data(from: checksumsURL, maximumBytes: 1_024 * 1_024)
        let ((binary, binaryHTTP), (checksums, checksumHTTP)) = try await (binaryResponse, checksumResponse)
        guard binaryHTTP.statusCode == 200,
              checksumHTTP.statusCode == 200,
              let checksumText = String(data: checksums, encoding: .utf8),
              let expected = expectedChecksum(in: checksumText, filename: "yt-dlp_macos") else {
            throw ServiceError.checksumUnavailable
        }
        let actual = SHA256.hash(data: binary).map { String(format: "%02x", $0) }.joined()
        guard actual.caseInsensitiveCompare(expected) == .orderedSame else {
            throw ServiceError.checksumMismatch
        }

        let temporaryURL = toolsDirectory.appendingPathComponent("yt-dlp_macos.download")
        try binary.write(to: temporaryURL, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: temporaryURL.path)
        guard verifyCodeSignature(of: temporaryURL, toolName: "yt-dlp_macos") else {
            try? fileManager.removeItem(at: temporaryURL)
            throw ServiceError.checksumMismatch
        }
        removeInstalledTool(at: installedURL, fileManager: fileManager)
        try fileManager.moveItem(at: temporaryURL, to: installedURL)
        guard fileManager.isExecutableFile(atPath: installedURL.path) else {
            throw ServiceError.engineInstallationFailed
        }
        try recordInstalledTool(at: installedURL, fileManager: fileManager)
        return installedURL
    }

    nonisolated fileprivate static func installFFmpegEngine() async throws -> URL {
        let fileManager = FileManager.default
        if let path = Bundle.main.path(forResource: "ffmpeg", ofType: nil, inDirectory: "Tools"),
           fileManager.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }

        let toolsDirectory = try toolsDirectory(fileManager: fileManager)
        let installedURL = toolsDirectory.appendingPathComponent("ffmpeg")
        if verifiedInstalledTool(at: installedURL, fileManager: fileManager) {
            return installedURL
        }

#if arch(arm64)
        let architecture = "arm64"
#else
        let architecture = "amd64"
#endif
        // The build server's stable release channel can temporarily have no macOS artifact.
        // Its snapshot channel is continuously published with the same per-archive SHA-256 sidecar.
        let base = "https://ffmpeg.martin-riedl.de/redirect/latest/macos/\(architecture)/snapshot/ffmpeg.zip"
        guard let archiveURL = URL(string: base) else {
            throw ServiceError.engineInstallationFailed
        }
        let (archive, archiveResponse) = try await BoundedNetworkDownload.data(from: archiveURL, maximumBytes: 256 * 1_024 * 1_024)
        guard archiveResponse.statusCode == 200,
              let resolvedArchiveURL = archiveResponse.url,
              let checksumURL = URL(string: resolvedArchiveURL.absoluteString + ".sha256") else {
            throw ServiceError.engineInstallationFailed
        }
        let (checksum, checksumResponse) = try await BoundedNetworkDownload.data(from: checksumURL, maximumBytes: 1_024 * 1_024)
        guard checksumResponse.statusCode == 200,
              let checksumText = String(data: checksum, encoding: .utf8),
              let expected = expectedChecksum(in: checksumText, filename: "ffmpeg.zip") else {
            throw ServiceError.checksumUnavailable
        }
        let actual = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
        guard actual.caseInsensitiveCompare(expected) == .orderedSame else {
            throw ServiceError.checksumMismatch
        }

        let archiveFile = toolsDirectory.appendingPathComponent("ffmpeg.zip.download")
        let extractionDirectory = toolsDirectory.appendingPathComponent("ffmpeg-extract", isDirectory: true)
        defer {
            try? fileManager.removeItem(at: archiveFile)
            try? fileManager.removeItem(at: extractionDirectory)
        }
        try archive.write(to: archiveFile, options: .atomic)
        if fileManager.fileExists(atPath: extractionDirectory.path) {
            try fileManager.removeItem(at: extractionDirectory)
        }
        try fileManager.createDirectory(at: extractionDirectory, withIntermediateDirectories: true)

        guard ProcessCommandRunner.run(executablePath: "/usr/bin/ditto",
              arguments: ["-x", "-k", archiveFile.path, extractionDirectory.path], timeoutSeconds: 120) != nil,
              let extractedBinary = findExecutable(named: "ffmpeg", under: extractionDirectory, fileManager: fileManager) else {
            throw ServiceError.engineInstallationFailed
        }

        guard verifyCodeSignature(of: extractedBinary, toolName: "ffmpeg") else {
            throw ServiceError.checksumMismatch
        }
        removeInstalledTool(at: installedURL, fileManager: fileManager)
        try fileManager.copyItem(at: extractedBinary, to: installedURL)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: installedURL.path)
        guard fileManager.isExecutableFile(atPath: installedURL.path) else {
            throw ServiceError.engineInstallationFailed
        }
        try recordInstalledTool(at: installedURL, fileManager: fileManager)
        return installedURL
    }

    nonisolated private static func toolsDirectory(fileManager: FileManager) throws -> URL {
        let directory = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("MacMaxxing/Tools", isDirectory: true)
        try prepareToolsDirectory(directory, fileManager: fileManager)
        return directory
    }

    /// Araç klasörü yalnızca kullanıcıya açık olmalı; eski kurulumlarda da 0700'e sıkılaştırılır.
    nonisolated static func prepareToolsDirectory(_ directory: URL, fileManager: FileManager) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    nonisolated static func manifestURL(for tool: URL) -> URL {
        tool.deletingLastPathComponent().appendingPathComponent(tool.lastPathComponent + ".sha256")
    }

    nonisolated static func sha256Hex(ofFileAt url: URL) throws -> String {
        let descriptor = url.path.withCString { Darwin.open($0, O_RDONLY | O_NOFOLLOW) }
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG else {
            throw ServiceError.engineInstallationFailed
        }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1_024 * 1_024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Doğrulanmış SHA-256 değerini araçla yan yana, 0600 izinli bir manifeste yazar.
    nonisolated static func recordInstalledTool(at tool: URL, fileManager: FileManager) throws {
        do {
            let hash = try sha256Hex(ofFileAt: tool)
            let manifest = manifestURL(for: tool)
            try? fileManager.removeItem(at: manifest)
            let descriptor = manifest.path.withCString { Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600) }
            guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? handle.close() }
            try handle.write(contentsOf: Data(hash.utf8))
            try handle.synchronize()
        } catch {
            removeInstalledTool(at: tool, fileManager: fileManager)
            throw ServiceError.engineInstallationFailed
        }
    }

    /// Kurulu aracı çalıştırmadan önce özetini manifestle karşılaştırır. Manifest yoksa
    /// (eski kurulum) veya özet uyuşmazsa araç silinir ve doğrulanmış indirme yoluna düşülür.
    nonisolated static func verifiedInstalledTool(at tool: URL, fileManager: FileManager) -> Bool {
        guard fileManager.fileExists(atPath: tool.path) || fileManager.fileExists(atPath: manifestURL(for: tool).path) else {
            return false
        }
        if let manifestData = try? BoundedFileReader.read(manifestURL(for: tool), maximumBytes: 256),
           let recorded = String(data: manifestData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !recorded.isEmpty,
           fileManager.isExecutableFile(atPath: tool.path),
           let actual = try? sha256Hex(ofFileAt: tool),
           actual.caseInsensitiveCompare(recorded) == .orderedSame {
            return true
        }
        removeInstalledTool(at: tool, fileManager: fileManager)
        return false
    }

    nonisolated static func removeInstalledTool(at tool: URL, fileManager: FileManager) {
        try? fileManager.removeItem(at: tool)
        try? fileManager.removeItem(at: manifestURL(for: tool))
    }

    nonisolated private static func findExecutable(
        named name: String,
        under directory: URL,
        fileManager: FileManager
    ) -> URL? {
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }
        for case let url as URL in enumerator where url.lastPathComponent == name {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                return url
            }
        }
        return nil
    }

    nonisolated private static func expectedChecksum(in text: String, filename: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 2 else { continue }
            let candidate = String(parts.last!).trimmingCharacters(in: CharacterSet(charactersIn: "*"))
            if candidate == filename { return String(parts[0]) }
        }
        return nil
    }
}

/// Install each shared tool once even when a cancelled preparation overlaps its
/// replacement. Cancelling a download does not corrupt an installation in use.
private actor VideoDownloadEngineInstaller {
    static let shared = VideoDownloadEngineInstaller()
    private var engine: Task<URL, Error>?
    private var ffmpeg: Task<URL, Error>?

    func resolveEngine() async throws -> URL {
        if let engine { return try await engine.value }
        let task = Task.detached { try await VideoDownloadService.installEngine() }
        engine = task
        defer { engine = nil }
        return try await task.value
    }

    func resolveFFmpeg() async throws -> URL {
        if let ffmpeg { return try await ffmpeg.value }
        let task = Task.detached { try await VideoDownloadService.installFFmpegEngine() }
        ffmpeg = task
        defer { ffmpeg = nil }
        return try await task.value
    }
}

enum VideoDownloaderFormat: String, Codable, CaseIterable, Equatable, Sendable {
    case compatibleMP4
    case original
    case audioMP3

    var title: String {
        switch self {
        case .compatibleMP4: return L10n.tr("Uyumlu MP4")
        case .original: return L10n.tr("Orijinal biçim")
        case .audioMP3: return L10n.tr("Yalnızca ses (MP3)")
        }
    }
}

enum VideoDownloaderWidgetPreferences {
    static let formatKey = "videoFormat"
    static let maximumHeightKey = "maximumVideoHeight"
    static let defaultFormat = VideoDownloaderFormat.compatibleMP4
    static let defaultMaximumHeight = 1080
    static let allowedMaximumHeights = [0, 720, 1080, 1440, 2160]

    static func format(in preferences: WidgetPreferences) -> VideoDownloaderFormat {
        VideoDownloaderFormat(rawValue: preferences.text(formatKey, default: defaultFormat.rawValue))
            ?? defaultFormat
    }

    static func maximumHeight(in preferences: WidgetPreferences) -> Int {
        let value = preferences.integer(maximumHeightKey, default: defaultMaximumHeight)
        return allowedMaximumHeights.contains(value) ? value : defaultMaximumHeight
    }
}

enum VideoDownloadPhase: String, Equatable, Sendable {
    case idle
    case preparing
    case downloading
    case completed
    case failed
}
