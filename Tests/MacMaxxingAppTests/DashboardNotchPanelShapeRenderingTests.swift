import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class DashboardNotchPanelShapeRenderingTests: LocalizedTestCase {
    @MainActor
    func testNotchConnectorRendersAtEverySupportedDashboardSize() throws {
        for canvasSize in WidgetCanvasSize.allowed {
            let bodySize = NotchPanelLayout.dashboardPanelSize(for: canvasSize)
            let metrics = NotchPanelLayout.dashboardNotchConnectorMetrics(
                forPanelWidth: bodySize.width
            )
            let renderSize = NSSize(
                width: bodySize.width,
                height: bodySize.height + metrics.height
            )
            let shape = DashboardNotchPanelShape(
                connectorMetrics: metrics,
                cornerRadius: 34
            )
            let path = shape.path(in: CGRect(origin: .zero, size: renderSize))

            XCTAssertTrue(
                path.contains(CGPoint(x: renderSize.width / 2, y: 1)),
                "\(canvasSize.rawValue) merkezde notcha temas etmeli"
            )
            XCTAssertFalse(
                path.contains(CGPoint(x: 1, y: 1)),
                "\(canvasSize.rawValue) omuzların dışında şeffaf kalmalı"
            )
            XCTAssertTrue(
                path.contains(CGPoint(x: renderSize.width / 2, y: renderSize.height - 2)),
                "\(canvasSize.rawValue) panel gövdesi kırpılmamalı"
            )

            let image = try render(
                AnyView(
                    ZStack {
                        Color(red: 0.72, green: 0.38, blue: 0.58)
                        shape.fill(Color.black)
                    }
                ),
                size: renderSize
            )
            XCTAssertGreaterThan(image.pixelsWide, 0)
            XCTAssertGreaterThan(image.pixelsHigh, 0)

            if let outputPath = ProcessInfo.processInfo.environment["MACMAXXING_NOTCH_PREVIEW_DIR"] {
                let outputURL = URL(fileURLWithPath: outputPath, isDirectory: true)
                try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
                let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
                try data.write(
                    to: outputURL.appendingPathComponent("dashboard-\(canvasSize.rawValue).png"),
                    options: .atomic
                )
            }
        }
    }

    @MainActor
    private func render(_ view: AnyView, size: NSSize) throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let representation = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: representation)
        return representation
    }
}
