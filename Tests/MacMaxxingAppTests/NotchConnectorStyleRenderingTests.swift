import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Çentik bağlantısı stillerini gerçek panel genişliğinde ve genişlik sınırlarında
/// render eder; köprü ve omuzların genişlik ayarıyla birlikte ölçeklendiğini doğrular.
final class NotchConnectorStyleRenderingTests: LocalizedTestCase {
    private let panelWidth = 1_090.0

    func testWidthScalesBridgeAndShouldersTogether() {
        let base = NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: panelWidth)
        let narrow = NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: panelWidth, widthPercentage: 50)
        let wide = NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: panelWidth, widthPercentage: 200)
        XCTAssertEqual(narrow.bridgeWidth, base.bridgeWidth / 2, accuracy: 0.001)
        XCTAssertEqual(narrow.shoulderWidth, base.shoulderWidth / 2, accuracy: 0.001)
        XCTAssertEqual(narrow.height, base.height)
        XCTAssertGreaterThan(wide.bridgeWidth, base.bridgeWidth)
        let zero = NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: panelWidth, widthPercentage: 0)
        XCTAssertEqual(zero.shoulderWidth, 0)
        XCTAssertEqual(zero.bridgeWidth, NotchPanelLayout.minimumNotchConnectorBridgeWidth)
        XCTAssertEqual(DashboardAppearance(backgroundColor: .init(red: 0, green: 0, blue: 0), widgetColor: .init(red: 0, green: 0, blue: 0),
                                           buttonColor: .init(red: 0, green: 0, blue: 0), borderColor: .init(red: 0, green: 0, blue: 0),
                                           notchConnectorWidthPercentage: 999).notchConnectorWidthPercentage, 200)
    }

    func testEveryStyleStaysInsidePanelAndCoversBridge() {
        let rect = CGRect(x: 0, y: 0, width: panelWidth, height: 200)
        for percentage in [0, 5, 10, 50, 100, 200] {
            let metrics = NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: panelWidth, widthPercentage: percentage)
            for style in DashboardNotchConnectorStyle.allCases {
                let path = DashboardNotchPanelShape(connectorMetrics: metrics, cornerRadius: 34, style: style).path(in: rect)
                XCTAssertTrue(rect.insetBy(dx: -0.5, dy: -0.5).contains(path.boundingRect), "\(style) %\(percentage)")
                // Köprünün kenarına yakın, çentik yüksekliğinin ortasındaki nokta dolu olmalı.
                // Typed in steps: Xcode 26.3 (CI) finds the one-line form ambiguous.
                let halfBridge: CGFloat = CGFloat(metrics.bridgeWidth) / 2
                let probeX: CGFloat = rect.midX + halfBridge - 2
                let probeY: CGFloat = CGFloat(metrics.height) / 2
                let probe = CGPoint(x: probeX, y: probeY)
                XCTAssertTrue(path.contains(probe), "\(style) %\(percentage) köprü dolu olmalı")
            }
        }
    }

    func testZeroWidthKeepsSmallConcaveFilletInsteadOfSquareCorner() {
        let rect = CGRect(x: 0, y: 0, width: panelWidth, height: 200)
        let metrics = NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: panelWidth, widthPercentage: 0)
        for style in DashboardNotchConnectorStyle.allCases {
            let path = DashboardNotchPanelShape(connectorMetrics: metrics, cornerRadius: 34, style: style).path(in: rect)
            let bridgeRight = rect.midX + metrics.bridgeWidth / 2
            // Gövde üstünün hemen üzerinde, köprünün biraz dışı kıvrım tarafından doldurulur.
            XCTAssertTrue(path.contains(CGPoint(x: bridgeRight + 8, y: metrics.height - 1)), "\(style) kıvrım yok")
            // Köprünün üst kenarının dışı boş kalır; kıvrım çentiğin yanına taşmaz.
            XCTAssertFalse(path.contains(CGPoint(x: bridgeRight + 8, y: 2)), "\(style) kıvrım fazla geniş")
        }
    }

    @MainActor
    func testStylesRenderAtRealPanelWidth() throws {
        guard let output = ProcessInfo.processInfo.environment["MACMAXXING_NOTCH_CONNECTOR_PREVIEW_DIR"] else { return }
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let size = NSSize(width: panelWidth, height: 110)
        for percentage in [0, 5, 10, 50, 100, 200] {
            let metrics = NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: panelWidth, widthPercentage: percentage)
            for style in DashboardNotchConnectorStyle.allCases {
                let view = ZStack(alignment: .top) {
                    LinearGradient(colors: [.indigo, .teal], startPoint: .leading, endPoint: .trailing)
                    Rectangle().fill(Color.black.opacity(0.85)).frame(width: 190, height: 32)
                        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10))
                    DashboardNotchPanelShape(connectorMetrics: metrics, cornerRadius: 34, style: style)
                        .fill(Color(red: 0.05, green: 0.25, blue: 0.08))
                        .frame(height: 140)
                }
                .frame(width: size.width, height: size.height, alignment: .top)
                .clipped()
                let image = try renderTestBitmap(AnyView(view), size: size, scale: 1)
                let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
                try data.write(to: directory.appendingPathComponent("\(style.rawValue)-\(percentage).png"), options: .atomic)
            }
        }

        let settings = AnyView(SettingsPanelView(
            settings: .default, updateState: .idle, permissions: [], logPath: "",
            onPreview: { _ in }, onSave: { _ in }, onClose: {}, onCheckForUpdates: {}, onOpenUpdate: {},
            onRequestPermissions: {}, onRevealLogs: {}, initialSection: .dynamicIsland
        ))
        let image = try renderTestBitmap(settings, size: NSSize(width: 900, height: 2_400), scale: 1)
        let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
        try data.write(to: directory.appendingPathComponent("settings.png"), options: .atomic)
    }
}
