import AppKit
import Foundation
import MacMaxxingCore

@MainActor
enum FileShelfActionService {
    @discardableResult
    static func open(path: String) -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return false }
        return NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    @discardableResult
    static func reveal(path: String) -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return false }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        return true
    }

    @discardableResult
    static func copyFile(path: String) -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.writeObjects([URL(fileURLWithPath: path) as NSURL])
    }

    @discardableResult
    static func copyPath(path: String) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setString(path, forType: .string)
    }

    static func revealFirstItem(in snapshot: FileShelfSnapshot) {
        guard let url = firstURL(in: snapshot) else {
            return
        }

        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func previewFirstItem(in snapshot: FileShelfSnapshot) {
        guard let url = firstURL(in: snapshot) else {
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
        process.arguments = ["-p", url.path]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try? process.run()
    }

    private static func firstURL(in snapshot: FileShelfSnapshot) -> URL? {
        guard let path = snapshot.firstExistingItem(fileExists: FileManager.default.fileExists(atPath:))?.path else {
            return nil
        }

        return URL(fileURLWithPath: path)
    }
}
