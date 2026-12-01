import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetFoundation
import SwiftUI
import XCTest

/// W2: the render matrix covers `full`, `empty` and `longText`; these are the other states of the two
/// packages (every recorder mode, every window-layout result line) in every size at real grid metrics.
@MainActor
private func assertStatesRender(_ id: String, states names: [String], file: StaticString = #filePath, line: UInt = #line) throws {
    let envelope = try PackageTestSupport.envelope(id)
    let states = try PackageTestSupport.states(id)
    for name in names {
        let state = try XCTUnwrap(states[name], "\(id): no \(name) state", file: file, line: line)
        for size in envelope.manifest.presentation.allowedSizes {
            let frame = PackageTestSupport.frameSize(for: size)
            let model = PackageTestSupport.model(envelope, state: state)
            let image = try renderTestBitmap(
                AnyView(PackageWidgetTile(model: model, size: size, surface: .card, onAction: { _, _ in }, onOpenDetails: {})
                    .environment(\.colorScheme, .dark)),
                size: frame
            )
            writePackagePreview(image, name: "\(id.split(separator: ".").last ?? "")-solid-\(size.rawValue)-\(name)")
            let scale = CGFloat(image.pixelsWide) / frame.width
            let inset = Int((WidgetSurfaceMetrics.safeContentInset(for: size) * scale).rounded(.down))
            let outside = PackageTestSupport.foregroundPixels(image, inset: inset, border: Int((2 * scale).rounded(.up)))
            XCTAssertEqual(outside, 0, "\(id) \(size.rawValue) \(name): content crosses the safe inset", file: file, line: line)
            XCTAssertGreaterThan(PackageTestSupport.visiblePixels(image), 200, "\(id) \(size.rawValue) \(name): drew nothing", file: file, line: line)
        }
        let detail = PackageTestSupport.model(envelope, state: state)
        let image = try renderTestBitmap(
            AnyView(PackageWidgetTile(model: detail, size: .fourByFour, surface: .detail, onAction: { _, _ in }, onOpenDetails: {}, onClose: {})
                .environment(\.colorScheme, .dark)),
            size: PackageTestSupport.detailSize
        )
        writePackagePreview(image, name: "\(id.split(separator: ".").last ?? "")-solid-detail-\(name)")
        let scale = CGFloat(image.pixelsWide) / PackageTestSupport.detailSize.width
        let edge = PackageTestSupport.foregroundPixels(image, inset: Int(12 * scale), border: Int((3 * scale).rounded(.up)))
        XCTAssertEqual(edge, 0, "\(id) detail \(name): content reaches the popup edge", file: file, line: line)
    }
}

@MainActor
final class WindowLayoutPackageRenderTests: LocalizedTestCase {
    func testResultLinesAndNoTargetStayInsideTheSafeInset() throws {
        try assertStatesRender("app.macmaxxing.window-layout", states: ["noTarget", "noWindow", "notResizable"])
    }

    func testEveryActionNameTheViewsSendExistsInTheScript() throws {
        let envelope = try PackageTestSupport.envelope("app.macmaxxing.window-layout")
        let script = try XCTUnwrap(envelope.script)
        let data = try JSONEncoder().encode(envelope.views)
        let text = String(decoding: data, as: UTF8.self)
        let actions = text.components(separatedBy: "\"do:").dropFirst().compactMap { $0.components(separatedBy: "\"").first }
        XCTAssertFalse(actions.isEmpty)
        for action in Set(actions) {
            XCTAssertTrue(script.contains("\(action):"), "script does not know window action \(action)")
        }
    }
}

@MainActor
final class ScreenRecorderCapabilityRenderTests: LocalizedTestCase {
    func testEveryRecorderModeStaysInsideTheSafeInset() throws {
        try assertStatesRender("app.macmaxxing.screen-recorder",
                               states: ["recording", "preparing", "finishing", "finished", "failed", "unavailable"])
    }
}
