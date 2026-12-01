import AppKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// What the capability needs from window snapping. The live implementation wraps `WindowSnapService`;
/// tests use a fake, so no test ever moves a real window.
@MainActor
protocol WindowLayoutControlling: AnyObject, Sendable {
    var isTrusted: Bool { get }
    /// True when the hotkey feature ("Pencere yaslama") is switched on. The widget works either way.
    var isFeatureEnabled: Bool { get }
    /// The app whose focused window the next `perform` moves (never MacMaxxing itself).
    var targetAppName: String? { get }
    /// Space between windows and screen edges in points; shared with the feature's setting.
    var gap: Double { get set }
    func perform(_ action: WindowSnapAction) -> WindowSnapResult
    /// Shows the themed Accessibility explanation.
    func presentAccessExplanation()
    /// Keeps the "last external app" up to date; calls are balanced.
    func beginTracking()
    func endTracking()
    /// Reports that the frontmost app changed. `stopObserving` ends it.
    func startObserving(_ handler: @escaping @MainActor () -> Void)
    func stopObserving()
}

/// The real service, the feature switch and the feature's stored gap (`feature.window-snap.gap`).
@MainActor
final class LiveWindowLayoutControl: WindowLayoutControlling {
    private let service: WindowSnapService
    private let store: FeatureDefaults
    private let featureEnabled: @MainActor () -> Bool
    private var observer: NSObjectProtocol?

    init(
        service: WindowSnapService = .shared,
        defaults: UserDefaults = .standard,
        featureEnabled: @escaping @MainActor () -> Bool = { FeatureCenter.shared.isEnabled("window-snap") }
    ) {
        self.service = service
        store = FeatureDefaults(featureID: "window-snap", defaults: defaults)
        self.featureEnabled = featureEnabled
    }

    var isTrusted: Bool { service.isTrusted }
    var isFeatureEnabled: Bool { featureEnabled() }
    var targetAppName: String? { service.targetApplicationName }

    var gap: Double {
        get { store.double("gap", default: 0) }
        set {
            if let model = WindowSnapSettingsModel.current {
                model.setGap(newValue)
            } else {
                store.set(newValue, for: "gap")
                service.gap = CGFloat(newValue)
            }
        }
    }

    func perform(_ action: WindowSnapAction) -> WindowSnapResult {
        // The feature may be off (it applies the gap only when it starts), so apply the stored one here.
        service.gap = CGFloat(gap)
        return service.perform(action)
    }

    func presentAccessExplanation() { service.presentPermissionExplanation() }
    func beginTracking() { service.beginTracking() }
    func endTracking() { service.endTracking() }

    func startObserving(_ handler: @escaping @MainActor () -> Void) {
        stopObserving()
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { handler() }
        }
    }

    func stopObserving() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
    }
}

/// `window.layout` — snaps the focused window of the app the user was working in (halves, quarters,
/// thirds, maximize, displays), through the same service as the "Pencere yaslama" hotkeys.
///
/// Methods:
/// - `status()` → `{trusted, featureEnabled, targetApp (name or null), gap, gapOptions}`.
/// - `actions()` → `{actions: [{id, title, shortTitle, symbol, group}]}`; `group` is one of `halves`,
///   `quarters`, `thirds`, `twoThirds`, `window`, `display`.
/// - `perform({action: id})` → `{result: "done"|"noWindow"|"permissionRequired"|"notResizable", status}`.
///   Runs only for a user action.
/// - `requestAccess()` → status; shows the Accessibility explanation. User action.
/// - `configure({gap})` → status; stores the gap (0, 4, 8 or 12 pt) shared with the feature. User action.
/// - Event `changed` (status payload) when the frontmost app changes, while the dashboard is visible.
final class WindowLayoutCapability: WidgetCapability, @unchecked Sendable {
    static let name = "window.layout"
    static let version = 1
    static let permission: WidgetPackageCapability? = .accessibility
    static let runsOnlyWhileDashboardVisible = true
    static let userActionMethods: Set<String> = ["perform", "requestAccess", "configure"]

    private let control: any WindowLayoutControlling
    private let relay = CapabilityEventRelay()
    private let lock = NSLock()
    private var running = false

    init(control: any WindowLayoutControlling) {
        self.control = control
    }

    func attach(events: any WidgetCapabilityEventSink) {
        relay.attach(events)
    }

    func start() async {
        let shouldStart = lock.withLock { () -> Bool in
            defer { running = true }
            return !running
        }
        guard shouldStart else { return }
        let control = self.control
        await MainActor.run {
            control.beginTracking()
            control.startObserving { [weak self] in self?.emitChanged() }
        }
    }

    func stop() async {
        let shouldStop = lock.withLock { () -> Bool in
            defer { running = false }
            return running
        }
        guard shouldStop else { return }
        let control = self.control
        await MainActor.run {
            control.stopObserving()
            control.endTracking()
        }
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        let control = self.control
        switch method {
        case "status":
            return await MainActor.run { Self.status(control) }
        case "actions":
            return Self.actionsPayload
        case "perform":
            guard let id = arguments["action"]?.stringValue, let action = WindowSnapAction(rawValue: id) else {
                throw OfficialStatusCapabilityError.invalidArguments("perform expects {action: <action id>}")
            }
            return await MainActor.run {
                let result = control.perform(action)
                return .object([
                    "result": .string(Self.resultName(result)),
                    "status": Self.status(control)
                ])
            }
        case "requestAccess":
            return await MainActor.run {
                if !control.isTrusted { control.presentAccessExplanation() }
                return Self.status(control)
            }
        case "configure":
            guard let gap = arguments["gap"]?.doubleValue, gap.isFinite else {
                throw OfficialStatusCapabilityError.invalidArguments("configure expects {gap: number}")
            }
            return await MainActor.run {
                control.gap = Self.nearestGap(gap)
                return Self.status(control)
            }
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    private func emitChanged() {
        let control = self.control
        let relay = self.relay
        Task { @MainActor in
            relay.emit(Self.name, "changed", Self.status(control))
        }
    }

    // MARK: Payloads

    @MainActor
    static func status(_ control: any WindowLayoutControlling) -> JSONValue {
        .object([
            "trusted": .bool(control.isTrusted),
            "featureEnabled": .bool(control.isFeatureEnabled),
            "targetApp": control.targetAppName.map { .string($0) } ?? .null,
            "gap": .number(control.gap),
            "gapOptions": .array(WindowSnapGeometry.gapOptions.map { .number($0) })
        ])
    }

    static func nearestGap(_ value: Double) -> Double {
        WindowSnapGeometry.gapOptions.min { abs($0 - value) < abs($1 - value) } ?? 0
    }

    static func resultName(_ result: WindowSnapResult) -> String {
        switch result {
        case .done: return "done"
        case .noWindow: return "noWindow"
        case .permissionRequired: return "permissionRequired"
        case .notResizable: return "notResizable"
        }
    }

    static var actionsPayload: JSONValue { .object([
        "actions": .array(WindowSnapAction.allCases.map { action in
            .object([
                "id": .string(action.rawValue),
                "title": .string(action.title),
                "shortTitle": .string(shortTitle(action)),
                "symbol": .string(widgetSymbol(action)),
                "group": .string(group(action))
            ])
        })
    ]) }

    /// The two display moves share one symbol in the palette; a widget button needs to tell them apart.
    static func widgetSymbol(_ action: WindowSnapAction) -> String {
        switch action {
        case .nextDisplay: return "rectangle.righthalf.inset.filled.arrow.right"
        case .previousDisplay: return "rectangle.lefthalf.inset.filled.arrow.left"
        default: return action.symbol
        }
    }

    static func group(_ action: WindowSnapAction) -> String {
        switch action {
        case .leftHalf, .rightHalf, .topHalf, .bottomHalf: return "halves"
        case .topLeftQuarter, .topRightQuarter, .bottomLeftQuarter, .bottomRightQuarter: return "quarters"
        case .leftThird, .centerThird, .rightThird: return "thirds"
        case .leftTwoThirds, .rightTwoThirds: return "twoThirds"
        case .maximize, .center, .restore: return "window"
        case .nextDisplay, .previousDisplay: return "display"
        }
    }

    static func shortTitle(_ action: WindowSnapAction) -> String {
        switch action {
        case .leftHalf: return L10n.tr("Sol yarım")
        case .rightHalf: return L10n.tr("Sağ yarım")
        case .topHalf: return L10n.tr("Üst yarım")
        case .bottomHalf: return L10n.tr("Alt yarım")
        case .topLeftQuarter: return L10n.tr("Sol üst")
        case .topRightQuarter: return L10n.tr("Sağ üst")
        case .bottomLeftQuarter: return L10n.tr("Sol alt")
        case .bottomRightQuarter: return L10n.tr("Sağ alt")
        case .leftThird: return L10n.tr("Sol üçte bir")
        case .centerThird: return L10n.tr("Orta üçte bir")
        case .rightThird: return L10n.tr("Sağ üçte bir")
        case .leftTwoThirds: return L10n.tr("Sol üçte iki")
        case .rightTwoThirds: return L10n.tr("Sağ üçte iki")
        case .maximize: return L10n.tr("Büyüt")
        case .center: return L10n.tr("Ortala")
        case .restore: return L10n.tr("Geri al")
        case .nextDisplay: return L10n.tr("Sonraki ekran")
        case .previousDisplay: return L10n.tr("Önceki ekran")
        }
    }
}
