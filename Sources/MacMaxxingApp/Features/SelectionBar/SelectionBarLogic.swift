import AppKit
import Foundation
import MacMaxxingCore
import NaturalLanguage

// MARK: - Selection snapshot and trigger policy

/// What the accessibility layer reported about the current selection. `rect` is in AppKit screen coordinates.
struct SelectionSnapshot: Equatable, Sendable {
    var text: String
    var rect: CGRect?
    var isSecure: Bool
    var bundleID: String?
    var processID: pid_t
}

/// Why a mouse gesture did not produce a bar.
enum SelectionIgnoreReason: Equatable {
    case gestureTooSmall, modifierGesture, ownApp, excludedApp, secureField, tooShort, tooLong
}

enum SelectionTriggerDecision: Equatable {
    case show(String)
    case ignore(SelectionIgnoreReason)
}

enum SelectionTriggerPolicy {
    static let minimumDragDistance: CGFloat = 4
    static let maximumLength = 20_000
    static let absoluteMinimumLength = 2
    static let lengthRange = 2...20

    /// A drag of at least 4 pt, or a double/triple click.
    static func gestureQualifies(dragDistance: CGFloat, clickCount: Int) -> Bool {
        dragDistance >= minimumDragDistance || clickCount >= 2
    }

    /// Command, Option and Control held during the click mean a window/selection gesture of another tool.
    static func isModifierGesture(_ flags: NSEvent.ModifierFlags) -> Bool {
        !flags.intersection([.command, .option, .control]).isEmpty
    }

    /// First stage: decides before touching accessibility whether the gesture is worth reading.
    static func gestureDecision(dragDistance: CGFloat, clickCount: Int, modifiers: NSEvent.ModifierFlags) -> SelectionIgnoreReason? {
        if isModifierGesture(modifiers) { return .modifierGesture }
        if !gestureQualifies(dragDistance: dragDistance, clickCount: clickCount) { return .gestureTooSmall }
        return nil
    }

    /// Second stage: validates what was read.
    static func evaluate(snapshot: SelectionSnapshot, settings: SelectionBarSettings, ownBundleID: String?) -> SelectionTriggerDecision {
        if let id = snapshot.bundleID {
            if id == ownBundleID { return .ignore(.ownApp) }
            if settings.excludedBundleIDs.contains(id) { return .ignore(.excludedApp) }
        }
        if snapshot.isSecure { return .ignore(.secureField) }
        let count = snapshot.text.count
        if count > maximumLength { return .ignore(.tooLong) }
        if count < max(absoluteMinimumLength, settings.minimumLength) { return .ignore(.tooShort) }
        return .show(snapshot.text)
    }
}

// MARK: - Placement

enum SelectionBarPlacement {
    static let gap: CGFloat = 8
    static let edgeInset: CGFloat = 6
    /// Selections taller than this (multi-line) are anchored at the pointer instead of their middle.
    static let tallSelection: CGFloat = 60

    struct Result: Equatable {
        var frame: CGRect
        var isAbove: Bool
    }

    /// All rectangles are in AppKit screen coordinates (origin bottom-left).
    static func place(selection: CGRect?, anchor: CGPoint, size: CGSize, visible: CGRect, gap: CGFloat = gap) -> Result {
        let target = selection ?? CGRect(x: anchor.x, y: anchor.y, width: 0, height: 0)
        let centerX = (selection.map { $0.height > tallSelection } ?? true) ? anchor.x : target.midX
        var x = centerX - size.width / 2
        x = min(max(x, visible.minX + edgeInset), max(visible.minX + edgeInset, visible.maxX - size.width - edgeInset))
        var y = target.maxY + gap
        var above = true
        if y + size.height > visible.maxY - edgeInset {
            y = target.minY - gap - size.height
            above = false
        }
        y = min(max(y, visible.minY + edgeInset), max(visible.minY + edgeInset, visible.maxY - size.height - edgeInset))
        return Result(frame: CGRect(origin: CGPoint(x: x, y: y), size: size), isAbove: above)
    }

    /// Converts an accessibility rect (origin top-left of the primary screen) to AppKit coordinates.
    static func appKitRect(fromAX rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

// MARK: - Text kind detection

enum SelectionTextKind: Equatable {
    case url(URL)
    case email(String)
    case plain

    static func detect(_ text: String) -> SelectionTextKind {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 2_000,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return .plain }
        if isEmail(trimmed) { return .email(trimmed) }
        if let url = webURL(trimmed) { return .url(url) }
        return .plain
    }

    private static func isEmail(_ text: String) -> Bool {
        let pattern = #"^[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}$"#
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    private static func webURL(_ text: String) -> URL? {
        let lower = text.lowercased()
        var candidate = text
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            // keep as typed
        } else if lower.hasPrefix("www.") || looksLikeDomain(text) {
            candidate = "https://" + text
        } else {
            return nil
        }
        guard let url = URL(string: candidate), let host = url.host, host.contains(".") else { return nil }
        return url
    }

    private static func looksLikeDomain(_ text: String) -> Bool {
        let host = text.split(separator: "/", maxSplits: 1).first.map(String.init) ?? text
        let pattern = #"^([A-Za-z0-9\-]+\.)+[A-Za-z]{2,}(:\d+)?$"#
        guard host.range(of: pattern, options: .regularExpression) != nil else { return false }
        // Avoid treating file names such as "notlar.txt" as sites: require a well known TLD.
        let withoutPort = host.split(separator: ":").first.map(String.init) ?? host
        let tld = withoutPort.split(separator: ".").last.map { String($0).lowercased() } ?? ""
        let common: Set<String> = ["com", "net", "org", "io", "app", "dev", "co", "tr", "edu", "gov", "info", "ai", "me", "tv", "xyz", "de", "uk", "fr", "ru", "jp", "cn"]
        return common.contains(tld)
    }
}

// MARK: - Text transforms

enum SelectionTextTransform: String, CaseIterable, Sendable {
    case uppercase, lowercase, titleCase, cleanWhitespace

    var title: String {
        switch self {
        case .uppercase: return L10n.tr("Büyük harf")
        case .lowercase: return L10n.tr("Küçük harf")
        case .titleCase: return L10n.tr("Baş Harfler")
        case .cleanWhitespace: return L10n.tr("Boşlukları temizle")
        }
    }

    func apply(to text: String, locale: Locale? = nil) -> String {
        let locale = locale ?? SelectionTextTools.locale(for: text)
        switch self {
        case .uppercase: return text.uppercased(with: locale)
        case .lowercase: return text.lowercased(with: locale)
        case .titleCase: return SelectionTextTools.titleCased(text, locale: locale)
        case .cleanWhitespace: return SelectionTextTools.cleanedWhitespace(text)
        }
    }
}

struct SelectionTextStats: Equatable {
    var characters: Int
    var words: Int
    var lines: Int
}

enum SelectionTextTools {
    static let turkishLocale = Locale(identifier: "tr_TR")
    static let neutralLocale = Locale(identifier: "en_US")

    /// Turkish casing (i/İ, ı/I) only for text that is Turkish; English "title" must never become "TİTLE".
    static func locale(for text: String) -> Locale {
        if text.rangeOfCharacter(from: CharacterSet(charactersIn: "ğĞşŞıİ")) != nil { return turkishLocale }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        if recognizer.dominantLanguage == .turkish { return turkishLocale }
        return neutralLocale
    }

    static func titleCased(_ text: String, locale: Locale) -> String {
        var result = ""
        var startOfWord = true
        for character in text {
            let piece = String(character)
            if character.isLetter || character.isNumber {
                result += startOfWord ? piece.uppercased(with: locale) : piece.lowercased(with: locale)
                startOfWord = false
            } else {
                result += piece
                // Apostrophes keep a word together: "ali'nin" -> "Ali'nin".
                startOfWord = !(character == "'" || character == "’")
            }
        }
        return result
    }

    static func cleanedWhitespace(_ text: String) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { line -> String in
                line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\u{00A0}" }).joined(separator: " ")
            }
        var output: [String] = []
        for line in lines {
            if line.isEmpty, output.last?.isEmpty ?? true { continue }
            output.append(line)
        }
        while output.last?.isEmpty == true { output.removeLast() }
        return output.joined(separator: "\n")
    }

    static func stats(for text: String) -> SelectionTextStats {
        var words = 0
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in words += 1 }
        let lines = text.isEmpty ? 0 : text.components(separatedBy: .newlines).count
        return SelectionTextStats(characters: text.count, words: words, lines: lines)
    }

    static func statsDescription(_ stats: SelectionTextStats) -> String {
        L10n.tr("\(stats.characters) karakter, \(stats.words) sözcük, \(stats.lines) satır")
    }
}

// MARK: - Templates and custom actions

enum SelectionTemplateError: Error, Equatable {
    case empty, missingPlaceholder, invalidURL, unsupportedScheme, tooLong
}

enum SelectionTemplate {
    static let placeholder = "{query}"
    static let blockedSchemes: Set<String> = ["javascript", "data", "file", "vbscript", "about", "blob"]

    /// Everything except RFC 3986 unreserved characters is percent-encoded (UTF-8), so `&`, `#` and spaces are safe.
    static func encode(_ query: String) -> String {
        var allowed = CharacterSet()
        allowed.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return query.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    static func validateURL(_ template: String) -> SelectionTemplateError? {
        let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        guard trimmed.count <= 2_000 else { return .tooLong }
        guard trimmed.contains(placeholder) else { return .missingPlaceholder }
        guard let url = URL(string: trimmed.replacingOccurrences(of: placeholder, with: "x")),
              let scheme = url.scheme?.lowercased() else { return .invalidURL }
        if scheme == "http" || scheme == "https" {
            return (url.host?.isEmpty == false) ? nil : .invalidURL
        }
        guard !blockedSchemes.contains(scheme),
              scheme.range(of: #"^[a-z][a-z0-9+.\-]*$"#, options: .regularExpression) != nil else { return .unsupportedScheme }
        return nil
    }

    static func url(from template: String, query: String) -> URL? {
        guard validateURL(template) == nil else { return nil }
        let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
        return URL(string: trimmed.replacingOccurrences(of: placeholder, with: encode(query)))
    }

    static func validateCopy(_ template: String) -> SelectionTemplateError? {
        if template.isEmpty { return .empty }
        return template.contains(placeholder) ? nil : .missingPlaceholder
    }

    static func expandCopy(_ template: String, query: String) -> String {
        template.replacingOccurrences(of: placeholder, with: query)
    }

    static func message(for error: SelectionTemplateError) -> String {
        switch error {
        case .empty: return L10n.tr("Bu alan boş olamaz.")
        case .missingPlaceholder: return L10n.tr("Şablon {query} içermeli.")
        case .invalidURL: return L10n.tr("Geçerli bir adres değil.")
        case .unsupportedScheme: return L10n.tr("Yalnızca http, https veya uygulama bağlantıları kullanılabilir.")
        case .tooLong: return L10n.tr("Şablon çok uzun.")
        }
    }
}

struct SelectionCustomAction: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case openURL, shortcut, copyTemplate

        var title: String {
            switch self {
            case .openURL: return L10n.tr("Adres aç")
            case .shortcut: return L10n.tr("Kısayol çalıştır")
            case .copyTemplate: return L10n.tr("Şablonla kopyala")
            }
        }
    }

    var id: UUID = UUID()
    var name: String
    var symbol: String
    var kind: Kind
    /// URL template, Shortcut name, or copy template depending on `kind`.
    var template: String

    func validate() -> SelectionTemplateError? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return .empty }
        switch kind {
        case .openURL: return SelectionTemplate.validateURL(template)
        case .copyTemplate: return SelectionTemplate.validateCopy(template)
        case .shortcut: return template.trimmingCharacters(in: .whitespaces).isEmpty ? .empty : nil
        }
    }
}

enum SelectionCustomActionLimits {
    static let maximum = 8
}

enum SelectionCustomActionAddError: Error, Equatable { case full, invalid(SelectionTemplateError) }

extension Array where Element == SelectionCustomAction {
    @discardableResult
    mutating func addAction(_ action: SelectionCustomAction) -> SelectionCustomActionAddError? {
        guard count < SelectionCustomActionLimits.maximum else { return .full }
        if let error = action.validate() { return .invalid(error) }
        append(action)
        return nil
    }

    mutating func removeAction(id: UUID) { removeAll { $0.id == id } }

    mutating func moveAction(id: UUID, by offset: Int) {
        guard let index = firstIndex(where: { $0.id == id }) else { return }
        let target = Swift.min(Swift.max(index + offset, 0), count - 1)
        guard target != index else { return }
        insert(remove(at: index), at: target)
    }
}

// MARK: - Settings

enum SelectionBarButton: String, CaseIterable, Sendable {
    case copy, search, translate, shelf, more

    var title: String {
        switch self {
        case .copy: return L10n.tr("Kopyala")
        case .search: return L10n.tr("Ara")
        case .translate: return L10n.tr("Çevir")
        case .shelf: return L10n.tr("Rafa ekle")
        case .more: return L10n.tr("Diğer eylemler")
        }
    }

    var symbol: String {
        switch self {
        case .copy: return "doc.on.doc"
        case .search: return "magnifyingglass"
        case .translate: return "character.bubble"
        case .shelf: return "tray.and.arrow.down"
        case .more: return "ellipsis"
        }
    }
}

struct SelectionBarSettings: Equatable {
    static let defaultSearchTemplate = "https://www.google.com/search?q={query}"
    /// Password managers and terminal-class apps; the user may remove any of them.
    static let defaultExcludedBundleIDs: [String] = [
        "com.apple.keychainaccess", "com.apple.Passwords",
        "com.1password.1password", "com.1password.1password7", "com.agilebits.onepassword7", "com.agilebits.onepassword-osx",
        "com.bitwarden.desktop", "org.keepassxc.keepassxc", "com.lastpass.LastPass", "com.dashlane.dashlanephonefinal",
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty",
        "com.mitchellh.ghostty", "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper"
    ]

    var searchTemplate = defaultSearchTemplate
    var hiddenButtons: Set<String> = []
    var excludedBundleIDs = defaultExcludedBundleIDs
    var compatibilityMode = false
    var minimumLength = 2
    var customActions: [SelectionCustomAction] = []
    var translateTarget: String?

    func isVisible(_ button: SelectionBarButton) -> Bool { !hiddenButtons.contains(button.rawValue) }

    static func load(from store: FeatureDefaults) -> SelectionBarSettings {
        var settings = SelectionBarSettings()
        if let template = store.string("searchTemplate"), SelectionTemplate.validateURL(template) == nil {
            settings.searchTemplate = template
        }
        settings.hiddenButtons = Set(store.value("hiddenButtons", as: [String].self) ?? [])
        settings.excludedBundleIDs = store.value("excludedBundleIDs", as: [String].self) ?? defaultExcludedBundleIDs
        settings.compatibilityMode = store.bool("compatibilityMode")
        settings.minimumLength = Swift.min(Swift.max(store.integer("minimumLength", default: 2), 2), 20)
        let stored = store.value("customActions", as: [SelectionCustomAction].self) ?? []
        settings.customActions = Array(stored.filter { $0.validate() == nil }.prefix(SelectionCustomActionLimits.maximum))
        settings.translateTarget = store.string("translateTarget")
        return settings
    }

    func save(to store: FeatureDefaults) {
        store.set(searchTemplate, for: "searchTemplate")
        store.setValue(hiddenButtons.sorted(), for: "hiddenButtons")
        store.setValue(excludedBundleIDs, for: "excludedBundleIDs")
        store.set(compatibilityMode, for: "compatibilityMode")
        store.set(minimumLength, for: "minimumLength")
        store.setValue(customActions, for: "customActions")
        store.set(translateTarget, for: "translateTarget")
    }
}

// MARK: - Bar items

enum SelectionBarItem: Equatable, Identifiable {
    case open(SelectionTextKind)
    case builtIn(SelectionBarButton)

    var id: String {
        switch self {
        case .open: return "open"
        case .builtIn(let button): return button.rawValue
        }
    }

    var title: String {
        switch self {
        case .open(let kind):
            if case .email = kind { return L10n.tr("E-posta yaz") }
            return L10n.tr("Aç")
        case .builtIn(let button): return button.title
        }
    }

    var symbol: String {
        switch self {
        case .open(let kind):
            if case .email = kind { return "envelope" }
            return "arrow.up.right.square"
        case .builtIn(let button): return button.symbol
        }
    }

    static func items(for text: String, settings: SelectionBarSettings, translationAvailable: Bool) -> [SelectionBarItem] {
        var result: [SelectionBarItem] = []
        let kind = SelectionTextKind.detect(text)
        if kind != .plain { result.append(.open(kind)) }
        for button in SelectionBarButton.allCases where button != .more {
            guard settings.isVisible(button) else { continue }
            if button == .translate && !translationAvailable { continue }
            result.append(.builtIn(button))
        }
        result.append(.builtIn(.more))
        return result
    }
}

enum SelectionBarLayout {
    static let buttonSize: CGFloat = 32
    static let spacing: CGFloat = 2
    static let padding: CGFloat = 6

    static func size(itemCount: Int) -> CGSize {
        let count = CGFloat(max(itemCount, 1))
        return CGSize(width: count * buttonSize + (count - 1) * spacing + padding * 2, height: buttonSize + padding * 2)
    }
}

// MARK: - Dismissal state machine

struct SelectionBarDismissalState: Equatable {
    static let idleTimeout: TimeInterval = 6

    enum Event: Equatable {
        case escape, clickOutside, scroll, keyPress, appSwitch
        case hover(Bool)
        case menu(Bool)
        case translatePopover(Bool)
        case tick
    }

    private(set) var isVisible = false
    private(set) var isHovering = false
    private(set) var isMenuOpen = false
    private(set) var isPopoverOpen = false
    private var idleSince: TimeInterval = 0

    mutating func show(now: TimeInterval) {
        isVisible = true
        isHovering = false
        isMenuOpen = false
        isPopoverOpen = false
        idleSince = now
    }

    mutating func hide() { isVisible = false }

    /// Returns true when this event dismissed the bar.
    @discardableResult
    mutating func handle(_ event: Event, now: TimeInterval) -> Bool {
        guard isVisible else { return false }
        switch event {
        case .escape, .clickOutside, .appSwitch:
            isVisible = false
        case .scroll:
            if !isMenuOpen { isVisible = false }
        case .keyPress:
            // The translate popover is read-only but may be followed with ⌘C; only Esc closes it by key.
            if !isPopoverOpen && !isMenuOpen { isVisible = false }
        case .hover(let hovering):
            isHovering = hovering
            if !hovering { idleSince = now }
        case .menu(let open):
            isMenuOpen = open
            if !open { idleSince = now }
        case .translatePopover(let open):
            isPopoverOpen = open
            if !open { idleSince = now }
        case .tick:
            if !isHovering && !isMenuOpen && !isPopoverOpen && now - idleSince >= Self.idleTimeout { isVisible = false }
        }
        return !isVisible
    }
}

// MARK: - Translate defaults

enum QuickTranslateLanguages {
    /// Languages offered by Apple's on-device Translation framework.
    static let codes = ["ar", "de", "en", "es", "fr", "hi", "id", "it", "ja", "ko", "nl", "pl", "pt", "ru", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant"]

    static func displayName(_ code: String) -> String {
        Locale.current.localizedString(forIdentifier: code) ?? code
    }

    static func base(_ code: String) -> String {
        Locale(identifier: code).language.languageCode?.identifier ?? code
    }

    /// Remembered choice wins, otherwise the system language; never the language the text is already in.
    static func target(remembered: String?, detected: String?, systemLanguages: [String]) -> String {
        let system = systemLanguages.first.map { base($0) } ?? "en"
        let candidate = remembered ?? system
        let detectedBase = detected.map { base($0) }
        if detectedBase == base(candidate) {
            if base(candidate) != "en" { return "en" }
            return systemLanguages.dropFirst().map { base($0) }.first { $0 != "en" } ?? "tr"
        }
        return candidate
    }

    static func detect(_ text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(2_000)))
        guard let language = recognizer.dominantLanguage, language != .undetermined else { return nil }
        return language.rawValue
    }
}
