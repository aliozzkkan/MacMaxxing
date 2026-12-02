import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// En büyük köşe ölçeğinde (1,5×; alt köşe 48 pt) ana, medya ve raf sayfalarının içeriği adanın
/// yuvarlak alt köşelerinde kırpılmamalı: köşe yayının dışında içerik pikseli kalmaz.
@MainActor
final class IslandCornerScaleRenderingTests: LocalizedTestCase {
    override func tearDown() {
        IslandCustomizationRuntime.install(.default)
        super.tearDown()
    }

    private func makeModel(tab: IslandTab) -> IslandModel {
        let model = IslandModel(dataSource: IslandDataSource(
            readMedia: { nil }, readCalendar: { CalendarSnapshot(status: .unavailable, events: []) },
            sendCommand: { _, _ in }, seek: { _, _ in }
        ))
        model.setLyricsForPreview(.idle, enabled: false)
        model.ingestMedia(NowPlayingSnapshot(
            state: .playing, title: "Blinding Lights", artist: "The Weeknd", appName: "Music",
            albumTitle: "After Hours", artworkData: nil, elapsedTime: 84, duration: 200,
            queueItems: (1...4).map { NowPlayingQueueItem(id: "\($0)", title: "Parça \($0)", artist: "Sanatçı", duration: 180) }
        ), at: Date())
        model.selectedTab = tab
        return model
    }

    /// Alt iki köşede, `radius` yarıçaplı yayın dışında kalan görünür piksel sayısı.
    private func pixelsOutsideBottomCorners(_ bitmap: NSBitmapImageRep, radius: CGFloat, scale: CGFloat) -> Int {
        let width = CGFloat(bitmap.pixelsWide) / scale
        let height = CGFloat(bitmap.pixelsHigh) / scale
        var count = 0
        for py in 0..<bitmap.pixelsHigh {
            let y = CGFloat(py) / scale
            guard y > height - radius else { continue }
            for px in 0..<bitmap.pixelsWide {
                let x = CGFloat(px) / scale
                guard x < radius || x > width - radius else { continue }
                let centerX = x < radius ? radius : width - radius
                let centerY = height - radius
                let distance = hypot(x - centerX, y - centerY)
                // Yayın 1 pt dışı; kenar yumuşatması için pay bırakılır.
                guard distance > radius + 1 else { continue }
                if (bitmap.colorAt(x: px, y: py)?.alphaComponent ?? 0) > 0.15 { count += 1 }
            }
        }
        return count
    }

    func testPagesStayInsideBottomCornersAtMaximumCornerScale() throws {
        let grid = CGSize(width: 1_090, height: 330)
        for density in IslandDensity.allCases {
            var custom = IslandCustomization.default
            custom.cornerScale = IslandCustomization.cornerScaleRange.upperBound
            custom.density = density
            IslandCustomizationRuntime.install(custom)
            let radius = IslandShapeMetrics.expandedBottomRadius
            XCTAssertEqual(radius, 48, accuracy: 0.01)

            for tab in [IslandTab.home, .media, .shelf] {
                let model = makeModel(tab: tab)
                let body = model.bodySize(gridSize: grid)
                let size = NSSize(width: body.width, height: body.height)
                let view = IslandLayoutView(model: model, gridSize: grid, connectorHeight: 0) { Color.clear }
                    .environment(\.colorScheme, .dark)
                let bitmap = try renderTestBitmap(AnyView(view), size: size, scale: 2)
                let outside = pixelsOutsideBottomCorners(bitmap, radius: radius, scale: 2)
                XCTAssertEqual(outside, 0, "\(tab)/\(density): içerik 48 pt köşe yayının dışına taşıyor")
            }
        }
    }

    func testOuterPaddingKeepsRectangularContentInsideTheMaximumCornerArc() {
        // Dikdörtgen bir içerik köşesi (p, p) noktasındadır; yayın içinde kalması için p ≥ R(1 − 1/√2).
        for density in IslandDensity.allCases {
            var custom = IslandCustomization.default
            custom.cornerScale = IslandCustomization.cornerScaleRange.upperBound
            custom.density = density
            IslandCustomizationRuntime.install(custom)
            let needed = IslandShapeMetrics.expandedBottomRadius * (1 - 1 / 2.0.squareRoot())
            XCTAssertGreaterThanOrEqual(IslandLayoutMetrics.outerPadding, needed - 0.01, "\(density)")
        }
    }
}
