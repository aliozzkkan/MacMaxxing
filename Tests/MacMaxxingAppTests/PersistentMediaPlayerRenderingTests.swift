import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class PersistentMediaPlayerRenderingTests: LocalizedTestCase {
    func testArtworkUsesAFivePointBlackSeparationFrame() {
        XCTAssertEqual(PersistentMediaPlayerLayout.artworkFrameWidth, 5)
    }

    func testCompactExpandControlHasAWiderHitTargetThanMediaControls() {
        XCTAssertEqual(PersistentMediaPlayerLayout.compactControlWidth, 18)
        XCTAssertEqual(PersistentMediaPlayerLayout.compactExpandHitWidth, 30)
        XCTAssertEqual(
            PersistentMediaPlayerLayout.compactControlHeight,
            PersistentMediaPlayerLayout.compactSize.height
        )
        XCTAssertGreaterThan(
            PersistentMediaPlayerLayout.compactExpandHitWidth,
            PersistentMediaPlayerLayout.compactControlWidth
        )
        XCTAssertLessThanOrEqual(
            PersistentMediaPlayerLayout.compactExpandHitWidth,
            PersistentMediaPlayerLayout.compactSize.height
        )
    }

    func testExpandedCollapseControlUsesALargeSquareHitTarget() {
        XCTAssertEqual(PersistentMediaPlayerLayout.expandedCollapseHitSize.width, 36)
        XCTAssertEqual(PersistentMediaPlayerLayout.expandedCollapseHitSize.height, 36)
        XCTAssertGreaterThan(
            PersistentMediaPlayerLayout.expandedCollapseHitSize.width,
            PersistentMediaPlayerLayout.compactExpandHitWidth
        )
    }

    func testTenSecondSeekTargetsClampToTheAvailableTimeline() {
        XCTAssertEqual(PersistentMediaSeek.target(elapsedTime: 82, duration: 244, offset: -10), 72)
        XCTAssertEqual(PersistentMediaSeek.target(elapsedTime: 82, duration: 244, offset: 10), 92)
        XCTAssertEqual(PersistentMediaSeek.target(elapsedTime: 4, duration: 244, offset: -10), 0)
        XCTAssertEqual(PersistentMediaSeek.target(elapsedTime: 240, duration: 244, offset: 10), 244)
        XCTAssertNil(PersistentMediaSeek.target(elapsedTime: nil, duration: 244, offset: 10))
    }

    func testNotchPlayerUsesTheRealScreenTopInsteadOfTheVisibleFrameBoundary() {
        let screenFrame = NSRect(x: 0, y: 0, width: 1_512, height: 982)
        let placement = PanelPlacement(kind: .notch, handleWidth: 188, handleHeight: 32, verticalOffset: 6)

        let compact = PersistentMediaPlayerLayout.windowFrame(
            on: screenFrame,
            placement: placement,
            isExpanded: false
        )
        let expanded = PersistentMediaPlayerLayout.windowFrame(
            on: screenFrame,
            placement: placement,
            isExpanded: true
        )

        XCTAssertEqual(compact.maxY, screenFrame.maxY)
        XCTAssertEqual(expanded.maxY, screenFrame.maxY)
        XCTAssertEqual(compact.midX, screenFrame.midX)
        XCTAssertEqual(expanded.midX, screenFrame.midX)
        XCTAssertGreaterThanOrEqual(compact.width, 244 * 1.5)
        XCTAssertGreaterThanOrEqual(expanded.width, 360 * 1.5)
    }

    func testTopCapsuleCustomizationMovesAndScalesBothTopBarSurfaces() {
        let screenFrame = NSRect(x: 0, y: 0, width: 1_512, height: 982)
        let placement = PanelPlacement(kind: .notch, handleWidth: 188, handleHeight: 32, verticalOffset: 6)

        let handle = TopBarHandleLayout.frame(
            on: screenFrame,
            placement: placement,
            offsetX: 42,
            offsetY: 18,
            sizePercentage: 150
        )
        let media = PersistentMediaPlayerLayout.windowFrame(
            on: screenFrame,
            placement: placement,
            isExpanded: false,
            offsetX: 42,
            offsetY: 18,
            sizePercentage: 150
        )

        XCTAssertEqual(handle.width, 188 * 1.5)
        XCTAssertEqual(handle.height, 32 * 1.5)
        XCTAssertEqual(handle.midX, screenFrame.midX + 42)
        XCTAssertEqual(handle.maxY, screenFrame.maxY - 6 - 18)
        XCTAssertEqual(media.width, PersistentMediaPlayerLayout.compactSize.width * 1.5)
        XCTAssertEqual(media.height, PersistentMediaPlayerLayout.compactSize.height * 1.5)
        XCTAssertEqual(media.midX, screenFrame.midX + 42)
        XCTAssertEqual(media.maxY, screenFrame.maxY - 18)
    }

    func testWidthAdjustmentOnlyChangesTheHorizontalDimension() {
        let screenFrame = NSRect(x: 0, y: 0, width: 1_512, height: 982)
        let placement = PanelPlacement(kind: .notch, handleWidth: 188, handleHeight: 32, verticalOffset: 6)

        let handle = TopBarHandleLayout.frame(
            on: screenFrame,
            placement: placement,
            offsetX: 0,
            offsetY: 0,
            sizePercentage: 115,
            widthAdjustment: 137
        )
        let media = PersistentMediaPlayerLayout.windowFrame(
            on: screenFrame,
            placement: placement,
            isExpanded: false,
            sizePercentage: 115,
            widthAdjustment: 137
        )

        XCTAssertEqual(handle.width, 188 * 1.15 + 137, accuracy: 0.001)
        XCTAssertEqual(handle.height, 32 * 1.15, accuracy: 0.001)
        XCTAssertEqual(media.width, PersistentMediaPlayerLayout.compactSize.width * 1.15 + 137, accuracy: 0.001)
        XCTAssertEqual(media.height, PersistentMediaPlayerLayout.compactSize.height * 1.15, accuracy: 0.001)
        XCTAssertEqual(handle.midX, screenFrame.midX, accuracy: 0.001)
        XCTAssertEqual(media.midX, screenFrame.midX, accuracy: 0.001)
    }

    @MainActor
    func testCompactAndExpandedPlayersRenderAtTheirRealSizes() throws {
        let snapshot = NowPlayingSnapshot(
            state: .playing,
            title: "Midnight City",
            artist: "M83",
            appName: "Spotify",
            albumTitle: "Hurry Up, We're Dreaming",
            artworkData: try artworkData(),
            elapsedTime: 82,
            duration: 244,
            queueItems: [
                NowPlayingQueueItem(id: "1", title: "Instant Crush", artist: "Daft Punk", duration: 337, artworkData: try artworkData()),
                NowPlayingQueueItem(id: "2", title: "The Less I Know the Better", artist: "Tame Impala", duration: 216, artworkData: try artworkData()),
                NowPlayingQueueItem(id: "3", title: "505", artist: "Arctic Monkeys", duration: 253, artworkData: try artworkData())
            ]
        )

        let compact = try render(snapshot: snapshot, isExpanded: false)
        XCTAssertEqual(compact.pixelsWide, Int(PersistentMediaPlayerLayout.compactSize.width * 2))
        XCTAssertEqual(compact.pixelsHigh, Int(PersistentMediaPlayerLayout.compactSize.height * 2))

        let expanded = try render(snapshot: snapshot, isExpanded: true)
        XCTAssertEqual(expanded.pixelsWide, Int(PersistentMediaPlayerLayout.expandedSize.width * 2))
        XCTAssertEqual(expanded.pixelsHigh, Int(PersistentMediaPlayerLayout.expandedSize.height * 2))

        if let outputDirectory = ProcessInfo.processInfo.environment["MACMAXXING_MEDIA_BAR_PREVIEW_DIR"] {
            let directory = URL(fileURLWithPath: outputDirectory, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try pngData(compact).write(to: directory.appendingPathComponent("persistent-media-compact.png"), options: .atomic)
            try pngData(expanded).write(to: directory.appendingPathComponent("persistent-media-expanded.png"), options: .atomic)
        }
    }

    @MainActor
    func testEmptyMediaStateRendersWithoutOverflow() throws {
        for isExpanded in [false, true] {
            let image = try render(snapshot: nil, isExpanded: isExpanded)
            let size = isExpanded ? PersistentMediaPlayerLayout.expandedSize : PersistentMediaPlayerLayout.compactSize
            XCTAssertEqual(image.pixelsWide, Int(size.width * 2))
            XCTAssertEqual(image.pixelsHigh, Int(size.height * 2))
            if let outputDirectory = ProcessInfo.processInfo.environment["MACMAXXING_MEDIA_BAR_PREVIEW_DIR"] {
                let directory = URL(fileURLWithPath: outputDirectory, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try pngData(image).write(to: directory.appendingPathComponent("persistent-media-empty-\(isExpanded ? "expanded" : "compact").png"))
            }
        }
    }

    @MainActor
    func testCompactPlayerHasAnOpaqueBackgroundBehindTheNotchGap() throws {
        let image = try render(snapshot: nil, isExpanded: false)
        let centerX = image.pixelsWide / 2
        let centerY = image.pixelsHigh / 2
        let centerColor = try XCTUnwrap(image.colorAt(x: centerX, y: centerY))

        XCTAssertEqual(centerColor.alphaComponent, 1, accuracy: 0.001)
        XCTAssertEqual(centerColor.redComponent, 0, accuracy: 0.001)
        XCTAssertEqual(centerColor.greenComponent, 0, accuracy: 0.001)
        XCTAssertEqual(centerColor.blueComponent, 0, accuracy: 0.001)
    }

    @MainActor
    func testCompactPlayerHasSoftLowerCornersAndAnAttachedUpperEdge() throws {
        let image = try render(snapshot: nil, isExpanded: false)
        // Test both vertical orientations: one edge joins the screen, the
        // opposite edge must be rounded, rather than a rectangular strip.
        for x in [0, image.pixelsWide - 1] {
            let first = try XCTUnwrap(image.colorAt(x: x, y: 0)).alphaComponent
            let last = try XCTUnwrap(image.colorAt(x: x, y: image.pixelsHigh - 1)).alphaComponent
            XCTAssertLessThan(min(first, last), 0.05)
            XCTAssertGreaterThan(max(first, last), 0.95)
        }
    }

    @MainActor
    func testCompactPlayerAppliesTheConfiguredBackgroundOpacity() throws {
        let image = try render(snapshot: nil, isExpanded: false, mediaPlayerOpacity: 0.4)
        let centerColor = try XCTUnwrap(
            image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh / 2)
        )

        XCTAssertEqual(centerColor.alphaComponent, 0.4, accuracy: 0.02)
    }

    @MainActor
    func testBrowserExpandedPlayerWithSeekControlsRendersAtItsRealSize() throws {
        let snapshot = NowPlayingSnapshot(
            state: .playing,
            title: "Gizli Dünyalar | Hırsız Eş",
            artist: "Gizli Dünyalar",
            appName: "Microsoft Edge",
            elapsedTime: 82,
            duration: 244
        )

        for percentage in [
            AppSettings.topCapsuleSizePercentageRange.lowerBound,
            AppSettings.defaultTopCapsuleSizePercentage,
            AppSettings.topCapsuleSizePercentageRange.upperBound
        ] {
            let image = try render(
                snapshot: snapshot,
                isExpanded: true,
                sizePercentage: percentage
            )
            let scale = CGFloat(percentage) / 100
            XCTAssertEqual(image.pixelsWide, Int(ceil(PersistentMediaPlayerLayout.expandedSize.width * scale * 2)))
            XCTAssertEqual(image.pixelsHigh, Int(ceil(PersistentMediaPlayerLayout.expandedSize.height * scale * 2)))

            if let outputDirectory = ProcessInfo.processInfo.environment["MACMAXXING_MEDIA_BAR_PREVIEW_DIR"] {
                let directory = URL(fileURLWithPath: outputDirectory, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try pngData(image).write(
                    to: directory.appendingPathComponent("persistent-media-browser-expanded-\(percentage).png"),
                    options: .atomic
                )
            }
        }
    }

    @MainActor
    func testMusicPlayerWithoutQueueRendersNavigationControls() throws {
        let snapshot = NowPlayingSnapshot(
            state: .playing,
            title: "That's Just Me",
            artist: "Riley Green",
            appName: "Spotify",
            elapsedTime: 42,
            duration: 193
        )

        let image = try render(snapshot: snapshot, isExpanded: true)
        XCTAssertEqual(image.pixelsWide, Int(PersistentMediaPlayerLayout.expandedSize.width * 2))
        XCTAssertEqual(image.pixelsHigh, Int(PersistentMediaPlayerLayout.expandedSize.height * 2))

        if let outputDirectory = ProcessInfo.processInfo.environment["MACMAXXING_MEDIA_BAR_PREVIEW_DIR"] {
            let directory = URL(fileURLWithPath: outputDirectory, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try pngData(image).write(
                to: directory.appendingPathComponent("persistent-media-expanded-no-queue.png"),
                options: .atomic
            )
        }
    }

    @MainActor
    func testPlayerRendersAtMinimumAndMaximumCustomizationSizes() throws {
        let snapshot = NowPlayingSnapshot(
            state: .playing,
            title: "Uzun medya başlığı taşmadan görünmeli",
            artist: "Sanatçı",
            appName: "Spotify",
            albumTitle: "Uzun albüm adı kırpılmadan güvenli biçimde kısalmalı",
            elapsedTime: 82,
            duration: 244,
            queueItems: [
                NowPlayingQueueItem(id: "1", title: "Sıradaki çok uzun parça başlığı", artist: "Uzun sanatçı adı", duration: 337),
                NowPlayingQueueItem(id: "2", title: "İkinci parça", artist: "Sanatçı", duration: 216),
                NowPlayingQueueItem(id: "3", title: "Üçüncü parça", artist: "Sanatçı", duration: 253)
            ]
        )

        for percentage in [
            AppSettings.topCapsuleSizePercentageRange.lowerBound,
            AppSettings.topCapsuleSizePercentageRange.upperBound
        ] {
            for isExpanded in [false, true] {
                let image = try render(
                    snapshot: snapshot,
                    isExpanded: isExpanded,
                    sizePercentage: percentage
                )
                let baseSize = isExpanded
                    ? PersistentMediaPlayerLayout.expandedSize
                    : PersistentMediaPlayerLayout.compactSize
                XCTAssertEqual(image.pixelsWide, Int(ceil(baseSize.width * CGFloat(percentage) / 100 * 2)))
                XCTAssertEqual(image.pixelsHigh, Int(ceil(baseSize.height * CGFloat(percentage) / 100 * 2)))

                if let outputDirectory = ProcessInfo.processInfo.environment["MACMAXXING_MEDIA_BAR_PREVIEW_DIR"] {
                    let directory = URL(fileURLWithPath: outputDirectory, isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let state = isExpanded ? "expanded" : "compact"
                    try pngData(image).write(
                        to: directory.appendingPathComponent("persistent-media-\(state)-\(percentage).png"),
                        options: .atomic
                    )
                }
            }
        }
    }

    @MainActor
    func testPlayerRendersAtMaximumWidthWithoutChangingHeight() throws {
        let snapshot = NowPlayingSnapshot(
            state: .playing,
            title: "Yatay genişlik kontrolü",
            artist: "MacMaxxing",
            appName: "Spotify",
            elapsedTime: 82,
            duration: 244,
            queueItems: [
                NowPlayingQueueItem(id: "1", title: "Sıradaki", artist: "Sanatçı", duration: 180)
            ]
        )
        let widthAdjustment = AppSettings.topCapsuleWidthAdjustmentRange.upperBound

        for isExpanded in [false, true] {
            let image = try render(
                snapshot: snapshot,
                isExpanded: isExpanded,
                widthAdjustment: widthAdjustment
            )
            let baseSize = isExpanded
                ? PersistentMediaPlayerLayout.expandedSize
                : PersistentMediaPlayerLayout.compactSize
            XCTAssertEqual(image.pixelsWide, Int((baseSize.width + CGFloat(widthAdjustment)) * 2))
            XCTAssertEqual(image.pixelsHigh, Int(baseSize.height * 2))

            if let outputDirectory = ProcessInfo.processInfo.environment["MACMAXXING_MEDIA_BAR_PREVIEW_DIR"] {
                let directory = URL(fileURLWithPath: outputDirectory, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let state = isExpanded ? "expanded" : "compact"
                try pngData(image).write(
                    to: directory.appendingPathComponent("persistent-media-\(state)-wide.png"),
                    options: .atomic
                )
            }
        }
    }

    @MainActor
    private func render(
        snapshot: NowPlayingSnapshot?,
        isExpanded: Bool,
        sizePercentage: Int = AppSettings.defaultTopCapsuleSizePercentage,
        widthAdjustment: Int = AppSettings.defaultTopCapsuleWidthAdjustment,
        mediaPlayerOpacity: Double = AppSettings.defaultMediaPlayerOpacity
    ) throws -> NSBitmapImageRep {
        let baseSize = isExpanded
            ? PersistentMediaPlayerLayout.expandedSize
            : PersistentMediaPlayerLayout.compactSize
        let scale = CGFloat(sizePercentage) / 100
        let size = NSSize(
            width: baseSize.width * scale + CGFloat(widthAdjustment),
            height: baseSize.height * scale
        )
        let view = AnyView(
            PersistentMediaPlayerView(
                snapshot: snapshot,
                isExpanded: isExpanded,
                reservesNotchSpace: true,
                sizePercentage: sizePercentage,
                widthAdjustment: widthAdjustment,
                mediaPlayerOpacity: mediaPlayerOpacity,
                onToggleExpanded: {},
                onTogglePlayback: {},
                onSeekBy: { _ in },
                onSeekTo: { _ in },
                onPrevious: {},
                onNext: {},
                onToggleShuffle: {},
                onToggleRepeat: {},
                onOpenDashboard: {}
            )
        )
        return try renderTestBitmap(view, size: size)
    }

    private func pngData(_ image: NSBitmapImageRep) throws -> Data {
        try XCTUnwrap(image.representation(using: .png, properties: [:]))
    }

    private func artworkData() throws -> Data {
        let image = NSImage(size: NSSize(width: 160, height: 90))
        image.lockFocus()
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: 160, height: 90).fill()
        NSColor.white.setFill()
        NSRect(x: 76, y: 0, width: 8, height: 90).fill()
        image.unlockFocus()
        return try XCTUnwrap(image.tiffRepresentation)
    }
}
