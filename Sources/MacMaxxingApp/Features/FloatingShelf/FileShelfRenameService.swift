import AppKit
import MacMaxxingCore

enum FileShelfRenameError: LocalizedError, Equatable {
    case emptyName
    case invalidCharacters
    case tooLong
    case alreadyExists(String)
    case missingSource
    case shelfUnavailable
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .emptyName: return L10n.tr("Ad boş olamaz.")
        case .invalidCharacters: return L10n.tr("Ad “/” veya “:” içeremez.")
        case .tooLong: return L10n.tr("Ad çok uzun.")
        case .alreadyExists(let name): return L10n.tr("“\(name)” adlı bir öğe zaten var.")
        case .missingSource: return L10n.tr("Dosya bulunamadı.")
        case .shelfUnavailable: return L10n.tr("Raf şu anda kullanılamıyor.")
        case .failed(let message): return message
        }
    }
}

/// Renames a shelf file on disk and keeps the shelf entry in place.
enum FileShelfRenameService {
    /// Validates what the user typed. When the original has an extension and the new name has none,
    /// the original extension is kept.
    static func validatedName(_ input: String, originalName: String) throws -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != ".." else { throw FileShelfRenameError.emptyName }
        guard !trimmed.contains("/"), !trimmed.contains(":") else { throw FileShelfRenameError.invalidCharacters }
        let originalExtension = (originalName as NSString).pathExtension
        var name = trimmed
        if (name as NSString).pathExtension.isEmpty, !originalExtension.isEmpty, !name.hasSuffix(".") {
            name += "." + originalExtension
        }
        guard name.utf8.count <= 255 else { throw FileShelfRenameError.tooLong }
        return name
    }

    /// Renames the file at `path`; returns its new location. Never overwrites.
    @discardableResult
    static func rename(path: String, to newName: String) throws -> URL {
        let source = URL(fileURLWithPath: path)
        let manager = FileManager.default
        guard manager.fileExists(atPath: path) else { throw FileShelfRenameError.missingSource }
        let name = try validatedName(newName, originalName: source.lastPathComponent)
        if name == source.lastPathComponent { return source }
        let destination = source.deletingLastPathComponent().appendingPathComponent(name)
        // A case-only change on a case-insensitive volume points at the same file; that is allowed.
        let sameFile = destination.path.lowercased() == source.path.lowercased()
        if !sameFile, manager.fileExists(atPath: destination.path) {
            throw FileShelfRenameError.alreadyExists(name)
        }
        do {
            try manager.moveItem(at: source, to: destination)
        } catch {
            throw FileShelfRenameError.failed(error.localizedDescription)
        }
        return destination
    }

    /// Renames a shelf entry: files on disk, text and links by label only.
    @MainActor
    @discardableResult
    static func rename(item: FileShelfItem, to input: String, in store: FileShelfStore) throws -> FileShelfItem {
        let updated: FileShelfItem
        switch item.kind {
        case .file:
            let url = try rename(path: item.path, to: input)
            updated = FileShelfItem(name: url.lastPathComponent, path: url.path, kind: .file)
        case .text, .link:
            let label = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            guard !label.isEmpty else { throw FileShelfRenameError.emptyName }
            updated = FileShelfItem(name: String(label.prefix(70)), path: item.path, kind: item.kind)
        }
        guard store.replace(path: item.path, with: updated) else { throw FileShelfRenameError.shelfUnavailable }
        return updated
    }
}

extension IslandModel {
    /// Renames through the live shelf and refreshes every shelf surface.
    func renameShelfItem(_ item: FileShelfItem, to name: String) throws {
        guard let live = shelf as? LiveFileShelfService else { throw FileShelfRenameError.shelfUnavailable }
        try FileShelfRenameService.rename(item: item, to: name, in: live.store)
        reloadShelf()
        onShelfChanged?()
    }
}

/// The small themed prompt shared by the island shelf and the floating shelf.
@MainActor
enum FileShelfRenamePrompt {
    static func present(item: FileShelfItem, model: IslandModel) {
        let field = NSTextField(string: item.name)
        field.frame = NSRect(x: 0, y: 0, width: 420, height: 28)
        field.placeholderString = L10n.tr("Yeni ad")
        field.setAccessibilityLabel(L10n.tr("Yeni ad"))
        let alert = AppThemedAlert()
        alert.messageText = L10n.tr("Yeniden adlandır")
        alert.informativeText = item.kind == .file
            ? L10n.tr("Dosyanın adı diskte de değişir. Uzantıyı yazmazsan korunur.")
            : L10n.tr("Yalnızca rafta görünen ad değişir.")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: L10n.tr("Yeniden adlandır"))
        alert.addButton(withTitle: L10n.tr("Vazgeç"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try model.renameShelfItem(item, to: field.stringValue)
        } catch {
            let alert = AppThemedAlert()
            alert.messageText = L10n.tr("Yeniden adlandırılamadı")
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            alert.runModal()
        }
    }
}
