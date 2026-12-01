import AppKit
import Foundation

@MainActor
final class AppLogStore {
    private let fileURL: URL
    private let formatter: ISO8601DateFormatter
    private let writer: AppLogWriter
    private var permissionMessages: [String: Date] = [:]

    init(
        fileManager: FileManager = .default,
        formatter: ISO8601DateFormatter = ISO8601DateFormatter(),
        fileURL: URL? = nil,
        limits: AppLogWriter.Limits = .init()
    ) {
        self.formatter = formatter
        let supportDirectory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let directory = supportDirectory.appendingPathComponent("MacMaxxing", isDirectory: true)
        self.fileURL = fileURL ?? directory.appendingPathComponent("MacMaxxing.log")
        writer = AppLogWriter(fileURL: self.fileURL, limits: limits)
    }

    var path: String {
        fileURL.path
    }

    func record(_ message: String) {
        let now = Date()
        if message.hasSuffix("izni gerekiyor") {
            if let last = permissionMessages[message], now.timeIntervalSince(last) >= 0,
               now.timeIntervalSince(last) < 30 { return }
            if permissionMessages.count >= 32 { permissionMessages.removeAll() }
            permissionMessages[message] = now
        }
        let budget = max(0, writer.maximumLineBytes - 80)
        let prefix = message.utf8.prefix(budget + 1)
        let truncated = String(decoding: prefix.prefix(budget), as: UTF8.self)
        let line = "[\(formatter.string(from: now))] \(truncated)\(prefix.count > budget ? "…" : "")\n"
        writer.record(Data(line.utf8))
    }

    @discardableResult func flush() async -> Bool { await writer.flush() }

    func reveal() {
        Task { [writer, fileURL] in
            _ = await writer.flush()
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
        }
    }
}
