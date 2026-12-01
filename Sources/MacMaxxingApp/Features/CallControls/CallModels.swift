import Carbon.HIToolbox
import CoreGraphics
import Foundation
import MacMaxxingCore

/// What a per-app button does. The key combination lives in `CallShortcut`.
enum CallShortcutAction: String, Equatable, CaseIterable {
    case toggleMicrophone, toggleVideo, shareScreen, openShareOptions, hangUp

    var title: String {
        switch self {
        case .toggleMicrophone: return L10n.tr("Uygulamada sessize al")
        case .toggleVideo: return L10n.tr("Kamerayı aç / kapat")
        case .shareScreen: return L10n.tr("Ekran paylaşımı")
        case .openShareOptions: return L10n.tr("Paylaşım seçeneklerini aç")
        case .hangUp: return L10n.tr("Ayrıl")
        }
    }

    var symbol: String {
        switch self {
        case .toggleMicrophone: return "mic"
        case .toggleVideo: return "video"
        case .shareScreen: return "rectangle.on.rectangle"
        case .openShareOptions: return "square.and.arrow.up"
        case .hangUp: return "phone.down.fill"
        }
    }

    /// Leaving a call is the only action that cannot simply be repeated to undo it.
    var needsConfirmation: Bool { self == .hangUp }
}

/// A keyboard shortcut the vendor documents for its own app, posted to that app's process.
struct CallShortcut: Equatable, Identifiable {
    var action: CallShortcutAction
    var keyCode: Int
    var flags: CGEventFlags

    var id: String { action.rawValue }

    static let commandShift: CGEventFlags = [.maskCommand, .maskShift]
    static let command: CGEventFlags = [.maskCommand]
    static let controlShift: CGEventFlags = [.maskControl, .maskShift]
}

/// A web conferencing service recognised from the browser's frontmost window title.
enum CallBrowserService: String, Equatable {
    case meet, teamsWeb, zoomWeb

    var displayName: String {
        switch self {
        case .meet: return "Google Meet"  // l10n:neutral (brand name)
        case .teamsWeb: return "Microsoft Teams"  // l10n:neutral (brand name)
        case .zoomWeb: return "Zoom"  // l10n:neutral (brand name)
        }
    }

    /// Shortcuts posted to the browser, which forwards them to the focused tab.
    var shortcuts: [CallShortcut] {
        switch self {
        case .meet:
            // support.google.com/a/users/answer/9896256 (Use Meet keyboard shortcuts, Mac): ⌘D mic, ⌘E camera.
            return [
                CallShortcut(action: .toggleMicrophone, keyCode: kVK_ANSI_D, flags: CallShortcut.command),
                CallShortcut(action: .toggleVideo, keyCode: kVK_ANSI_E, flags: CallShortcut.command)
            ]
        case .teamsWeb, .zoomWeb:
            return []
        }
    }
}

/// Pure title matching for browser calls; the title itself is read through Accessibility elsewhere.
enum CallBrowserMeetingDetector {
    static func service(forWindowTitle title: String?) -> CallBrowserService? {
        guard let title, !title.isEmpty else { return nil }
        let lower = title.lowercased()
        if lower.contains("microsoft teams") || lower.contains("teams.microsoft") { return .teamsWeb }
        if lower.contains("zoom") { return .zoomWeb }
        if lower.contains("meet.google.com") { return .meet }
        if title.range(of: #"(?<![A-Za-z])Meet(?![a-z])"#, options: .regularExpression) != nil { return .meet }
        return nil
    }
}

/// A conferencing product MacMaxxing recognises. Only shortcuts verified in the vendor's documentation are listed.
struct CallAppDefinition: Equatable, Identifiable {
    var id: String
    var title: String
    var bundleIDs: [String]
    var isBrowser: Bool = false
    var shortcuts: [CallShortcut] = []

    /// Name shown on the pill and the card.
    var displayName: String { isBrowser ? L10n.tr("Tarayıcı görüşmesi") : title }
}

enum CallCatalog {
    static let all: [CallAppDefinition] = [
        // support.zoom.com, keyboard shortcuts (macOS): ⌘⇧V video, ⌘⇧S share screen.
        CallAppDefinition(id: "zoom", title: "Zoom", bundleIDs: ["us.zoom.xos"], shortcuts: [  // l10n:neutral (brand name)
            CallShortcut(action: .toggleVideo, keyCode: kVK_ANSI_V, flags: CallShortcut.commandShift),
            CallShortcut(action: .shareScreen, keyCode: kVK_ANSI_S, flags: CallShortcut.commandShift)
        ]),
        // support.microsoft.com, Teams keyboard shortcuts (Mac): ⌘⇧O video, ⌘⇧E share tray, ⌘⇧H hang up.
        CallAppDefinition(id: "teams", title: "Microsoft Teams", bundleIDs: ["com.microsoft.teams2", "com.microsoft.teams"], shortcuts: [  // l10n:neutral (brand name)
            CallShortcut(action: .toggleVideo, keyCode: kVK_ANSI_O, flags: CallShortcut.commandShift),
            CallShortcut(action: .openShareOptions, keyCode: kVK_ANSI_E, flags: CallShortcut.commandShift),
            CallShortcut(action: .hangUp, keyCode: kVK_ANSI_H, flags: CallShortcut.commandShift)
        ]),
        // FaceTime: Apple's FaceTime keyboard shortcuts page (support.apple.com/guide/facetime/fctma3b7b94b/mac)
        // documents no mute or camera shortcut, so none is listed; detection only.
        CallAppDefinition(id: "facetime", title: "FaceTime", bundleIDs: ["com.apple.FaceTime"]),  // l10n:neutral (brand name)
        // slack.com/help/articles/201374536 (keyboard shortcuts, Mac): ⌘⇧Space mutes/unmutes in a huddle.
        CallAppDefinition(id: "slack", title: "Slack", bundleIDs: ["com.tinyspeck.slackmacgap"], shortcuts: [  // l10n:neutral (brand name)
            CallShortcut(action: .toggleMicrophone, keyCode: kVK_Space, flags: CallShortcut.commandShift)
        ]),
        // Discord has no fixed default call shortcuts (user-configurable keybinds), so none is listed.
        CallAppDefinition(id: "discord", title: "Discord", bundleIDs: ["com.hnc.Discord"]),  // l10n:neutral (brand name)
        // help.webex.com/en-us/article/7wr87q (Webex App keyboard shortcuts, Mac, Meetings and Calling):
        // ⇧⌘M mute, ⌃⇧V video, ⌃⇧D share screen (in-app, not global).
        CallAppDefinition(id: "webex", title: "Webex", bundleIDs: ["Cisco-Systems.Spark"], shortcuts: [  // l10n:neutral (brand name)
            CallShortcut(action: .toggleMicrophone, keyCode: kVK_ANSI_M, flags: CallShortcut.commandShift),
            CallShortcut(action: .toggleVideo, keyCode: kVK_ANSI_V, flags: CallShortcut.controlShift),
            CallShortcut(action: .shareScreen, keyCode: kVK_ANSI_D, flags: CallShortcut.controlShift)
        ]),
        // WhatsApp desktop: detection only, no documented shortcuts.
        CallAppDefinition(id: "whatsapp", title: "WhatsApp", bundleIDs: ["net.whatsapp.WhatsApp"]),  // l10n:neutral (brand name)
        CallAppDefinition(id: "browser", title: L10n.tr("Tarayıcı"), bundleIDs: [
            "com.apple.Safari", "com.google.Chrome", "com.microsoft.edgemac",
            "company.thebrowser.Browser", "com.brave.Browser", "org.mozilla.firefox"
        ], isBrowser: true)
    ]

    static func definition(id: String) -> CallAppDefinition? { all.first { $0.id == id } }

    static func definition(forBundleID bundleID: String) -> CallAppDefinition? {
        all.first { $0.bundleIDs.contains(bundleID) }
    }

    static var allBundleIDs: Set<String> { Set(all.flatMap(\.bundleIDs)) }
}

// MARK: - Detection

struct CallRunningApp: Equatable {
    var bundleID: String
    var pid: pid_t
    var lastActivated: Date?
}

/// Everything the detector looks at; produced by thin system adapters.
struct CallEnvironment: Equatable {
    var inputInUse = false
    /// MacMaxxing itself is using the microphone (screen recording with microphone).
    var ownMicrophoneInUse = false
    var running: [CallRunningApp] = []
    var frontmost: String?
    var enabledAppIDs: Set<String> = Set(CallCatalog.all.map(\.id))
}

struct CallSession: Equatable {
    var appID: String
    var bundleID: String
    var pid: pid_t
    var startedAt: Date

    var definition: CallAppDefinition? { CallCatalog.definition(id: appID) }
    var displayName: String { definition?.displayName ?? appID }
    var isBrowser: Bool { definition?.isBrowser ?? false }
    var shortcuts: [CallShortcut] { definition?.shortcuts ?? [] }
}

/// Pure call-detection state machine. Feed it the environment whenever anything changes and again at `deadline`.
struct CallDetector {
    static let startDelay: TimeInterval = 1.5
    static let endDelay: TimeInterval = 3

    enum Phase: Equatable {
        case idle
        case starting(since: Date)
        case active
        case ending(since: Date)
    }

    enum Change: Equatable {
        case started(CallSession)
        case switched(CallSession)
        case ended
    }

    private(set) var phase: Phase = .idle
    private(set) var session: CallSession?

    /// The next moment `update` must run even if nothing else changes.
    var deadline: Date? {
        switch phase {
        case .starting(let since): return since.addingTimeInterval(Self.startDelay)
        case .ending(let since): return since.addingTimeInterval(Self.endDelay)
        case .idle, .active: return nil
        }
    }

    /// Frontmost known app first, otherwise the most recently activated one. Browsers only count when
    /// frontmost at call start (or when they already are the session's app and still run).
    static func candidate(in env: CallEnvironment, current: CallSession?) -> (CallAppDefinition, CallRunningApp)? {
        let known: [(CallAppDefinition, CallRunningApp)] = env.running.compactMap { app in
            guard let definition = CallCatalog.definition(forBundleID: app.bundleID),
                  env.enabledAppIDs.contains(definition.id) else { return nil }
            return (definition, app)
        }
        if let front = env.frontmost,
           let hit = known.first(where: { $0.1.bundleID == front && (!$0.0.isBrowser || current == nil || current?.pid == $0.1.pid) }) {
            return hit
        }
        if let current, current.isBrowser, let hit = known.first(where: { $0.1.pid == current.pid }) { return hit }
        return known.filter { !$0.0.isBrowser }
            .max { ($0.1.lastActivated ?? .distantPast) < ($1.1.lastActivated ?? .distantPast) }
    }

    @discardableResult
    mutating func update(_ env: CallEnvironment, now: Date) -> Change? {
        let micOn = env.inputInUse && !env.ownMicrophoneInUse
        let found = micOn ? Self.candidate(in: env, current: session) : nil

        switch phase {
        case .idle:
            if found != nil { phase = .starting(since: now) }
            return nil
        case .starting(let since):
            guard let found else { phase = .idle; return nil }
            guard now.timeIntervalSince(since) >= Self.startDelay else { return nil }
            let started = CallSession(appID: found.0.id, bundleID: found.1.bundleID, pid: found.1.pid, startedAt: since)
            session = started
            phase = .active
            return .started(started)
        case .active, .ending:
            guard let current = session else { phase = .idle; return nil }
            if let found {
                phase = .active
                let next = CallSession(appID: found.0.id, bundleID: found.1.bundleID, pid: found.1.pid, startedAt: current.startedAt)
                guard next != current else { return nil }
                session = next
                return .switched(next)
            }
            if case .ending(let since) = phase {
                guard now.timeIntervalSince(since) >= Self.endDelay else { return nil }
                session = nil
                phase = .idle
                return .ended
            }
            phase = .ending(since: now)
            return nil
        }
    }
}
