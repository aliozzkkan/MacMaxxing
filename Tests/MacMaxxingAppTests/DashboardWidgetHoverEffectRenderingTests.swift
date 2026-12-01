import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class DashboardWidgetHoverEffectRenderingTests: LocalizedTestCase {
    @MainActor
    func testOnlyFrameEffectDrawsFrame() {
        for effect in WidgetHoverEffect.allCases {
            let modifier = DashboardWidgetHoverModifier(
                effect: effect,
                tint: .cyan,
                isHovering: true
            )
            XCTAssertEqual(modifier.showsFrame, effect == .frame, "\(effect.title) bağımsız çalışmalı")
        }

        let inactiveFrame = DashboardWidgetHoverModifier(
            effect: .frame,
            tint: .cyan,
            isHovering: false
        )
        XCTAssertFalse(inactiveFrame.showsFrame)
    }

    @MainActor
    func testDefaultFrameHoverDoesNotWashOverWidgetContent() throws {
        let base = try render(hoverCard(effect: .none), size: NSSize(width: 180, height: 110))
        let frame = try render(hoverCard(effect: .frame), size: NSSize(width: 180, height: 110))

        let baseCenter = try XCTUnwrap(base.colorAt(x: 90, y: 55)?.usingColorSpace(.deviceRGB))
        let frameCenter = try XCTUnwrap(frame.colorAt(x: 90, y: 55)?.usingColorSpace(.deviceRGB))
        XCTAssertEqual(baseCenter.redComponent, frameCenter.redComponent, accuracy: 0.02)
        XCTAssertEqual(baseCenter.greenComponent, frameCenter.greenComponent, accuracy: 0.02)
        XCTAssertEqual(baseCenter.blueComponent, frameCenter.blueComponent, accuracy: 0.02)

        let baseEdge = try XCTUnwrap(base.colorAt(x: 90, y: 2)?.usingColorSpace(.deviceRGB))
        let frameEdge = try XCTUnwrap(frame.colorAt(x: 90, y: 2)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(frameEdge.brightnessComponent, baseEdge.brightnessComponent)
    }

    @MainActor
    func testEveryHoverEffectRendersAndCanProducePreviewGallery() throws {
        let gallery = VStack(spacing: 14) {
            ForEach(Array(WidgetHoverEffect.allCases.enumerated()), id: \.element) { index, effect in
                if index % 4 == 0 {
                    HStack(spacing: 14) {
                        ForEach(WidgetHoverEffect.allCases[index..<min(index + 4, WidgetHoverEffect.allCases.count)], id: \.self) { item in
                            self.hoverCard(effect: item)
                                .frame(width: 164, height: 104)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 42)
        .background(Color.black)

        let image = try render(AnyView(gallery), size: NSSize(width: 750, height: 318))
        XCTAssertEqual(image.pixelsWide, 1500)
        XCTAssertEqual(image.pixelsHigh, 636)

        if let outputPath = ProcessInfo.processInfo.environment["MACMAXXING_HOVER_PREVIEW_DIR"] {
            let outputURL = URL(fileURLWithPath: outputPath, isDirectory: true)
            try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
            let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
            try data.write(to: outputURL.appendingPathComponent("02-hover-effect-gallery.png"), options: .atomic)
        }
    }

    @MainActor
    private func hoverCard(effect: WidgetHoverEffect) -> AnyView {
        AnyView(
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color(red: 0.10, green: 0.12, blue: 0.14))
                VStack(spacing: 7) {
                    Image(systemName: "cursorarrow.motionlines")
                        .font(.system(size: 19, weight: .semibold))
                    Text(effect.title)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                }
                .foregroundStyle(.white.opacity(0.82))
            }
            .modifier(DashboardWidgetHoverModifier(
                effect: effect,
                tint: .cyan,
                isHovering: true
            ))
        )
    }

    @MainActor
    private func render(_ view: AnyView, size: NSSize) throws -> NSBitmapImageRep {
        try renderTestBitmap(view, size: size)
    }
}
