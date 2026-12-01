import CoreGraphics
import Foundation

/// Pure layout and hit-testing maths for the action ring. Offsets use a y-down plane
/// (SwiftUI's convention): `(0, -r)` is 12 o'clock and angles grow clockwise.
enum ActionRingGeometry {
    static let maxItems = 8
    static let discDiameter: CGFloat = 52
    static let highlightScale: CGFloat = 1.14
    static let deadZone: CGFloat = 24
    /// Space kept free around the largest (highlighted) disc so shadows are never clipped.
    static let edgeMargin: CGFloat = 14

    static func clampedCount(_ count: Int) -> Int { min(max(count, 0), maxItems) }

    /// Distance from the centre to the disc centres; grows with the item count so discs never touch.
    static func radius(count: Int) -> CGFloat {
        let n = clampedCount(count)
        guard n > 1 else { return 62 }
        let needed = ((discDiameter + 10) / 2) / CGFloat(sin(Double.pi / Double(n)))
        return max(66, needed.rounded(.up))
    }

    /// Half the side of the square window that holds the whole ring.
    static func extent(count: Int) -> CGFloat {
        radius(count: count) + discDiameter * highlightScale / 2 + edgeMargin
    }

    static func windowSize(count: Int) -> CGSize {
        let side = extent(count: count) * 2
        return CGSize(width: side, height: side)
    }

    /// Slot centres relative to the ring centre; slot 0 is at 12 o'clock, then clockwise.
    static func slotOffsets(count: Int) -> [CGPoint] {
        let n = clampedCount(count)
        guard n > 0 else { return [] }
        let r = radius(count: n)
        let step = 2 * Double.pi / Double(n)
        return (0..<n).map { index in
            let angle = Double(index) * step
            return CGPoint(x: r * CGFloat(sin(angle)), y: -r * CGFloat(cos(angle)))
        }
    }

    /// The slot a pointer offset (from the ring centre) points at, or nil inside the dead zone.
    static func sector(for offset: CGPoint, count: Int, deadZone: CGFloat = ActionRingGeometry.deadZone) -> Int? {
        let n = clampedCount(count)
        guard n > 0, hypot(offset.x, offset.y) >= deadZone else { return nil }
        var angle = atan2(Double(offset.x), Double(-offset.y)) // clockwise from 12 o'clock
        if angle < 0 { angle += 2 * Double.pi }
        if n == 1 {
            let distance = min(angle, 2 * Double.pi - angle)
            return distance <= Double.pi / 2 ? 0 : nil
        }
        let step = 2 * Double.pi / Double(n)
        return Int((angle / step + 0.5).rounded(.down)) % n
    }

    /// Moves a desired centre so the whole ring window stays inside `frame`.
    static func clampedCenter(desired: CGPoint, in frame: CGRect, count: Int) -> CGPoint {
        let extent = extent(count: count)
        let minX = frame.minX + extent, maxX = frame.maxX - extent
        let minY = frame.minY + extent, maxY = frame.maxY - extent
        let x = minX > maxX ? frame.midX : min(max(desired.x, minX), maxX)
        let y = minY > maxY ? frame.midY : min(max(desired.y, minY), maxY)
        return CGPoint(x: x, y: y)
    }
}
