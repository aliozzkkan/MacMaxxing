import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class WidgetResizeControlRenderingTests: LocalizedTestCase {
    func testDimensionStepperButtonsMeetMinimumHitTarget() {
        XCTAssertGreaterThanOrEqual(WidgetDimensionStepperMetrics.buttonWidth, 44)
        XCTAssertGreaterThanOrEqual(WidgetDimensionStepperMetrics.buttonHeight, 44)
    }

    @MainActor
    func testSizeStudioKeepsSamePopoverSizeForEveryWidgetDimension() {
        let fittingSizes = WidgetCatalog.allWidgetSizes.map { widgetSize in
            let view = WidgetSizeSelectorPopover(
                subject: WidgetSizeSelectorSubject(
                    title: "Test", systemImageName: "square", allowedSizes: WidgetCatalog.allWidgetSizes
                ),
                size: widgetSize,
                canvasSize: WidgetCanvasSize(columns: 8, rows: 4),
                style: .studio,
                accent: Color(red: 70 / 255, green: 155 / 255, blue: 1),
                onSizeChanged: { _ in },
                onDismiss: {}
            )
            let host = NSHostingView(rootView: view)
            host.layoutSubtreeIfNeeded()
            return host.fittingSize
        }

        let referenceSize = fittingSizes[0]
        for (widgetSize, fittingSize) in zip(WidgetCatalog.allWidgetSizes, fittingSizes) {
            XCTAssertEqual(fittingSize.width, referenceSize.width, accuracy: 0.5, widgetSize.rawValue)
            XCTAssertEqual(fittingSize.height, referenceSize.height, accuracy: 0.5, widgetSize.rawValue)
        }
    }

    @MainActor
    func testDirectResizeControlsRenderAtEverySupportedWidgetSize() throws {
        for size in AppWidgetSize.allCases {
            let frame = dashboardWidgetFrameSize(for: size)
            let view = WidgetDirectResizeControls(
                size: size,
                accent: Color(red: 70 / 255, green: 155 / 255, blue: 1),
                onChanged: { _, _ in },
                onEnded: {},
                onCancel: {}
            )
            let image = try render(AnyView(view), size: frame)

            XCTAssertEqual(image.pixelsWide, Int(frame.width * imageScale))
            XCTAssertEqual(image.pixelsHigh, Int(frame.height * imageScale))
            XCTAssertGreaterThan(nonTransparentPixelCount(in: image), 0, "\(size.rawValue) kontrolleri boş render edilmemeli")
            try saveIfRequested(image, name: "direct-resize-\(size.rawValue).png")
        }
    }

    @MainActor
    func testBothRightClickSizeSelectorsRender() throws {
        for style in WidgetSizeSelectorStyle.allCases {
            let view = WidgetSizeSelectorPopover(
                subject: WidgetSizeSelectorSubject(
                    title: "Test", systemImageName: "square", allowedSizes: WidgetCatalog.allWidgetSizes
                ),
                size: .twoByFour,
                canvasSize: WidgetCanvasSize(columns: 8, rows: 4),
                style: style,
                accent: Color(red: 70 / 255, green: 155 / 255, blue: 1),
                onSizeChanged: { _ in },
                onDismiss: {}
            )
            let size = style == .quickPalette ? NSSize(width: 438, height: 620) : NSSize(width: 390, height: 590)
            let image = try render(AnyView(view), size: size)

            XCTAssertGreaterThan(nonTransparentPixelCount(in: image), 0)
            try saveIfRequested(image, name: "selector-\(style.rawValue).png")
        }
    }

    @MainActor
    private func render(_ view: AnyView, size: NSSize) throws -> NSBitmapImageRep {
        try renderTestBitmap(view, size: size, scale: imageScale)
    }

    private func dashboardWidgetFrameSize(for size: AppWidgetSize) -> NSSize {
        let span = WidgetGridLayout.span(for: size)
        let unit = CGFloat(NotchPanelLayout.dashboardGridRowHeight)
        let gap = CGFloat(NotchPanelLayout.dashboardGridRowSpacing)
        return NSSize(
            width: CGFloat(span.columns) * unit + CGFloat(max(0, span.columns - 1)) * gap,
            height: CGFloat(span.rows) * unit + CGFloat(max(0, span.rows - 1)) * gap
        )
    }

    private var imageScale: CGFloat { 2 }

    private func nonTransparentPixelCount(in image: NSBitmapImageRep) -> Int {
        var count = 0
        for y in 0..<image.pixelsHigh {
            for x in 0..<image.pixelsWide where image.colorAt(x: x, y: y)?.alphaComponent ?? 0 > 0.01 {
                count += 1
            }
        }
        return count
    }

    private func saveIfRequested(_ image: NSBitmapImageRep, name: String) throws {
        guard let outputPath = ProcessInfo.processInfo.environment["MACMAXXING_UI_RENDER_OUTPUT"] else { return }
        let outputURL = URL(fileURLWithPath: outputPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
        let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
        try data.write(to: outputURL.appendingPathComponent(name), options: .atomic)
    }
}
