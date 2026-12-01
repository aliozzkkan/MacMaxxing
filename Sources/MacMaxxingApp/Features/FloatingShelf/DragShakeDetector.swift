import CoreGraphics
import MacMaxxingCore
import Foundation

/// How readily a shake opens the floating shelf; the value is the number of direction reversals.
enum DragShakeSensitivity: String, CaseIterable, Identifiable {
    case low, medium, high

    var id: String { rawValue }

    var reversals: Int {
        switch self {
        case .low: return 4
        case .medium: return 3
        case .high: return 2
        }
    }

    var title: String {
        switch self {
        case .low: return L10n.tr("Düşük")
        case .medium: return L10n.tr("Orta")
        case .high: return L10n.tr("Yüksek")
        }
    }
}

/// Recognises a left-right shake from pointer positions fed while a drag is in progress.
///
/// A reversal counts when the pointer turns around after a stroke of at least `minimumStroke`
/// points. The detector fires once when `requiredReversals` reversals happen within `window`
/// seconds, then stays quiet until `reset()` (the drag ended). Only the horizontal axis matters.
struct DragShakeDetector {
    var requiredReversals: Int
    var window: TimeInterval
    var minimumStroke: CGFloat
    /// How far the pointer must come back before the turn is believed (filters jitter).
    var turnSlack: CGFloat

    private var direction: CGFloat = 0
    private var strokeStart: CGFloat = 0
    private var extreme: CGFloat = 0
    private var lastX: CGFloat?
    private var reversalTimes: [TimeInterval] = []
    private var hasFired = false

    init(requiredReversals: Int = 3, window: TimeInterval = 0.6, minimumStroke: CGFloat = 30, turnSlack: CGFloat = 6) {
        self.requiredReversals = max(1, requiredReversals)
        self.window = window
        self.minimumStroke = minimumStroke
        self.turnSlack = turnSlack
    }

    var didFire: Bool { hasFired }

    mutating func reset() {
        direction = 0
        strokeStart = 0
        extreme = 0
        lastX = nil
        reversalTimes.removeAll()
        hasFired = false
    }

    /// Returns true exactly once per drag, on the sample that completes the shake.
    mutating func feed(_ point: CGPoint, at time: TimeInterval) -> Bool {
        let x = point.x
        guard !hasFired else { return false }
        guard lastX != nil else {
            lastX = x
            strokeStart = x
            extreme = x
            return false
        }
        lastX = x

        if direction == 0 {
            if abs(x - strokeStart) >= minimumStroke {
                direction = x > strokeStart ? 1 : -1
                extreme = x
            }
            return false
        }

        if (x - extreme) * direction > 0 {
            extreme = x
            return false
        }
        guard (extreme - x) * direction >= turnSlack else { return false }

        // The pointer turned around.
        if abs(extreme - strokeStart) >= minimumStroke {
            reversalTimes.append(time)
            reversalTimes.removeAll { time - $0 > window }
            direction = -direction
            strokeStart = extreme
            extreme = x
            if reversalTimes.count >= requiredReversals {
                hasFired = true
                return true
            }
        } else {
            // A twitch, not a stroke: start over from here.
            direction = 0
            strokeStart = x
            extreme = x
        }
        return false
    }
}

/// Where the floating shelf appears: under the pointer, but never outside the visible screen area.
enum FloatingShelfPlacement {
    /// Two full rows of tiles fit under the header: 10 + 22 + 6 + (58 × 2 + 4) + 8.
    static let panelSize = CGSize(width: 280, height: 166)
    static let pointerGap: CGFloat = 18

    /// Cocoa screen coordinates (origin bottom-left).
    static func frame(pointer: CGPoint, size: CGSize = panelSize, visibleFrame: CGRect) -> CGRect {
        var origin = CGPoint(x: pointer.x - size.width / 2, y: pointer.y - pointerGap - size.height)
        let maxX = visibleFrame.maxX - size.width
        let maxY = visibleFrame.maxY - size.height
        origin.x = min(max(origin.x, visibleFrame.minX), max(visibleFrame.minX, maxX))
        origin.y = min(max(origin.y, visibleFrame.minY), max(visibleFrame.minY, maxY))
        return CGRect(origin: origin, size: size)
    }
}
