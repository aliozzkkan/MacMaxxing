import Carbon
import CoreGraphics
import Foundation
import MacMaxxingCore

enum WindowSnapAction: String, CaseIterable, Sendable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case topLeftQuarter, topRightQuarter, bottomLeftQuarter, bottomRightQuarter
    case leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds
    case maximize, center, restore, nextDisplay, previousDisplay

    var title: String {
        switch self {
        case .leftHalf: return L10n.tr("Pencereyi sola yasla")
        case .rightHalf: return L10n.tr("Pencereyi sağa yasla")
        case .topHalf: return L10n.tr("Pencereyi üste yasla")
        case .bottomHalf: return L10n.tr("Pencereyi alta yasla")
        case .topLeftQuarter: return L10n.tr("Pencereyi sol üst köşeye yasla")
        case .topRightQuarter: return L10n.tr("Pencereyi sağ üst köşeye yasla")
        case .bottomLeftQuarter: return L10n.tr("Pencereyi sol alt köşeye yasla")
        case .bottomRightQuarter: return L10n.tr("Pencereyi sağ alt köşeye yasla")
        case .leftThird: return L10n.tr("Pencereyi sol üçte bire yasla")
        case .centerThird: return L10n.tr("Pencereyi orta üçte bire yasla")
        case .rightThird: return L10n.tr("Pencereyi sağ üçte bire yasla")
        case .leftTwoThirds: return L10n.tr("Pencereyi sol üçte ikiye yasla")
        case .rightTwoThirds: return L10n.tr("Pencereyi sağ üçte ikiye yasla")
        case .maximize: return L10n.tr("Pencereyi büyüt")
        case .center: return L10n.tr("Pencereyi ortala")
        case .restore: return L10n.tr("Pencereyi eski haline getir")
        case .nextDisplay: return L10n.tr("Pencereyi sonraki ekrana taşı")
        case .previousDisplay: return L10n.tr("Pencereyi önceki ekrana taşı")
        }
    }

    var symbol: String {
        switch self {
        case .leftHalf: return "rectangle.lefthalf.filled"
        case .rightHalf: return "rectangle.righthalf.filled"
        case .topHalf: return "rectangle.tophalf.filled"
        case .bottomHalf: return "rectangle.bottomhalf.filled"
        case .topLeftQuarter: return "rectangle.inset.topleft.filled"
        case .topRightQuarter: return "rectangle.inset.topright.filled"
        case .bottomLeftQuarter: return "rectangle.inset.bottomleft.filled"
        case .bottomRightQuarter: return "rectangle.inset.bottomright.filled"
        case .leftThird: return "rectangle.leadingthird.inset.filled"
        case .centerThird: return "rectangle.center.inset.filled"
        case .rightThird: return "rectangle.trailingthird.inset.filled"
        case .leftTwoThirds: return "rectangle.leadinghalf.inset.filled"
        case .rightTwoThirds: return "rectangle.trailinghalf.inset.filled"
        case .maximize: return "arrow.up.left.and.arrow.down.right"
        case .center: return "plus.rectangle"
        case .restore: return "arrow.uturn.backward"
        case .nextDisplay: return "display"
        case .previousDisplay: return "display"
        }
    }

    /// Halves cycle through 1/2, 2/3 and 1/3 when the same action is repeated.
    var cycles: Bool {
        switch self {
        case .leftHalf, .rightHalf, .topHalf, .bottomHalf: return true
        default: return false
        }
    }

    /// Tile as fractions of the visible frame, AppKit orientation (y grows upward).
    private func tile(step: Int) -> CGRect? {
        let widths: [CGFloat] = [1.0 / 2, 2.0 / 3, 1.0 / 3]
        let fraction = widths[((step % 3) + 3) % 3]
        switch self {
        case .leftHalf: return CGRect(x: 0, y: 0, width: fraction, height: 1)
        case .rightHalf: return CGRect(x: 1 - fraction, y: 0, width: fraction, height: 1)
        case .topHalf: return CGRect(x: 0, y: 1 - fraction, width: 1, height: fraction)
        case .bottomHalf: return CGRect(x: 0, y: 0, width: 1, height: fraction)
        case .topLeftQuarter: return CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .topRightQuarter: return CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .bottomLeftQuarter: return CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .bottomRightQuarter: return CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .leftThird: return CGRect(x: 0, y: 0, width: 1.0 / 3, height: 1)
        case .centerThird: return CGRect(x: 1.0 / 3, y: 0, width: 1.0 / 3, height: 1)
        case .rightThird: return CGRect(x: 2.0 / 3, y: 0, width: 1.0 / 3, height: 1)
        case .leftTwoThirds: return CGRect(x: 0, y: 0, width: 2.0 / 3, height: 1)
        case .rightTwoThirds: return CGRect(x: 1.0 / 3, y: 0, width: 2.0 / 3, height: 1)
        case .maximize: return CGRect(x: 0, y: 0, width: 1, height: 1)
        case .center, .restore, .nextDisplay, .previousDisplay: return nil
        }
    }

    /// Target frame in AppKit coordinates (bottom-left origin). `gap` is the space kept between
    /// windows and between a window and the screen edge. `current` is only used by `center`
    /// (and returned unchanged by the actions that do not resolve to a tile).
    func frame(in visibleFrame: CGRect, current: CGRect, gap: CGFloat = 0, cycleStep: Int = 0) -> CGRect {
        if self == .center {
            var size = current.size
            size.width = min(size.width, visibleFrame.width)
            size.height = min(size.height, visibleFrame.height)
            return CGRect(x: (visibleFrame.midX - size.width / 2).rounded(),
                          y: (visibleFrame.midY - size.height / 2).rounded(),
                          width: size.width, height: size.height)
        }
        guard let tile = tile(step: cycles ? cycleStep : 0) else { return current }
        let base = visibleFrame.insetBy(dx: gap, dy: gap)
        var result = CGRect(x: base.minX + tile.minX * base.width, y: base.minY + tile.minY * base.height,
                            width: tile.width * base.width, height: tile.height * base.height)
        let half = gap / 2
        // Interior edges share the gap between two neighbours; outer edges already got a full gap.
        if tile.minX > 0.0001 { result.origin.x += half; result.size.width -= half }
        if tile.maxX < 0.9999 { result.size.width -= half }
        if tile.minY > 0.0001 { result.origin.y += half; result.size.height -= half }
        if tile.maxY < 0.9999 { result.size.height -= half }
        return CGRect(x: result.minX.rounded(), y: result.minY.rounded(),
                      width: result.width.rounded(), height: result.height.rounded())
    }
}

enum WindowSnapResult: Equatable, Sendable {
    case done, noWindow, permissionRequired, notResizable
}

enum WindowSnapGeometry {
    static let gapOptions: [Double] = [0, 4, 8, 12]

    /// AppKit (bottom-left origin) <-> AX/CG (top-left origin of the primary display).
    /// The flip is its own inverse; `primaryHeight` is the height of `NSScreen.screens[0]`.
    static func flip(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func flip(_ point: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    /// Index of the frame that overlaps `window` the most; the nearest one when none overlaps.
    static func bestFrameIndex(for window: CGRect, in frames: [CGRect]) -> Int? {
        guard !frames.isEmpty else { return nil }
        var best = 0
        var bestArea: CGFloat = -1
        for (index, frame) in frames.enumerated() {
            let overlap = frame.intersection(window)
            let area = overlap.isNull ? 0 : overlap.width * overlap.height
            if area > bestArea { best = index; bestArea = area }
        }
        if bestArea > 0 { return best }
        let center = CGPoint(x: window.midX, y: window.midY)
        return frames.indices.min { distance(center, frames[$0]) < distance(center, frames[$1]) }
    }

    private static func distance(_ point: CGPoint, _ rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Display order used by next/previous: left to right, then top to bottom.
    static func displayOrder(_ frames: [CGRect]) -> [Int] {
        frames.indices.sorted { a, b in
            if frames[a].minX != frames[b].minX { return frames[a].minX < frames[b].minX }
            return frames[a].maxY > frames[b].maxY
        }
    }

    /// Index of the display that follows (`offset` 1) or precedes (`offset` -1) `current`, wrapping around.
    static func adjacentDisplay(from current: Int, offset: Int, frames: [CGRect]) -> Int {
        let order = displayOrder(frames)
        guard let position = order.firstIndex(of: current) else { return current }
        return order[((position + offset) % order.count + order.count) % order.count]
    }

    /// Moves a window to another display keeping its relative position, shrinking it if needed.
    static func relocate(_ window: CGRect, from source: CGRect, to target: CGRect) -> CGRect {
        let width = min(window.width, target.width)
        let height = min(window.height, target.height)
        let relX = source.width > window.width ? (window.minX - source.minX) / (source.width - window.width) : 0.5
        let relY = source.height > window.height ? (window.minY - source.minY) / (source.height - window.height) : 0.5
        let x = target.minX + min(max(relX, 0), 1) * (target.width - width)
        let y = target.minY + min(max(relY, 0), 1) * (target.height - height)
        return CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }

    static func isClose(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 3) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }
}

/// Drag-to-edge zones. Pure so the thresholds are testable.
enum WindowSnapZones {
    static let edgeThreshold: CGFloat = 5
    static let cornerLength: CGFloat = 80

    /// `pointer` and `screenFrame` use AppKit coordinates. Left/right edge: halves, top edge: maximize,
    /// corners: quarters. The bottom edge only triggers in the corners.
    static func action(pointer: CGPoint, screenFrame: CGRect) -> WindowSnapAction? {
        guard screenFrame.insetBy(dx: -1, dy: -1).contains(pointer) else { return nil }
        let nearLeft = pointer.x <= screenFrame.minX + edgeThreshold
        let nearRight = pointer.x >= screenFrame.maxX - edgeThreshold
        let nearTop = pointer.y >= screenFrame.maxY - edgeThreshold
        let nearBottom = pointer.y <= screenFrame.minY + edgeThreshold
        let inTopCorner = pointer.y >= screenFrame.maxY - cornerLength
        let inBottomCorner = pointer.y <= screenFrame.minY + cornerLength
        let inLeftCorner = pointer.x <= screenFrame.minX + cornerLength
        let inRightCorner = pointer.x >= screenFrame.maxX - cornerLength

        if nearLeft && inTopCorner { return .topLeftQuarter }
        if nearLeft && inBottomCorner { return .bottomLeftQuarter }
        if nearRight && inTopCorner { return .topRightQuarter }
        if nearRight && inBottomCorner { return .bottomRightQuarter }
        if nearTop && inLeftCorner { return .topLeftQuarter }
        if nearTop && inRightCorner { return .topRightQuarter }
        if nearBottom && inLeftCorner { return .bottomLeftQuarter }
        if nearBottom && inRightCorner { return .bottomRightQuarter }
        if nearLeft { return .leftHalf }
        if nearRight { return .rightHalf }
        if nearTop { return .maximize }
        return nil
    }
}

enum WindowSnapHotkeys {
    private static let mods = UInt32(controlKey | optionKey)
    private static let withCommand = UInt32(controlKey | optionKey | cmdKey)
    /// Üçte bir ve üçte iki yerleşimleri ⌃⌥⇧ kullanır; ⌃⌥D/E/T sırasıyla dikte, emoji seçici ve hızlı terminalin varsayılanıdır.
    private static let withShift = UInt32(controlKey | optionKey | shiftKey)

    /// Eski varsayılanlar (⌃⌥ + tuş); yalnızca taşıma için tutulur.
    static let legacyDefaults: [WindowSnapAction: Hotkey] = [
        .leftThird: Hotkey(keyCode: UInt32(kVK_ANSI_D), modifiers: mods),
        .centerThird: Hotkey(keyCode: UInt32(kVK_ANSI_F), modifiers: mods),
        .rightThird: Hotkey(keyCode: UInt32(kVK_ANSI_G), modifiers: mods),
        .leftTwoThirds: Hotkey(keyCode: UInt32(kVK_ANSI_E), modifiers: mods),
        .rightTwoThirds: Hotkey(keyCode: UInt32(kVK_ANSI_T), modifiers: mods)
    ]

    static let migrationFlagKey = "hotkeyDefaultsMigrated.v1"

    /// Kaydı eski varsayılana eşit olanları (kullanıcı özelleştirmemiş) siler; böylece yeni varsayılan geçerli olur.
    /// Özelleştirilmiş değerlere dokunmaz. Bir kez çalışır.
    static func migrateLegacyDefaults(store: FeatureDefaults) {
        guard !store.bool(migrationFlagKey) else { return }
        for (action, legacy) in legacyDefaults {
            let key = "hotkey.\(action.rawValue)"
            if let stored: StoredHotkey = store.value(key), stored.hotkey == legacy { store.remove(key) }
        }
        store.set(true, for: migrationFlagKey)
    }

    static let defaults: [WindowSnapAction: Hotkey] = [
        .leftHalf: Hotkey(keyCode: UInt32(kVK_LeftArrow), modifiers: mods),
        .rightHalf: Hotkey(keyCode: UInt32(kVK_RightArrow), modifiers: mods),
        .bottomHalf: Hotkey(keyCode: UInt32(kVK_DownArrow), modifiers: mods),
        .topHalf: Hotkey(keyCode: UInt32(kVK_UpArrow), modifiers: mods),
        .topLeftQuarter: Hotkey(keyCode: UInt32(kVK_ANSI_U), modifiers: mods),
        .topRightQuarter: Hotkey(keyCode: UInt32(kVK_ANSI_I), modifiers: mods),
        .bottomLeftQuarter: Hotkey(keyCode: UInt32(kVK_ANSI_J), modifiers: mods),
        .bottomRightQuarter: Hotkey(keyCode: UInt32(kVK_ANSI_K), modifiers: mods),
        .leftThird: Hotkey(keyCode: UInt32(kVK_ANSI_D), modifiers: withShift),
        .centerThird: Hotkey(keyCode: UInt32(kVK_ANSI_F), modifiers: withShift),
        .rightThird: Hotkey(keyCode: UInt32(kVK_ANSI_G), modifiers: withShift),
        .leftTwoThirds: Hotkey(keyCode: UInt32(kVK_ANSI_E), modifiers: withShift),
        .rightTwoThirds: Hotkey(keyCode: UInt32(kVK_ANSI_T), modifiers: withShift),
        .maximize: Hotkey(keyCode: UInt32(kVK_Return), modifiers: mods),
        .center: Hotkey(keyCode: UInt32(kVK_ANSI_C), modifiers: mods),
        .restore: Hotkey(keyCode: UInt32(kVK_Delete), modifiers: mods),
        .nextDisplay: Hotkey(keyCode: UInt32(kVK_RightArrow), modifiers: withCommand),
        .previousDisplay: Hotkey(keyCode: UInt32(kVK_LeftArrow), modifiers: withCommand)
    ]
}
