import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class DashboardPageIndicatorRenderingTests: LocalizedTestCase {
    @MainActor
    func testFooterRendersBelowCanvasAtAllPanelSizes() throws {
        for canvas in WidgetCanvasSize.allowed {
            for count in [2, 8] {
                let pages = (1...count).map { DashboardPage(name: "Page \($0)", visibleWidgets: [],
                    widgetSizes: [:], widgetPlacements: [:], canvasSize: canvas) }
                let panel = NotchPanelLayout.dashboardPanelSize(for: canvas, pageCount: count)
                let content = VStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 18)
                        .fill(Color.white.opacity(0.06))
                        .overlay(alignment: .bottom) {
                            Text("Widget content · 13 hours")
                                .foregroundStyle(.green).padding(12)
                        }
                        .frame(height: NotchPanelLayout.dashboardCanvasHeight(for: canvas))
                    DashboardPageIndicator(pages: pages, selectedID: pages[0].id, onSelect: { _ in })
                        .padding(.top, NotchPanelLayout.dashboardPageIndicatorGap)
                }
                .padding(.horizontal, NotchPanelLayout.dashboardHorizontalPadding / 2)
                .padding(.top, NotchPanelLayout.dashboardContentTopPadding)
                .padding(.bottom, NotchPanelLayout.dashboardContentBottomPadding)
                .background(.black)
                let host = NSHostingView(rootView: content)
                XCTAssertEqual(host.fittingSize.height, panel.height, accuracy: 0.5)
                let bitmap = try renderTestBitmap(AnyView(content), size: NSSize(width: panel.width, height: panel.height), scale: 2)
                XCTAssertEqual(bitmap.pixelsHigh, Int(panel.height * 2))
                if let output = ProcessInfo.processInfo.environment["MACMAXXING_PAGE_PREVIEW_DIR"] {
                    let directory = URL(fileURLWithPath: output)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                        .write(to: directory.appendingPathComponent("footer-\(canvas.rawValue)-\(count).png"))
                }
            }
        }
    }
}
