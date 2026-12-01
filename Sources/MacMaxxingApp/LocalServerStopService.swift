import AppKit
import Darwin
import MacMaxxingCore

@MainActor
enum LocalServerStopService {
    enum Result { case stopped, cancelled, failed }
    private static var stoppingPIDs = Set<Int>()

    static func stop(
        _ server: LocalServerMetadata,
        identify: @Sendable (LocalServerMetadata) async -> String? = { server in
            await Task.detached(priority: .userInitiated) { currentIdentity(of: server) }.value
        },
        confirm: @MainActor (LocalServerMetadata) -> Bool = confirmStop,
        terminate: (Int32) -> Bool = { kill($0, SIGTERM) == 0 }
    ) async -> Result {
        guard server.pid > 1, server.pid <= Int(Int32.max), server.pid != Int(getpid()),
              (1...65535).contains(server.port) else { return .failed }
        guard stoppingPIDs.insert(server.pid).inserted else { return .cancelled }
        defer { stoppingPIDs.remove(server.pid) }
        guard let identity = await identify(server), !Task.isCancelled else { return .failed }
        guard confirm(server) else { return .cancelled }
        guard await identify(server) == identity, !Task.isCancelled else { return .failed }
        return terminate(Int32(server.pid)) ? .stopped : .failed
    }

    private static func confirmStop(_ server: LocalServerMetadata) -> Bool {
        let alert = AppThemedAlert()
        alert.messageText = L10n.tr("Yerel sunucu durdurulsun mu?")
        alert.informativeText = L10n.tr("\(server.port) portunu kullanan \(server.pid) numaralı işlem kapatılacak. Kaydedilmemiş işler etkilenebilir.")
        alert.addButton(withTitle: L10n.tr("İşlemi durdur"))
        alert.addButton(withTitle: L10n.tr("Vazgeç"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    nonisolated private static func currentIdentity(of server: LocalServerMetadata) -> String? {
        let owner = ProcessCommandRunner.run(executablePath: "/bin/ps",
            arguments: ["-p", "\(server.pid)", "-o", "uid="], timeoutSeconds: 2)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard owner == "\(getuid())" else { return nil }
        let listener = ProcessCommandRunner.run(executablePath: "/usr/sbin/lsof",
            arguments: ["-nP", "-a", "-p", "\(server.pid)", "-iTCP:\(server.port)", "-sTCP:LISTEN"],
            timeoutSeconds: 3) ?? ""
        guard listener.contains(":\(server.port)"), listener.contains("LISTEN") else { return nil }
        guard let started = ProcessCommandRunner.run(executablePath: "/bin/ps",
            arguments: ["-p", "\(server.pid)", "-o", "lstart="], timeoutSeconds: 2)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !started.isEmpty else { return nil }
        return started
    }
}
