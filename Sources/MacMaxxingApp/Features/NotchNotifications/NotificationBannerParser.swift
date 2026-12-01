import CryptoKit
import Foundation

// MARK: - Snapshot shape

/// A plain, immutable copy of one Accessibility element of Notification Center.
///
/// ASSUMPTION (not observed on this Mac, the build shell had no Accessibility access): a banner is an
/// `AXGroup` whose subrole is `AXNotificationCenterBanner` / `AXNotificationCenterAlert` (a stack of
/// them: `AXNotificationCenterBannerStack`) inside an `AXWindow` of `com.apple.notificationcenterui`.
/// Its text lives in `AXStaticText` children (title, optional subtitle, optional body), in this
/// order; the group's own title/description carries the sending app's name. Custom actions are
/// reported as `Name:<label>\nTarget:…\nSelector:…`. Anything that does not fit is rejected.
struct AXNodeSnapshot: Equatable {
    var role: String?
    var subrole: String?
    var identifier: String?
    var title: String?
    var value: String?
    var descriptionText: String?
    var actions: [String]
    var children: [AXNodeSnapshot]

    init(role: String? = nil, subrole: String? = nil, identifier: String? = nil, title: String? = nil,
         value: String? = nil, descriptionText: String? = nil, actions: [String] = [],
         children: [AXNodeSnapshot] = []) {
        self.role = role
        self.subrole = subrole
        self.identifier = identifier
        self.title = title
        self.value = value
        self.descriptionText = descriptionText
        self.actions = actions
        self.children = children
    }
}

/// Hard bounds for reading and for parsing; the parser applies them again so a fixture (or a bug in
/// the reader) can never make it walk an unbounded tree.
enum NotificationSnapshotLimits {
    static let maxDepth = 12
    static let maxNodes = 200
    static let maxTextLength = 600
    static let messagingTimeout: Float = 0.1
    static let totalReadBudget: TimeInterval = 0.4
}

// MARK: - Parsed result

enum BannerActionKind: Equatable {
    case open, close, reply, other
}

/// An action the banner offers, addressable again later through `path` (child indices from the snapshot root).
struct BannerAction: Equatable {
    var kind: BannerActionKind
    /// Exact AX action name (needed to perform it).
    var axName: String
    var path: [Int]
}

struct ParsedBanner: Equatable {
    var appName: String
    var title: String
    var subtitle: String?
    var body: String?
    var isStack: Bool
    var stackCount: Int
    var actions: [BannerAction]
    /// Child indices from the snapshot root to the banner element.
    var bannerPath: [Int]

    func action(_ kind: BannerActionKind) -> BannerAction? { actions.first { $0.kind == kind } }
    var hasReplyLikeAction: Bool { action(.reply) != nil }

    /// Stable identity of the content, used to de-duplicate scans and to find the banner again.
    /// Only the digest is kept around; never the text.
    var signature: String {
        let joined = [appName, title, subtitle ?? "", body ?? ""].joined(separator: "\u{1F}")
        let digest = SHA256.hash(data: Data(joined.utf8)).map { String(format: "%02x", $0) }.joined()
        return String(digest.prefix(24))
    }
}

enum BannerClassification: Equatable {
    case banner(ParsedBanner)
    /// Not a banner at all (widgets panel, empty window, unrelated content). Never counted as a failure.
    case ignored
    /// Looks like a banner but the structure could not be understood. Counted by the watchdog.
    case unrecognized
}

// MARK: - Parser

enum NotificationBannerParser {
    static let bannerSubroles: Set<String> = ["AXNotificationCenterBanner", "AXNotificationCenterAlert"]
    static let stackSubroles: Set<String> = ["AXNotificationCenterBannerStack"]

    private typealias Entry = (node: AXNodeSnapshot, path: [Int])

    /// Convenience: the banner, or nil when ignored/unrecognised.
    static func parse(_ root: AXNodeSnapshot) -> ParsedBanner? {
        if case .banner(let banner) = classify(root) { return banner }
        return nil
    }

    static func classify(_ root: AXNodeSnapshot) -> BannerClassification {
        var walk = Walk()
        var nodes: [Entry] = []
        collect(root, path: [], depth: 0, walk: &walk, into: &nodes)

        if nodes.contains(where: { isWidgetSurface($0.node) }) { return .ignored }

        let stacks = nodes.filter { isStack($0.node) }
        let banners = nodes.filter { isBanner($0.node) }

        if let stack = stacks.first {
            let inner = banners.filter { $0.path.starts(with: stack.path) && $0.path.count > stack.path.count }
            guard let top = inner.first ?? banners.first,
                  var parsed = extract(top.node, at: top.path, within: nodes, truncated: walk.truncated)
            else { return .unrecognized }
            parsed.isStack = true
            parsed.stackCount = max(2, inner.count)
            return .banner(parsed)
        }
        if let first = banners.first {
            guard var parsed = extract(first.node, at: first.path, within: nodes, truncated: walk.truncated)
            else { return .unrecognized }
            if banners.count > 1 { parsed.isStack = true; parsed.stackCount = banners.count }
            return .banner(parsed)
        }
        // No recognised banner node. A window that nevertheless has text and a button-like control is
        // probably a banner in a structure we do not know; anything else is simply not ours.
        let hasText = nodes.contains { $0.node.role == "AXStaticText" && text(of: $0.node) != nil }
        let hasControl = nodes.contains { entry in
            entry.node.role == "AXButton" || entry.node.actions.contains { $0 != "AXPress" && !isNoise($0) }
        }
        return (hasText && hasControl) ? .unrecognized : .ignored
    }

    // MARK: Traversal

    private struct Walk { var count = 0; var truncated = false }

    private static func collect(_ node: AXNodeSnapshot, path: [Int], depth: Int, walk: inout Walk,
                                into out: inout [Entry]) {
        guard depth <= NotificationSnapshotLimits.maxDepth, walk.count < NotificationSnapshotLimits.maxNodes else {
            walk.truncated = true
            return
        }
        walk.count += 1
        out.append((node, path))
        for (index, child) in node.children.enumerated() {
            collect(child, path: path + [index], depth: depth + 1, walk: &walk, into: &out)
            if walk.count >= NotificationSnapshotLimits.maxNodes {
                if index < node.children.count - 1 { walk.truncated = true }
                return
            }
        }
    }

    private static func isBanner(_ node: AXNodeSnapshot) -> Bool {
        guard let subrole = node.subrole else { return false }
        return bannerSubroles.contains(subrole)
    }

    private static func isStack(_ node: AXNodeSnapshot) -> Bool {
        guard let subrole = node.subrole else { return false }
        return stackSubroles.contains(subrole)
    }

    private static func isWidgetSurface(_ node: AXNodeSnapshot) -> Bool {
        let haystack = [node.identifier, node.title, node.descriptionText].compactMap { $0?.lowercased() }
        return haystack.contains { $0.contains("widget") }
    }

    // MARK: Extraction

    private static func extract(_ banner: AXNodeSnapshot, at bannerPath: [Int],
                                within nodes: [Entry], truncated: Bool) -> ParsedBanner? {
        // A cut-off tree may be missing pieces: fail closed rather than show half a notification.
        if truncated { return nil }
        let inside = nodes.filter { $0.path.starts(with: bannerPath) }
        // Nested banners (stack) are not part of this banner's text.
        let foreignRoots = inside.filter { $0.path != bannerPath && isBanner($0.node) }.map(\.path)
        let own = inside.filter { entry in !foreignRoots.contains { entry.path.starts(with: $0) } }

        var tagged: [String: String] = [:]
        var positional: [String] = []
        for entry in own where entry.node.role == "AXStaticText" {
            guard let value = text(of: entry.node) else { continue }
            if let tag = textTag(entry.node), tagged[tag] == nil { tagged[tag] = value } else { positional.append(value) }
        }

        guard let appName = tagged["app"] ?? clean(banner.title) ?? clean(banner.descriptionText) else { return nil }

        var title = tagged["title"]
        var subtitle = tagged["subtitle"]
        var body = tagged["body"]
        // Positional fallback only fills what identifiers did not name, and only for the known layouts.
        guard positional.count <= 3 else { return nil }
        var rest = positional[...]
        if title == nil { title = rest.popFirst() }
        if rest.count >= 2, subtitle == nil, body == nil {
            subtitle = rest.popFirst()
            body = rest.popFirst()
        } else if body == nil {
            body = rest.popFirst()
        }
        guard let finalTitle = title, !finalTitle.isEmpty else { return nil }

        var actions: [BannerAction] = []
        for entry in own {
            let isBannerNode = entry.path == bannerPath
            let isButton = entry.node.role == "AXButton"
            guard isBannerNode || isButton else { continue }
            for raw in entry.node.actions where !isNoise(raw) {
                var found = actionKind(raw)
                if isButton {
                    let label = [entry.node.title, entry.node.descriptionText].compactMap { $0 }.joined(separator: " ")
                    let byLabel = kind(forLabel: label)
                    if byLabel != .other { found = byLabel } else if raw == "AXPress" { continue }
                }
                actions.append(BannerAction(kind: found, axName: raw, path: entry.path))
            }
        }
        return ParsedBanner(appName: appName, title: finalTitle, subtitle: subtitle, body: body, isStack: false,
                            stackCount: 1, actions: actions, bannerPath: bannerPath)
    }

    private static func text(of node: AXNodeSnapshot) -> String? {
        clean(node.value) ?? clean(node.title) ?? clean(node.descriptionText)
    }

    private static func clean(_ raw: String?) -> String? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if value.count > NotificationSnapshotLimits.maxTextLength {
            value = String(value.prefix(NotificationSnapshotLimits.maxTextLength))
        }
        return value
    }

    private static func textTag(_ node: AXNodeSnapshot) -> String? {
        guard let identifier = node.identifier?.lowercased() else { return nil }
        if identifier.contains("subtitle") { return "subtitle" }
        if identifier.contains("title") { return "title" }
        if identifier.contains("body") || identifier.contains("message") { return "body" }
        if identifier.contains("app") { return "app" }
        return nil
    }

    // MARK: Actions

    private static func isNoise(_ action: String) -> Bool {
        ["AXShowMenu", "AXScrollToVisible", "AXShowAlternateUI", "AXShowDefaultUI", "AXRaise"].contains(action)
    }

    /// `Name:Close\nTarget:0x0\nSelector:(null)` -> `Close`; plain names stay as they are.
    static func actionLabel(_ raw: String) -> String {
        guard raw.hasPrefix("Name:") else { return raw }
        let first = raw.dropFirst("Name:".count).split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        return String(first).trimmingCharacters(in: .whitespaces)
    }

    private static func actionKind(_ raw: String) -> BannerActionKind {
        raw == "AXPress" ? .open : kind(forLabel: actionLabel(raw))
    }

    private static func kind(forLabel label: String) -> BannerActionKind {
        let lower = label.lowercased()
        if ["close", "clear", "dismiss", "kapat", "temizle"].contains(where: lower.contains) { return .close }
        if ["reply", "respond", "yanıtla", "cevapla"].contains(where: lower.contains) { return .reply }
        if ["open", "show", "view", "aç", "göster"].contains(where: lower.contains) { return .open }
        return .other
    }
}
