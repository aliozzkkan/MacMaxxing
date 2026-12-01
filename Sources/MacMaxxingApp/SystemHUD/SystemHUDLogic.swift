import Foundation
import AppKit
import MacMaxxingCore

/// Which system quantity the HUD is showing.
enum SystemHUDKind: Equatable, Sendable {
    case volume
    case brightness
    case keyboardBacklight
    case capsLock
    case focus
}

/// Value shown by the HUD. `level` is always clamped to 0...1.
struct SystemHUDState: Equatable, Sendable {
    let kind: SystemHUDKind
    let level: Double
    let isMuted: Bool
    /// Caps Lock on / Focus active. Meaningless for level kinds.
    let isOn: Bool
    /// Focus name, when known.
    let name: String?

    init(kind: SystemHUDKind, level: Double, isMuted: Bool = false) {
        self.kind = kind
        self.level = level.isFinite ? min(1, max(0, level)) : 0
        self.isMuted = isMuted && kind == .volume
        self.isOn = false
        self.name = nil
    }

    private init(textKind: SystemHUDKind, isOn: Bool, name: String? = nil) {
        kind = textKind
        level = 0
        isMuted = false
        self.isOn = isOn
        self.name = name
    }

    static func capsLock(isOn: Bool) -> SystemHUDState { SystemHUDState(textKind: .capsLock, isOn: isOn) }

    static func focus(isActive: Bool, name: String?) -> SystemHUDState {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        return SystemHUDState(textKind: .focus, isOn: isActive, name: isActive ? (trimmed?.isEmpty == false ? trimmed : nil) : nil)
    }

    /// Text-only HUDs (Caps Lock, Focus) have no level bar.
    var hasLevel: Bool { kind != .capsLock && kind != .focus }

    /// Text shown by text-only HUDs; nil for level HUDs.
    var title: String? {
        switch kind {
        case .capsLock: return isOn ? L10n.tr("Caps Lock açık") : L10n.tr("Caps Lock kapalı")
        case .focus:
            guard isOn else { return L10n.tr("Odak kapalı") }
            if let name { return L10n.tr("Odak: \(name)") }
            return L10n.tr("Odak açık")
        default: return nil
        }
    }

    /// Fill amount of the bar; a muted speaker shows an empty bar.
    var barLevel: Double { isMuted ? 0 : level }
    var percent: Int { Int((barLevel * 100).rounded()) }

    var symbolName: String {
        switch kind {
        case .volume:
            if isMuted || level <= 0 { return "speaker.slash.fill" }
            if level < 1.0 / 3 { return "speaker.wave.1.fill" }
            if level < 2.0 / 3 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        case .brightness:
            return level < 0.5 ? "sun.min.fill" : "sun.max.fill"
        case .keyboardBacklight:
            return level <= 0 ? "light.min" : "light.max"
        case .capsLock:
            return isOn ? "capslock.fill" : "capslock"
        case .focus:
            return isOn ? "moon.fill" : "moon"
        }
    }
}

/// Media keys the HUD understands (NX_KEYTYPE_* values from IOKit's ev_keymap.h).
enum SystemHUDMediaKey: Int, Sendable {
    case soundUp = 0
    case soundDown = 1
    case brightnessUp = 2
    case brightnessDown = 3
    case mute = 7
    case illuminationUp = 21
    case illuminationDown = 22
    case illuminationToggle = 23

    var kind: SystemHUDKind {
        switch self {
        case .soundUp, .soundDown, .mute: return .volume
        case .brightnessUp, .brightnessDown: return .brightness
        case .illuminationUp, .illuminationDown, .illuminationToggle: return .keyboardBacklight
        }
    }

    /// +1 / -1 for step keys, 0 for toggles.
    var direction: Int {
        switch self {
        case .soundUp, .brightnessUp, .illuminationUp: return 1
        case .soundDown, .brightnessDown, .illuminationDown: return -1
        case .mute, .illuminationToggle: return 0
        }
    }
}

struct SystemHUDKeyEvent: Equatable, Sendable {
    let key: SystemHUDMediaKey
    let isDown: Bool
    let isRepeat: Bool
}

enum SystemHUDKeyDecoder {
    /// `NSEvent.subtype` of media/aux keys inside `.systemDefined` events.
    static let auxiliaryControlSubtype = 8

    /// Decodes `NSEvent.data1` of a `.systemDefined` event with subtype 8.
    /// Layout: keyCode << 16 | keyFlags; keyFlags bits 8-15 = state (0xA down, 0xB up), bit 0 = repeat.
    static func decode(subtype: Int, data1: Int) -> SystemHUDKeyEvent? {
        guard subtype == auxiliaryControlSubtype else { return nil }
        let keyCode = (data1 & 0xFFFF_0000) >> 16
        let flags = data1 & 0x0000_FFFF
        let state = (flags & 0xFF00) >> 8
        guard let key = SystemHUDMediaKey(rawValue: keyCode), state == 0xA || state == 0xB else { return nil }
        return SystemHUDKeyEvent(key: key, isDown: state == 0xA, isRepeat: flags & 0x1 == 1)
    }
}

enum SystemHUDStepper {
    static let coarseStepCount = 16
    static let fineStepCount = 64

    /// Next level for a step key. Snaps to the 1/16 grid like macOS; Option+Shift uses quarter steps.
    static func next(level: Double, direction: Int, fine: Bool) -> Double {
        let steps = Double(fine ? fineStepCount : coarseStepCount)
        let current = min(1, max(0, level.isFinite ? level : 0))
        let index = direction > 0 ? floor(current * steps + 1e-6) + 1 : ceil(current * steps - 1e-6) - 1
        return min(1, max(0, index / steps))
    }

    /// Option alone opens Sound/Displays settings and Command/Control are shortcuts; leave those to the system.
    static func shouldHandle(command: Bool, control: Bool, option: Bool, shift: Bool) -> Bool {
        !command && !control && (!option || shift)
    }

    static func isFine(option: Bool, shift: Bool) -> Bool { option && shift }
}

/// Idle timing and sizes of the HUD, kept pure for tests.
enum SystemHUDLayout {
    static let autoHideDelay: TimeInterval = 1.5
    static let wingWidth: CGFloat = 54
    static let barRowHeight: CGFloat = 30
    static let noNotchSize = CGSize(width: 232, height: 40)
    static let bottomCornerRadius: CGFloat = 20

    /// Expanded size next to a physical notch: wings on both sides plus a bar row below.
    static func notchSize(notchWidth: CGFloat, notchHeight: CGFloat) -> CGSize {
        CGSize(width: notchWidth + wingWidth * 2 + 40, height: max(notchHeight, 24) + barRowHeight)
    }
}

extension SystemHUDLayout {
    static let slimStripHeight: CGFloat = 20
    static let slimLineHeight: CGFloat = 6
    static let slimNotchExtraWidth: CGFloat = 24
    static let slimMinWidth: CGFloat = 148
    static let slimBottomCornerRadius: CGFloat = 10
    static let chipHeight: CGFloat = 28
    static let chipWidth: CGFloat = 240
    static let noNotchTextSize = CGSize(width: 260, height: 40)

    /// Size of the HUD panel for a state, style and notch (nil = notchless screen).
    static func panelSize(for state: SystemHUDState, style: SystemHUDStyle, notch: CGSize?) -> CGSize {
        switch style {
        case .full:
            if let notch {
                let base = notchSize(notchWidth: notch.width, notchHeight: notch.height)
                return state.hasLevel ? base : CGSize(width: base.width + 40, height: base.height)
            }
            return state.hasLevel ? noNotchSize : noNotchTextSize
        case .slim:
            let width = max((notch?.width ?? 0) + slimNotchExtraWidth, slimMinWidth)
            if state.hasLevel { return CGSize(width: notch == nil ? slimMinWidth : width, height: slimStripHeight) }
            return CGSize(width: max(chipWidth, notch.map { $0.width + slimNotchExtraWidth } ?? 0), height: chipHeight)
        }
    }

    /// Whether the panel hangs below the physical notch instead of replacing it.
    static func hugsNotchBottom(style: SystemHUDStyle, hasNotch: Bool) -> Bool { style == .slim && hasNotch }
}

/// Presentation style of the HUD ("Gösterim").
enum SystemHUDStyle: String, CaseIterable, Sendable {
    case full
    case slim

    var title: String {
        switch self {
        case .full: return L10n.tr("Açık")
        case .slim: return L10n.tr("İnce")
        }
    }
}

/// UserDefaults-backed HUD options. Values are read live, so the service follows settings without wiring.
struct SystemHUDPreferences {
    enum Key {
        static let capsLock = "systemHUD.capsLock"
        static let focus = "systemHUD.focus"
        static let keyboardBacklight = "systemHUD.keyboardBacklight"
        static let style = "systemHUD.style"
    }

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func bool(_ key: String) -> Bool { defaults.object(forKey: key) as? Bool ?? true }

    var capsLock: Bool {
        get { bool(Key.capsLock) }
        nonmutating set { defaults.set(newValue, forKey: Key.capsLock) }
    }

    var focus: Bool {
        get { bool(Key.focus) }
        nonmutating set { defaults.set(newValue, forKey: Key.focus) }
    }

    var keyboardBacklight: Bool {
        get { bool(Key.keyboardBacklight) }
        nonmutating set { defaults.set(newValue, forKey: Key.keyboardBacklight) }
    }

    var style: SystemHUDStyle {
        get { (defaults.string(forKey: Key.style)).flatMap(SystemHUDStyle.init(rawValue:)) ?? .full }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.style) }
    }

    func resetToDefaults() {
        for key in [Key.capsLock, Key.focus, Key.keyboardBacklight, Key.style] { defaults.removeObject(forKey: key) }
    }

    /// Cached once per process: Focus cannot be read without Full Disk Access (which needs a relaunch anyway).
    static let isFocusReadable: Bool = FocusStatusReader.current() != nil
}

/// Pure Caps Lock transition detector. The first observed state is a baseline, never an event;
/// repeats of the same state (global + local monitors) collapse into nothing.
struct CapsLockTransitionDetector {
    private(set) var isOn: Bool
    private var lastEmission: TimeInterval?
    let minimumInterval: TimeInterval

    init(initiallyOn: Bool, minimumInterval: TimeInterval = 0.04) {
        isOn = initiallyOn
        self.minimumInterval = minimumInterval
    }

    /// Returns the new state when it changed, nil otherwise.
    mutating func ingest(flags: NSEvent.ModifierFlags, at time: TimeInterval) -> Bool? {
        let now = flags.contains(.capsLock)
        guard now != isOn else { return nil }
        if let lastEmission, time - lastEmission < minimumInterval, time >= lastEmission {
            isOn = now
            return nil
        }
        isOn = now
        lastEmission = time
        return now
    }
}

/// Pure Focus change detector. Does nothing when Focus is unreadable at the start.
struct FocusChangeDetector {
    private var baseline: FocusStatus?
    let isPollable: Bool

    init(initial: FocusStatus?) {
        baseline = initial
        isPollable = initial != nil
    }

    /// Returns the new status when it differs from the previous one; nil reads are ignored.
    mutating func ingest(_ status: FocusStatus?) -> FocusStatus? {
        guard isPollable, let status else { return nil }
        let normalized = FocusStatus(isActive: status.isActive, name: status.isActive ? status.name : nil)
        guard normalized != baseline else { return nil }
        baseline = normalized
        return normalized
    }
}
