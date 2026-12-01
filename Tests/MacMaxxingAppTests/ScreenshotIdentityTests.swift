import CoreGraphics
import Darwin
import Foundation
import ImageIO
import MacMaxxingCore
@testable import MacMaxxingApp
import UniformTypeIdentifiers
import XCTest

final class ScreenshotIdentityTests: LocalizedTestCase {
    func testMarkedCaptureIsFoundAfterRenameWithoutARecognizableName() throws {
        let (root, defaults, suite) = try fixture()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("Unknown original.png")
        if let path = ProcessInfo.processInfo.environment["MACMAXXING_SYSTEM_CAPTURE_FIXTURE_PATH"] {
            try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: original)
            XCTAssertEqual(ScreenshotIdentity.marker(for: original), true, "Use a real system capture with its origin metadata")
        } else {
            try imageFile(at: original)
            try ScreenshotIdentity.setMarker(true, on: original)
        }
        let renamed = root.appendingPathComponent("Toplantı 日本語 01.png")
        try FileManager.default.moveItem(at: original, to: renamed)
        let snapshot = ScreenshotHistoryReader.read(defaults: defaults)
        XCTAssertEqual(snapshot.scanStatus, .ready)
        XCTAssertEqual(snapshot.items.map(\.name), [renamed.lastPathComponent])
        XCTAssertEqual(ScreenshotIdentity.marker(for: renamed), true)
    }

    func testLocalizedUnmarkedCaptureNamesAcrossAllSupportedLanguages() throws {
        let (root, defaults, suite) = try fixture()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let prefixes = ["Screen Shot", "Ekran Görüntüsü", "Bildschirmfoto", "Capture d’écran",
                        "Captura de Pantalla", "Screenshot", "Schermafbeelding", "Zrzut ekranu",
                        "Captura de Tela", "Снимок экрана", "Знімок екрана", "スクリーンショット",
                        "스크린샷", "截屏", "截圖", "لقطة شاشة"]
        var names: Set<String> = []
        for (index, prefix) in prefixes.enumerated() {
            let name = "\(prefix) 2026-10-01 12.\(index).00.png"
            let url = root.appendingPathComponent(name)
            try imageFile(at: url)
            XCTAssertNil(ScreenshotIdentity.marker(for: url))
            names.insert(name)
        }
        XCTAssertEqual(Set(ScreenshotHistoryReader.read(defaults: defaults).items.map(\.name)), names)
    }

    func testOrdinaryImagesMisleadingSubstringsAndExplicitFalseFlagStayExcluded() throws {
        let (root, defaults, suite) = try fixture()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        for name in ["Holiday.png", "my screenshot reference.png", "Screenshotting tutorial.png", "Bildschirmfotografie.png", "Photo screen shot background.png"] {
            try imageFile(at: root.appendingPathComponent(name))
        }
        let flaggedFalse = root.appendingPathComponent("Screenshot 2026-10-01.png")
        try imageFile(at: flaggedFalse)
        try ScreenshotIdentity.setMarker(false, on: flaggedFalse)
        XCTAssertEqual(ScreenshotIdentity.marker(for: flaggedFalse), false)
        XCTAssertTrue(ScreenshotHistoryReader.read(defaults: defaults).items.isEmpty)
    }

    func testNonImagesDirectoriesHiddenFilesAndSymlinksAreNotCaptureItemsEvenWithFlag() throws {
        let (root, defaults, suite) = try fixture()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let text = root.appendingPathComponent("Screenshot notes.txt")
        try Data("not an image".utf8).write(to: text)
        try ScreenshotIdentity.setMarker(true, on: text)
        let folder = root.appendingPathComponent("Screenshot folder.png")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try ScreenshotIdentity.setMarker(true, on: folder)
        let hidden = root.appendingPathComponent(".capture.png")
        try imageFile(at: hidden)
        try ScreenshotIdentity.setMarker(true, on: hidden)
        let symlink = root.appendingPathComponent("Screenshot linked.png")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: hidden)
        XCTAssertTrue(ScreenshotHistoryReader.read(defaults: defaults).items.isEmpty)
    }

    func testMalformedNonBooleanAndOversizedFlagsAreBoundedAndDoNotCreateCaptures() throws {
        let (root, defaults, suite) = try fixture()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let values: [Data] = [Data("broken".utf8), Data(repeating: 0, count: ScreenshotIdentity.maximumMarkerBytes + 1)]
            + (try ["true", [true], ["flag": true], 2].map {
                try PropertyListSerialization.data(fromPropertyList: $0, format: .binary, options: 0)
            })
        for (index, bytes) in values.enumerated() {
            let url = root.appendingPathComponent("Unrelated \(index).png")
            try imageFile(at: url)
            try setAttribute(bytes, on: url)
            XCTAssertNil(ScreenshotIdentity.marker(for: url))
        }
        XCTAssertTrue(ScreenshotHistoryReader.read(defaults: defaults).items.isEmpty)
    }

    func testXMLAndIntegerFlagsAreAcceptedAndIdentitySurvivesAnnotationOverwriteAndCopyInFourFormats() throws {
        let (root, defaults, suite) = try fixture()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        for (index, type) in [UTType.png, .jpeg, .heic, .tiff].enumerated() {
            let url = root.appendingPathComponent("Renamed \(index).\(type.preferredFilenameExtension!)")
            try imageFile(at: url, type: type)
            let marker = try PropertyListSerialization.data(fromPropertyList: index.isMultiple(of: 2) ? NSNumber(value: 1) : NSNumber(value: true),
                                                            format: index.isMultiple(of: 2) ? .xml : .binary, options: 0)
            try setAttribute(marker, on: url)
            let loaded = try ScreenshotImageLoader.read(url)
            let strokes = [ScreenshotAnnotationStroke(points: [.init(x: 0.1, y: 0.5), .init(x: 0.8, y: 0.5)], color: .blue, widthFraction: 0.05)]
            let saved = try ScreenshotAnnotationService.perform(.init(image: loaded, sourceURL: url, strokes: strokes, overwrite: true))
            XCTAssertEqual(ScreenshotIdentity.marker(for: saved.url), true)
            XCTAssertEqual(CGImageSourceGetType(try XCTUnwrap(CGImageSourceCreateWithURL(saved.url as CFURL, nil))) as String?, type.identifier)
            let copy = try ScreenshotAnnotationService.perform(.init(image: saved.image, sourceURL: saved.url, strokes: strokes, overwrite: false))
            XCTAssertEqual(ScreenshotIdentity.marker(for: copy.url), true)
            XCTAssertEqual(CGImageSourceGetType(try XCTUnwrap(CGImageSourceCreateWithURL(copy.url as CFURL, nil))) as String?, UTType.png.identifier)
        }
        let scan = ScreenshotHistoryReader.read(defaults: defaults)
        XCTAssertEqual(scan.items.count, 8, "All original and copy names lack a screenshot prefix")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".MacMaxxing-annotation") }, [])
    }

    func testMarkerFailureCannotReplaceOriginalAndOverwriteRetainsPermissions() throws {
        let (root, defaults, suite) = try fixture()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Renamed.png")
        try imageFile(at: url)
        try ScreenshotIdentity.setMarker(true, on: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: url.path)
        let original = try Data(contentsOf: url)
        XCTAssertThrowsError(try ScreenshotAnnotationService.writeAtomically(Data("new".utf8), to: url, overwrite: true, marker: true,
                                                                            mark: { _, _ in throw POSIXError(.EACCES) }))
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertEqual(ScreenshotIdentity.marker(for: url), true)
        let updated = original + Data([0])
        try ScreenshotAnnotationService.writeAtomically(updated, to: url, overwrite: true, marker: true)
        XCTAssertEqual(try Data(contentsOf: url), updated)
        XCTAssertEqual(ScreenshotIdentity.marker(for: url), true)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o640)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [url.lastPathComponent])
    }

    func testCancellationAfterStagingMarkerPreservesOriginalForOverwriteAndCopy() async throws {
        let (root, defaults, suite) = try fixture()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Renamed.png")
        try imageFile(at: url)
        try ScreenshotIdentity.setMarker(true, on: url)
        let original = try Data(contentsOf: url)
        for overwrite in [true, false] {
            let target = overwrite ? url : root.appendingPathComponent("Copy.png")
            let task = Task.detached {
                try ScreenshotAnnotationService.writeAtomically(Data("new".utf8), to: target,
                    overwrite: overwrite, marker: true, mark: { marker, staged in
                        try ScreenshotIdentity.setMarker(marker, on: staged)
                        withUnsafeCurrentTask { $0?.cancel() }
                    })
            }
            do { try await task.value; XCTFail("Cancelled staged write must not commit") }
            catch { XCTAssertTrue(error is CancellationError) }
            XCTAssertEqual(try Data(contentsOf: url), original)
            XCTAssertEqual(ScreenshotIdentity.marker(for: url), true)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [url.lastPathComponent])
        }
    }

    func testMarkedRenamedHEICOverwriteAndCopyRemainDiscoverableOnProjectVolume() throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let root = project.appendingPathComponent(".build/screenshot-identity-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let suite = "MacMaxxingTests.identity.volume.\(UUID())"
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        defaults.set(root.path, forKey: "location")
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Toplantı.heic")
        try imageFile(at: url, type: .heic)
        try ScreenshotIdentity.setMarker(true, on: url)
        let strokes = [ScreenshotAnnotationStroke(points: [.init(x: 0.2, y: 0.3)], color: .red, widthFraction: 0.05)]
        let saved = try ScreenshotAnnotationService.perform(.init(image: ScreenshotImageLoader.read(url), sourceURL: url, strokes: strokes, overwrite: true))
        let copy = try ScreenshotAnnotationService.perform(.init(image: saved.image, sourceURL: url, strokes: strokes, overwrite: false))
        XCTAssertEqual(ScreenshotIdentity.marker(for: saved.url), true)
        XCTAssertEqual(ScreenshotIdentity.marker(for: copy.url), true)
        XCTAssertEqual(CGImageSourceGetType(try XCTUnwrap(CGImageSourceCreateWithURL(saved.url as CFURL, nil))) as String?, UTType.heic.identifier)
        XCTAssertEqual(CGImageSourceGetType(try XCTUnwrap(CGImageSourceCreateWithURL(copy.url as CFURL, nil))) as String?, UTType.png.identifier)
        XCTAssertEqual(Set(ScreenshotHistoryReader.read(defaults: defaults).items.map(\.path)), Set([saved.url.path, copy.url.path]))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).count, 2)
    }

    func testNameFallbackHandlesUnicodeNormalizationAndRespectsWordBoundaries() {
        for name in ["Capture d’e\u{301}cran 2026.png", "SCHERM\u{00AD}AFBEELDING_2026.png", "Ekran Go\u{308}ru\u{308}ntu\u{308}su\u{308} 2026.png", "Screenshot-2026.png", "屏幕快照2026.png"] {
            XCTAssertTrue(ScreenshotIdentity.hasScreenshotName(name), name)
        }
        for name in ["Screenshotter.png", "a Screenshot.png", "Bildschirmfotografie.png", "capture d'ecranography.png"] {
            XCTAssertFalse(ScreenshotIdentity.hasScreenshotName(name), name)
        }
    }

    private func fixture() throws -> (URL, UserDefaults, String) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ScreenshotIdentity-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let suite = "MacMaxxingTests.identity.\(UUID())"
        let defaults = InMemoryTestDefaults(suiteName: suite)!
        defaults.set(root.path, forKey: "location")
        return (root, defaults, suite)
    }
    private func imageFile(at url: URL, type: UTType = .png) throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 0.75, alpha: 1)); context.fill(.init(x: 0, y: 0, width: 64, height: 40))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
    private func setAttribute(_ bytes: Data, on url: URL) throws {
        let result = bytes.withUnsafeBytes { buffer in
            url.path.withCString { path in
                ScreenshotIdentity.markerAttribute.withCString { key in setxattr(path, key, buffer.baseAddress, bytes.count, 0, XATTR_NOFOLLOW) }
            }
        }
        guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
