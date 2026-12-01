import AppKit
import Darwin
import Foundation
import MacMaxxingCore

/// Protects preference-backed user collections before replacing a damaged source.
/// A bad sibling does not prevent readable records from being opened.
@MainActor
final class PreferenceCollectionStore<Element: Codable & Equatable> {
    enum Issue: Hashable {
        case damaged(backup: URL?, error: String?)
        case saveFailed(String)
    }

    private let key: String
    private let title: String
    private let defaults: UserDefaults
    private let directory: URL
    private let normalize: ([Element]) -> [Element]
    private let writeRecovery: (Data, URL) throws -> Void
    private let report: ((Issue) -> Void)?
    private var cachedSource: Data?
    private var cachedElements: [Element] = []
    private var cachedDamage = false
    private var recoverySource: Data?
    private var recoveryURL: URL?
    private var reportedIssues: Set<Issue> = []

    init(
        key: String,
        title: String,
        defaults: UserDefaults = AppPreferences.shared,
        recoveryDirectory: URL? = nil,
        normalize: @escaping ([Element]) -> [Element] = { $0 },
        writeRecovery: @escaping (Data, URL) throws -> Void = PreferenceRecoveryFile.write,
        report: ((Issue) -> Void)? = nil
    ) {
        self.key = key
        self.title = title
        self.defaults = defaults
        self.directory = recoveryDirectory ?? PreferenceRecoveryFile.directory
        self.normalize = normalize
        self.writeRecovery = writeRecovery
        self.report = report
    }

    func load() -> [Element] {
        guard let source = source() else {
            cachedSource = nil
            cachedElements = []
            cachedDamage = false
            return []
        }
        if cachedSource == source.bytes { return cachedElements }
        let decoded = decode(source)
        cachedSource = source.bytes
        cachedElements = decoded.elements
        cachedDamage = decoded.damaged
        if decoded.damaged { _ = preserve(source) }
        else { reportedIssues.removeAll() }
        return cachedElements
    }

    @discardableResult
    func save(_ elements: [Element]) -> Bool {
        do {
            let encoded = try JSONEncoder().encode(elements)
            guard protectCurrentSource() else { return false }
            defaults.set(encoded, forKey: key)
            cachedSource = encoded
            cachedElements = elements
            cachedDamage = false
            recoverySource = nil
            recoveryURL = nil
            reportedIssues.removeAll()
            return true
        } catch {
            notify(.saveFailed(error.localizedDescription))
            return false
        }
    }

    @discardableResult
    func clear() -> Bool {
        guard protectCurrentSource() else { return false }
        defaults.removeObject(forKey: key)
        cachedSource = nil
        cachedElements = []
        cachedDamage = false
        recoverySource = nil
        recoveryURL = nil
        reportedIssues.removeAll()
        return true
    }

    private struct Source {
        let bytes: Data
        let isJSON: Bool
        let canRecover: Bool
    }

    private func source() -> Source? {
        guard let value = defaults.object(forKey: key) else { return nil }
        if let data = value as? Data { return Source(bytes: data, isJSON: true, canRecover: true) }
        // Preserve the type and value of a malformed preference as a plist.
        // UserDefaults supports property-list values, so this is lossless.
        guard let data = try? PropertyListSerialization.data(
            fromPropertyList: ["key": key, "value": value], format: .binary, options: 0
        ) else { return Source(bytes: Data(), isJSON: false, canRecover: false) }
        return Source(bytes: data, isJSON: false, canRecover: true)
    }

    private func decode(_ source: Source) -> (elements: [Element], damaged: Bool) {
        guard source.isJSON,
              let decoded = try? JSONDecoder().decode(RecoverablePreferenceArray<Element>.self, from: source.bytes)
        else { return ([], true) }
        let elements = normalize(decoded.elements)
        return (elements, decoded.damaged || elements != decoded.elements)
    }

    private func protectCurrentSource() -> Bool {
        guard let source = source() else { return true }
        // Autosaving a healthy editor should not decode the entire collection
        // again on every keystroke. Re-check only a changed external source.
        let damaged = source.bytes == cachedSource ? cachedDamage : decode(source).damaged
        guard damaged else { return true }
        return preserve(source, forMutation: true)
    }

    private func preserve(_ source: Source, forMutation: Bool = false) -> Bool {
        guard source.canRecover else {
            reportRecoveryFailure(CocoaError(.fileWriteInapplicableStringEncoding), forMutation: forMutation)
            return false
        }
        // Never use an absent or removed backup as permission to overwrite.
        if recoverySource == source.bytes, let recoveryURL,
           let bytes = try? BoundedFileReader.read(recoveryURL, maximumBytes: source.bytes.count),
           bytes == source.bytes { return true }
        let safeKey = String(key.filter { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }.prefix(80))
        let url = directory.appendingPathComponent(safeKey + "-recovery-" + UUID().uuidString)
            .appendingPathExtension(source.isJSON ? "json" : "plist")
        do {
            try writeRecovery(source.bytes, url)
            recoverySource = source.bytes
            recoveryURL = url
            notify(.damaged(backup: url, error: nil))
            return true
        } catch {
            reportRecoveryFailure(error, forMutation: forMutation)
            return false
        }
    }

    private func reportRecoveryFailure(_ error: Error, forMutation: Bool) {
        if forMutation {
            notify(.saveFailed(L10n.tr("Kurtarma kopyası oluşturulamadı. Özgün kayıt korunuyor; bu oturumdaki değişiklikler henüz kaydedilmedi.")
                + "\n\n" + error.localizedDescription))
        } else { notify(.damaged(backup: nil, error: error.localizedDescription)) }
    }

    private func notify(_ issue: Issue) {
        guard reportedIssues.insert(issue).inserted else { return }
        if let report { report(issue); return }
        let title = title
        // Do not open a modal window during construction or a SwiftUI update.
        DispatchQueue.main.async {
            let alert = AppThemedAlert()
            alert.alertStyle = .warning
            let backup: URL?
            switch issue {
            case .damaged(let url, let error):
                alert.messageText = L10n.tr("\(title): bazı kayıtlar okunamadı")
                alert.informativeText = L10n.tr("Okunabilen öğeler yüklendi. Özgün kayıt korunuyor; kurtarma kopyası oluşturulmadan üzerine yazılmaz.")
                if let error { alert.informativeText += "\n\n" + error }
                backup = url
            case .saveFailed(let message):
                alert.messageText = L10n.tr("\(title): kayıt tamamlanamadı")
                alert.informativeText = message
                backup = nil
            }
            if backup != nil { alert.addButton(withTitle: L10n.tr("Finder'da Göster")) }
            alert.addButton(withTitle: L10n.tr("Tamam"))
            if alert.runModal() == .alertFirstButtonReturn, let backup {
                NSWorkspace.shared.activateFileViewerSelecting([backup])
            }
        }
    }
}

private struct RecoverablePreferenceArray<Element: Decodable>: Decodable {
    var elements: [Element] = []
    var damaged = false
    init(from decoder: Decoder) throws {
        var array = try decoder.unkeyedContainer()
        while !array.isAtEnd {
            let entry = try array.superDecoder()
            do { elements.append(try Element(from: entry)) }
            catch { damaged = true }
        }
    }
}

enum PreferenceRecoveryFile {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("MacMaxxing/Recovery", isDirectory: true)
    }

    static func write(_ data: Data, to url: URL) throws {
        let parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
        let fd = url.path.withCString { Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600) }
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var complete = false
        defer { try? handle.close(); if !complete { try? FileManager.default.removeItem(at: url) } }
        try handle.write(contentsOf: data)
        try handle.synchronize()
        let directoryFD = parent.path.withCString { Darwin.open($0, O_RDONLY | O_DIRECTORY) }
        guard directoryFD >= 0 else { throw POSIXError(.EIO) }
        defer { Darwin.close(directoryFD) }
        guard fsync(directoryFD) == 0 else { throw POSIXError(.EIO) }
        complete = true
    }
}

protocol PreferenceIdentifiedRecord {
    var id: UUID { get set }
}

func preservingUniquePreferenceIDs<Element: PreferenceIdentifiedRecord>(_ elements: [Element]) -> [Element] {
    var ids = Set<UUID>()
    return elements.map { element in
        var element = element
        if !ids.insert(element.id).inserted {
            repeat { element.id = UUID() } while !ids.insert(element.id).inserted
        }
        return element
    }
}
