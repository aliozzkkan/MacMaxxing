import Foundation

/// A package as it lives in a source folder, ready for the static checks.
/// (Named `WidgetPackageDirectorySource` because `WidgetPackageSource` is the v1 data-source enum.)
public struct WidgetPackageDirectorySource {
    public let envelope: WidgetPackageEnvelope
    public let script: String?
    /// Locale code -> release note text (`tr` and `en` are required).
    public let releaseNotes: [String: String]
    public let directory: URL

    public init(envelope: WidgetPackageEnvelope, script: String?, releaseNotes: [String: String], directory: URL) {
        self.envelope = envelope
        self.script = script
        self.releaseNotes = releaseNotes
        self.directory = directory
    }
}

public enum WidgetPackageDirectoryError: Error, Equatable, LocalizedError {
    case missingFile(String)
    case unreadableFile(String)
    case missingRequiredViews([String])
    case releaseNotesIncomplete

    public var errorDescription: String? {
        switch self {
        case .missingFile(let path): return L10n.tr("Paket dosyası bulunamadı: \(path)")
        case .unreadableFile(let path): return L10n.tr("Paket dosyası okunamadı: \(path)")
        case .missingRequiredViews(let sizes): return L10n.tr("Zorunlu görünümler eksik: \(sizes.joined(separator: ", "))")
        case .releaseNotesIncomplete: return L10n.tr("Sürüm notları Türkçe ve İngilizce olmalı.")
        }
    }
}

/// Layout: `manifest.json`, `views/<size>.json|detail.json|settings.json`, `script.js` (optional),
/// `locales/<lang>.json`, `release-notes.json`.
public enum WidgetPackageDirectoryReader {
    private static let requiredViewKeys = ["2x3", "2x4"]

    public static func read(directory: URL) throws -> WidgetPackageDirectorySource {
        let fileManager = FileManager.default

        let localeFiles = jsonFiles(in: directory.appendingPathComponent("locales"))
        var locales: [String: [String: String]] = [:]
        for file in localeFiles {
            locales[file.deletingPathExtension().lastPathComponent] = try decode(file, as: [String: String].self, base: directory)
        }

        let manifestURL = directory.appendingPathComponent("manifest.json")
        guard fileManager.fileExists(atPath: manifestURL.path) else { throw WidgetPackageDirectoryError.missingFile("manifest.json") }
        let manifest = try decodeManifest(manifestURL, localeCodes: locales.keys.sorted(), base: directory)

        var views: [String: WidgetViewNode] = [:]
        for file in jsonFiles(in: directory.appendingPathComponent("views")) {
            views[file.deletingPathExtension().lastPathComponent] = try decode(file, as: WidgetViewNode.self, base: directory)
        }
        let missing = requiredViewKeys.filter { views[$0] == nil }
        guard missing.isEmpty else { throw WidgetPackageDirectoryError.missingRequiredViews(missing) }

        var script: String?
        let scriptURL = directory.appendingPathComponent("script.js")
        if fileManager.fileExists(atPath: scriptURL.path) {
            guard let text = try? String(contentsOf: scriptURL, encoding: .utf8) else {
                throw WidgetPackageDirectoryError.unreadableFile("script.js")
            }
            script = text
        }

        let notesURL = directory.appendingPathComponent("release-notes.json")
        guard fileManager.fileExists(atPath: notesURL.path) else { throw WidgetPackageDirectoryError.missingFile("release-notes.json") }
        let releaseNotes = try decode(notesURL, as: [String: String].self, base: directory)
        for code in ["tr", "en"] {
            guard let note = releaseNotes[code], !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw WidgetPackageDirectoryError.releaseNotesIncomplete
            }
        }

        let envelope = WidgetPackageEnvelope(manifest: manifest, views: views, script: script, locales: locales)
        return WidgetPackageDirectorySource(envelope: envelope, script: script, releaseNotes: releaseNotes, directory: directory)
    }

    /// Canonical envelope bytes: sorted keys, no whitespace, no escaped slashes, one trailing newline.
    /// Two calls on the same source return identical bytes.
    public static func pack(_ source: WidgetPackageDirectorySource) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(source.envelope)
        data.append(0x0A)
        return data
    }

    // MARK: Helpers

    private static func jsonFiles(in directory: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func relativePath(_ url: URL, base: URL) -> String {
        let full = url.standardizedFileURL.path
        let root = base.standardizedFileURL.path
        return full.hasPrefix(root + "/") ? String(full.dropFirst(root.count + 1)) : url.lastPathComponent
    }

    private static func decode<T: Decodable>(_ url: URL, as type: T.Type, base: URL) throws -> T {
        guard let data = try? Data(contentsOf: url), let value = try? JSONDecoder().decode(T.self, from: data) else {
            throw WidgetPackageDirectoryError.unreadableFile(relativePath(url, base: base))
        }
        return value
    }

    /// Source manifests may leave out the lists that default to empty and `languages`
    /// (derived from the `locales/` files); everything else must be present.
    private static func decodeManifest(_ url: URL, localeCodes: [String], base: URL) throws -> WidgetPackageV2Manifest {
        let path = relativePath(url, base: base)
        guard let data = try? Data(contentsOf: url),
              var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw WidgetPackageDirectoryError.unreadableFile(path)
        }
        if object["languages"] == nil { object["languages"] = localeCodes }
        if object["capabilities"] == nil { object["capabilities"] = [Any]() }
        if object["allowedNetworkHosts"] == nil { object["allowedNetworkHosts"] = [Any]() }
        if object["defaultSettings"] == nil { object["defaultSettings"] = [String: Any]() }
        guard let patched = try? JSONSerialization.data(withJSONObject: object),
              let manifest = try? JSONDecoder().decode(WidgetPackageV2Manifest.self, from: patched) else {
            throw WidgetPackageDirectoryError.unreadableFile(path)
        }
        return manifest
    }
}
