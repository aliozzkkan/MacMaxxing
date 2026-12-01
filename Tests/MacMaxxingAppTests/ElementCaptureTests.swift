import AppKit
import MacMaxxingCore
import SwiftUI
import XCTest
@testable import MacMaxxingApp

// MARK: - Fakes

private final class FakeTree { var nodes: [String: FakeNode] = [:] }

private struct FakeNode: AccessibilityElementNode {
    var name: String
    var frame: CGRect?
    var role: String?
    var parent: String?
    let tree: FakeTree

    func parentNode() -> FakeNode? { parent.flatMap { tree.nodes[$0] } }
}

private final class FakeCaptureEngine: ElementCaptureEngine, @unchecked Sendable {
    var displayCalls: [CaptureDisplay] = []
    var windowCalls: [(PickedWindow, Bool)] = []
    let displaySize: CGSize

    init(displaySize: CGSize) { self.displaySize = displaySize }

    private func image(_ size: CGSize) -> CGImage {
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        return context.makeImage()!
    }

    func captureDisplay(_ display: CaptureDisplay) async throws -> CGImage {
        displayCalls.append(display)
        return image(displaySize)
    }

    func captureWindow(_ window: PickedWindow, includeShadow: Bool) async throws -> CGImage {
        windowCalls.append((window, includeShadow))
        return image(CGSize(width: 60, height: 40))
    }
}

private func windowEntry(id: Int, pid: Int, layer: Int = 0, alpha: Double = 1,
                         x: Double, y: Double, w: Double, h: Double, owner: String = "App", title: String = "") -> [String: Any] {
    ["kCGWindowNumber": id, "kCGWindowOwnerPID": pid, "kCGWindowLayer": layer, "kCGWindowAlpha": alpha,
     "kCGWindowBounds": ["X": x, "Y": y, "Width": w, "Height": h], "kCGWindowOwnerName": owner, "kCGWindowName": title]
}

// MARK: - Geometry

final class ElementCaptureGeometryTests: LocalizedTestCase {
    private let primary1x = CaptureDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 1)
    private let primary2x = CaptureDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)
    // A secondary display to the left of the primary one (negative X in global space).
    private let left2x = CaptureDisplay(id: 2, frame: CGRect(x: -1920, y: -100, width: 1920, height: 1080), scale: 2)
    // A secondary display above the primary one (negative Y in CG space).
    private let above1x = CaptureDisplay(id: 3, frame: CGRect(x: 100, y: -1080, width: 1920, height: 1080), scale: 1)

    func testPixelRectOnSingleDisplayAtOneAndTwoTimes() {
        let rect = CGRect(x: 100, y: 50, width: 300, height: 200)
        XCTAssertEqual(CaptureGeometry.pixelRect(forGlobal: rect, on: primary1x), rect)
        XCTAssertEqual(CaptureGeometry.pixelRect(forGlobal: rect, on: primary2x), CGRect(x: 200, y: 100, width: 600, height: 400))
    }

    func testPixelRectOnSecondaryDisplayLeftUsesLocalOffsets() {
        let rect = CGRect(x: -1000, y: 20, width: 400, height: 300)
        XCTAssertEqual(CaptureGeometry.pixelRect(forGlobal: rect, on: left2x),
                       CGRect(x: 1840, y: 240, width: 800, height: 600))
        XCTAssertNil(CaptureGeometry.pixelRect(forGlobal: rect, on: primary2x))
    }

    func testPixelRectOnDisplayAboveAndClipping() {
        let rect = CGRect(x: 200, y: -500, width: 100, height: 50)
        XCTAssertEqual(CaptureGeometry.pixelRect(forGlobal: rect, on: above1x), CGRect(x: 100, y: 580, width: 100, height: 50))
        // A rectangle sticking out of the display is clipped to it.
        let sticking = CGRect(x: -50, y: 800, width: 200, height: 300)
        XCTAssertEqual(CaptureGeometry.pixelRect(forGlobal: sticking, on: primary1x), CGRect(x: 0, y: 800, width: 150, height: 100))
    }

    func testPixelRectRoundsOutwardToWholePixels() {
        let rect = CGRect(x: 10.3, y: 10.3, width: 10.4, height: 10.4)
        let result = CaptureGeometry.pixelRect(forGlobal: rect, on: primary2x)
        XCTAssertEqual(result, CGRect(x: 20, y: 20, width: 22, height: 22))
    }

    func testBestDisplayPicksTheOneWithMostOverlap() {
        let displays = [primary2x, left2x]
        let mostlyLeft = CGRect(x: -300, y: 100, width: 400, height: 100)
        XCTAssertEqual(CaptureGeometry.display(bestFor: mostlyLeft, in: displays)?.id, 2)
        XCTAssertEqual(CaptureGeometry.display(containing: CGPoint(x: 5, y: 5), in: displays)?.id, 1)
        XCTAssertNil(CaptureGeometry.display(bestFor: CGRect(x: 5000, y: 5000, width: 10, height: 10), in: displays))
    }

    func testFlipBetweenAppKitAndCGIsSelfInverse() {
        let rect = CGRect(x: 10, y: 20, width: 100, height: 40)
        let flipped = CaptureGeometry.flip(rect, primaryHeight: 900)
        XCTAssertEqual(flipped, CGRect(x: 10, y: 840, width: 100, height: 40))
        XCTAssertEqual(CaptureGeometry.flip(flipped, primaryHeight: 900), rect)
        XCTAssertEqual(CaptureGeometry.flip(CGPoint(x: 3, y: 4), primaryHeight: 900), CGPoint(x: 3, y: 896))
    }

    func testCropScalesWhenCaptureSizeDiffersFromExpected() throws {
        let engine = FakeCaptureEngine(displaySize: CGSize(width: 400, height: 200))
        let image = engine.captureSync()
        let cropped = try ElementCapturePipeline.crop(image, pixelRect: CGRect(x: 20, y: 10, width: 100, height: 50),
                                                       expectedSize: CGSize(width: 200, height: 100))
        XCTAssertEqual(cropped.width, 200)
        XCTAssertEqual(cropped.height, 100)
        XCTAssertThrowsError(try ElementCapturePipeline.crop(image, pixelRect: CGRect(x: 500, y: 500, width: 10, height: 10),
                                                              expectedSize: CGSize(width: 200, height: 100)))
    }
}

private extension FakeCaptureEngine {
    func captureSync() -> CGImage {
        let context = CGContext(data: nil, width: Int(displaySize.width), height: Int(displaySize.height), bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(origin: .zero, size: displaySize))
        return context.makeImage()!
    }
}

// MARK: - Element chain

final class ElementCaptureSelectionTests: LocalizedTestCase {
    private func leaf() -> FakeNode {
        let tree = FakeTree()
        let definitions: [(String, CGRect?, String?, String?)] = [
            ("label", CGRect(x: 110, y: 110, width: 40, height: 20), "AXStaticText", "button"),
            ("button", CGRect(x: 100, y: 100, width: 80, height: 30), "AXButton", "sameAsButton"),
            ("sameAsButton", CGRect(x: 100, y: 100, width: 80, height: 30), "AXGroup", "frameless"),
            ("frameless", nil, "AXGroup", "window"),
            ("window", CGRect(x: 50, y: 50, width: 600, height: 400), "AXWindow", "app"),
            ("app", nil, "AXApplication", nil)
        ]
        for (name, frame, role, parent) in definitions {
            tree.nodes[name] = FakeNode(name: name, frame: frame, role: role, parent: parent, tree: tree)
        }
        return tree.nodes["label"]!
    }

    func testUpSkipsFramelessAndSameFrameAncestors() {
        var selection = ElementSelection(leaf: leaf())
        XCTAssertEqual(selection.current.name, "label")
        XCTAssertTrue(selection.up())
        XCTAssertEqual(selection.current.name, "button")
        XCTAssertTrue(selection.up())
        XCTAssertEqual(selection.current.name, "window")
        XCTAssertFalse(selection.up(), "The application has no frame, so the chain ends at the window")
        XCTAssertEqual(selection.current.name, "window")
    }

    func testDownReturnsTowardTheLeafAndStopsThere() {
        var selection = ElementSelection(leaf: leaf())
        selection.up(); selection.up()
        XCTAssertTrue(selection.down())
        XCTAssertEqual(selection.current.name, "button")
        XCTAssertTrue(selection.down())
        XCTAssertEqual(selection.current.name, "label")
        XCTAssertFalse(selection.down())
        XCTAssertFalse(selection.canGoDown)
        XCTAssertTrue(selection.canGoUp)
    }

    func testClimbingAgainAfterGoingDownReusesTheChain() {
        var selection = ElementSelection(leaf: leaf())
        selection.up(); selection.up(); selection.down()
        XCTAssertTrue(selection.up())
        XCTAssertEqual(selection.current.name, "window")
    }
}

// MARK: - Windows, area, naming, state

final class ElementCaptureInputTests: LocalizedTestCase {
    func testWindowPickerSkipsOwnWindowsOverlaysAndDesktopLayers() {
        let list: [[String: Any]] = [
            windowEntry(id: 1, pid: 99, x: 0, y: 0, w: 2000, h: 1200, owner: "MacMaxxing"),            // our overlay
            windowEntry(id: 2, pid: 50, layer: 25, x: 0, y: 0, w: 2000, h: 30, owner: "Menu"),           // layer != 0
            windowEntry(id: 3, pid: 50, alpha: 0, x: 0, y: 0, w: 2000, h: 1200),                         // invisible
            windowEntry(id: 4, pid: 60, x: 100, y: 100, w: 500, h: 400, owner: "Safari", title: "Docs"),
            windowEntry(id: 5, pid: 70, x: 0, y: 0, w: 2000, h: 1200, owner: "Finder")                   // behind
        ]
        let picked = WindowPicker.window(at: CGPoint(x: 200, y: 200), in: list, ownPID: 99)
        XCTAssertEqual(picked?.id, 4)
        XCTAssertEqual(picked?.ownerName, "Safari")
        XCTAssertEqual(picked?.title, "Docs")
        XCTAssertEqual(picked?.frame, CGRect(x: 100, y: 100, width: 500, height: 400))
        // Outside the front window the one behind is picked.
        XCTAssertEqual(WindowPicker.window(at: CGPoint(x: 1000, y: 800), in: list, ownPID: 99)?.id, 5)
        XCTAssertNil(WindowPicker.window(at: CGPoint(x: 3000, y: 800), in: list, ownPID: 99))
    }

    func testWindowPickerIgnoresTinyAndMalformedEntries() {
        let list: [[String: Any]] = [
            windowEntry(id: 1, pid: 1, x: 0, y: 0, w: 2, h: 2),
            ["kCGWindowNumber": 2],
            windowEntry(id: 3, pid: 1, x: 0, y: 0, w: 100, h: 100)
        ]
        XCTAssertEqual(WindowPicker.window(at: CGPoint(x: 1, y: 1), in: list, ownPID: 0)?.id, 3)
    }

    func testAreaDragNormalisesAnyDirection() {
        var area = ElementCaptureAreaSelection(start: CGPoint(x: 200, y: 200))
        area.update(to: CGPoint(x: 120, y: 260), shift: false, space: false)
        XCTAssertEqual(area.rect, CGRect(x: 120, y: 200, width: 80, height: 60))
        XCTAssertFalse(area.isDegenerate)
    }

    func testAreaDragWithShiftIsSquareInTheDraggedDirection() {
        var area = ElementCaptureAreaSelection(start: CGPoint(x: 100, y: 100))
        area.update(to: CGPoint(x: 40, y: 130), shift: true, space: false)
        XCTAssertEqual(area.rect, CGRect(x: 40, y: 100, width: 60, height: 60))
        area.update(to: CGPoint(x: 140, y: 110), shift: true, space: false)
        XCTAssertEqual(area.rect, CGRect(x: 100, y: 100, width: 40, height: 40))
        // Releasing Shift restores the free rectangle.
        area.update(to: CGPoint(x: 140, y: 110), shift: false, space: false)
        XCTAssertEqual(area.rect, CGRect(x: 100, y: 100, width: 40, height: 10))
    }

    func testAreaDragWithSpaceMovesWithoutResizing() {
        var area = ElementCaptureAreaSelection(start: CGPoint(x: 100, y: 100))
        area.update(to: CGPoint(x: 160, y: 140), shift: false, space: false)
        area.update(to: CGPoint(x: 200, y: 150), shift: false, space: true)
        XCTAssertEqual(area.rect, CGRect(x: 140, y: 110, width: 60, height: 40))
        area.update(to: CGPoint(x: 210, y: 150), shift: false, space: false)
        XCTAssertEqual(area.rect, CGRect(x: 140, y: 110, width: 70, height: 40))
    }

    func testTinyAreaIsDegenerate() {
        var area = ElementCaptureAreaSelection(start: CGPoint(x: 10, y: 10))
        area.update(to: CGPoint(x: 11, y: 12), shift: false, space: false)
        XCTAssertTrue(area.isDegenerate)
    }

    func testFileNameFormat() throws {
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        var components = DateComponents()
        components.year = 2026; components.month = 11; components.day = 5
        components.hour = 9; components.minute = 4; components.second = 7
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let date = try XCTUnwrap(calendar.date(from: components))
        XCTAssertEqual(CaptureFileNaming.fileName(for: date, timeZone: utc), "Yakalama 2026-11-05 09.04.07.png")
    }

    func testCollisionAddsCounterAndNeverReusesAName() throws {
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let date = Date(timeIntervalSince1970: 1_793_000_000)
        let directory = URL(fileURLWithPath: "/tmp/captures", isDirectory: true)
        let first = CaptureFileNaming.uniqueURL(in: directory, date: date, timeZone: utc, exists: { _ in false })
        var taken: Set<URL> = [first]
        let second = CaptureFileNaming.uniqueURL(in: directory, date: date, timeZone: utc, exists: { taken.contains($0) })
        taken.insert(second)
        let third = CaptureFileNaming.uniqueURL(in: directory, date: date, timeZone: utc, exists: { taken.contains($0) })
        XCTAssertTrue(second.lastPathComponent.hasSuffix(" 2.png"))
        XCTAssertTrue(third.lastPathComponent.hasSuffix(" 3.png"))
        XCTAssertEqual(Set([first, second, third]).count, 3)
    }

    func testModeKeys() {
        XCTAssertEqual(ElementCaptureMode.mode(forKey: "E"), .element)
        XCTAssertEqual(ElementCaptureMode.mode(forKey: "w"), .window)
        XCTAssertEqual(ElementCaptureMode.mode(forKey: "a"), .area)
        XCTAssertEqual(ElementCaptureMode.mode(forKey: "s"), .display)
        XCTAssertNil(ElementCaptureMode.mode(forKey: "x"))
    }

    func testStateMachineSwitchingCancellingAndCommitting() {
        var machine = CaptureStateMachine(mode: .element)
        XCTAssertEqual(machine.send(key: .up), .selectParent)
        XCTAssertEqual(machine.send(key: .down), .selectChild)
        XCTAssertEqual(machine.send(key: .character("w")), .modeChanged(.window))
        XCTAssertEqual(machine.send(key: .up), .none, "Arrow keys only matter in Element mode")
        XCTAssertEqual(machine.send(key: .character("w")), .none, "Same mode is not a change")
        XCTAssertEqual(machine.send(key: .character("z")), .none)
        XCTAssertEqual(machine.click(), .commit)
        XCTAssertFalse(machine.isActive)
        XCTAssertEqual(machine.send(key: .escape), .none, "A finished session ignores input")

        var cancelled = CaptureStateMachine(mode: .display)
        XCTAssertEqual(cancelled.send(key: .escape), .cancel)
        XCTAssertEqual(cancelled.phase, .cancelled)
        XCTAssertEqual(cancelled.click(), .none)
    }

    func testAreaModeNeedsADragBeforeItCommitsAndModeSwitchAbandonsIt() {
        var machine = CaptureStateMachine(mode: .area)
        XCTAssertEqual(machine.click(), .none, "A click without a drag does nothing in Area mode")
        machine.beginDrag()
        XCTAssertTrue(machine.isDragging)
        XCTAssertEqual(machine.send(key: .character("s")), .modeChanged(.display))
        XCTAssertFalse(machine.isDragging)
        var again = CaptureStateMachine(mode: .area)
        again.beginDrag()
        XCTAssertEqual(again.click(), .commit)
    }

    func testRoleNames() {
        XCTAssertEqual(ElementRoleNames.title(for: "AXButton"), "Düğme")
        XCTAssertEqual(ElementRoleNames.title(for: "AXSplitter"), "Splitter")
        XCTAssertEqual(ElementRoleNames.title(for: nil), "Öğe")
        XCTAssertEqual(ElementRoleNames.sizeText(CGSize(width: 120.4, height: 31.6)), "120 × 32")
    }
}

// MARK: - Pipeline

@MainActor
final class ElementCapturePipelineTests: LocalizedTestCase {
    nonisolated(unsafe) private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ElementCapturePipelineTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private let display = CaptureDisplay(id: 7, frame: CGRect(x: 0, y: 0, width: 100, height: 50), scale: 2)

    private func pipeline(engine: FakeCaptureEngine, access: Bool = true,
                          copied: @escaping (Data) -> Void = { _ in },
                          opened: @escaping (URL, CGImage) -> Void = { _, _ in }) -> ElementCapturePipeline {
        ElementCapturePipeline(engine: engine, displays: { [display] in [display] }, directory: { [directory] in directory! },
                               now: { Date(timeIntervalSince1970: 1_793_000_000) },
                               ensureScreenAccess: { access }, copyPNG: copied, openMarkup: opened)
    }

    func testRectCaptureCropsSavesCopiesAndOpensMarkup() async throws {
        let engine = FakeCaptureEngine(displaySize: CGSize(width: 200, height: 100))
        var copiedBytes = 0
        var openedSize: CGSize?
        let subject = pipeline(engine: engine, copied: { copiedBytes = $0.count },
                               opened: { _, image in openedSize = CGSize(width: image.width, height: image.height) })
        let url = try await subject.run(.rect(CGRect(x: 10, y: 10, width: 20, height: 10)),
                                        options: ElementCaptureOptions())
        XCTAssertEqual(engine.displayCalls.map(\.id), [7])
        XCTAssertEqual(openedSize, CGSize(width: 40, height: 20))
        XCTAssertGreaterThan(copiedBytes, 0)
        XCTAssertTrue(url.lastPathComponent.hasPrefix("Yakalama "))
        XCTAssertEqual(url.pathExtension, "png")
        let saved = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: url)))
        XCTAssertEqual(saved.pixelsWide, 40)
        XCTAssertEqual(saved.pixelsHigh, 20)
        // Marked like a system screenshot so the history and shelf pick it up.
        XCTAssertEqual(ScreenshotIdentity.marker(for: url), true)
    }

    func testOptionsDisableClipboardAndMarkup() async throws {
        let engine = FakeCaptureEngine(displaySize: CGSize(width: 200, height: 100))
        let subject = pipeline(engine: engine, copied: { _ in XCTFail("Clipboard disabled") },
                               opened: { _, _ in XCTFail("Markup disabled") })
        var options = ElementCaptureOptions()
        options.copyToClipboard = false
        options.openMarkup = false
        _ = try await subject.run(.display(display), options: options)
    }

    func testTwoCapturesInTheSameSecondGetDistinctFiles() async throws {
        let engine = FakeCaptureEngine(displaySize: CGSize(width: 200, height: 100))
        let subject = pipeline(engine: engine)
        var options = ElementCaptureOptions()
        options.openMarkup = false
        let first = try await subject.run(.display(display), options: options)
        let second = try await subject.run(.display(display), options: options)
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(second.lastPathComponent.hasSuffix(" 2.png"))
    }

    func testWindowCapturePassesShadowOption() async throws {
        let engine = FakeCaptureEngine(displaySize: CGSize(width: 200, height: 100))
        let subject = pipeline(engine: engine)
        let window = PickedWindow(id: 9, frame: CGRect(x: 0, y: 0, width: 30, height: 20), ownerPID: 1, ownerName: "A", title: "")
        var options = ElementCaptureOptions()
        options.openMarkup = false
        options.includeWindowShadow = true
        _ = try await subject.run(.window(window), options: options)
        XCTAssertEqual(engine.windowCalls.first?.0.id, 9)
        XCTAssertEqual(engine.windowCalls.first?.1, true)
    }

    func testDeniedScreenAccessStopsBeforeAnyPixelsAreRead() async throws {
        let engine = FakeCaptureEngine(displaySize: CGSize(width: 200, height: 100))
        let subject = pipeline(engine: engine, access: false)
        do {
            _ = try await subject.run(.display(display), options: ElementCaptureOptions())
            XCTFail("Expected a permission error")
        } catch {
            XCTAssertEqual(error as? ElementCaptureError, .permissionDenied)
        }
        XCTAssertTrue(engine.displayCalls.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testRectOutsideEveryDisplayFails() async throws {
        let engine = FakeCaptureEngine(displaySize: CGSize(width: 200, height: 100))
        let subject = pipeline(engine: engine)
        do {
            _ = try await subject.run(.rect(CGRect(x: 900, y: 900, width: 10, height: 10)), options: ElementCaptureOptions())
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? ElementCaptureError, .noDisplay)
        }
    }
}

// MARK: - Feature wiring and rendering

@MainActor
final class ElementCaptureFeatureTests: LocalizedTestCase {
    nonisolated(unsafe) private var defaults: InMemoryTestDefaults!

    override func setUp() {
        super.setUp()
        defaults = InMemoryTestDefaults()
    }

    func testFeatureIsRegisteredOnceAndAsksForNothingUpFront() {
        let all = FeatureRegistry.makeAll().filter { $0.id == "element-capture" }
        XCTAssertEqual(all.count, 1)
        let feature = all[0]
        XCTAssertEqual(feature.category, .screen)
        XCTAssertTrue(feature.defaultEnabled)
        XCTAssertTrue(feature.requirements.isEmpty)
        XCTAssertEqual(feature.title, "Öğe yakalama")
    }

    func testPaletteHasOneCommandPerMode() {
        let feature = ElementCaptureFeature()
        let ids = feature.paletteCommands().map(\.id)
        XCTAssertEqual(ids, ["element-capture.element", "element-capture.window",
                             "element-capture.area", "element-capture.display",
                             "element-capture.area-5s", "element-capture.area-10s",
                             "element-capture.window-5s", "element-capture.window-10s",
                             "element-capture.close-pins"])
    }

    func testStartDoesNotRegisterAHotkeyByDefault() {
        let feature = ElementCaptureFeature()
        let context = FeatureContext.testing(defaults: defaults)
        feature.start(context: context)
        XCTAssertNil(context.hotkeys.hotkey(for: ElementCaptureFeature.hotkeyID))
        feature.stop()
    }

    func testSettingsDefaultsAndPersistence() {
        let store = FeatureDefaults(featureID: "element-capture", defaults: defaults)
        let model = ElementCaptureSettingsModel(store: store)
        XCTAssertTrue(model.copyToClipboard)
        XCTAssertTrue(model.openMarkup)
        XCTAssertFalse(model.includeWindowShadow)
        XCTAssertNil(model.hotkey)
        XCTAssertEqual(model.lastMode, .element)
        model.setCopyToClipboard(false)
        model.setOpenMarkup(false)
        model.setIncludeWindowShadow(true)
        model.lastMode = .area
        let reloaded = ElementCaptureSettingsModel(store: store)
        XCTAssertFalse(reloaded.copyToClipboard)
        XCTAssertFalse(reloaded.openMarkup)
        XCTAssertTrue(reloaded.includeWindowShadow)
        XCTAssertEqual(reloaded.lastMode, .area)
    }

    func testModeBarFitsWithoutClippingInEveryMode() throws {
        for mode in ElementCaptureMode.allCases {
            let model = ElementCaptureOverlayModel(mode: mode, includeWindowShadow: true, accessibilityGranted: true)
            let bar = ElementCaptureModeBar(model: model, onSelect: { _ in }, onShadowChange: { _ in }, onCancel: {})
            let host = NSHostingView(rootView: bar)
            XCTAssertLessThanOrEqual(host.fittingSize.width, 640, "Bar too wide in \(mode)")
            XCTAssertLessThanOrEqual(host.fittingSize.height, 56)
            let container = NSSize(width: 800, height: 90)
            let rendered = try renderTestBitmap(AnyView(bar.frame(width: container.width, height: container.height)),
                                                size: container, scale: 2)
            XCTAssertTrue(hasInk(rendered), "Mode bar rendered nothing in \(mode)")
            XCTAssertTrue(edgesAreClear(rendered, margin: 6), "Mode bar touches the edge in \(mode)")
        }
    }

    func testAccessibilityCardFitsWithoutClipping() throws {
        let card = ElementCaptureAccessibilityCard(onGrant: {}, onUseWindow: {})
        let host = NSHostingView(rootView: card)
        let size = host.fittingSize
        XCTAssertLessThanOrEqual(size.width, 420)
        let container = NSSize(width: size.width + 40, height: size.height + 40)
        let rendered = try renderTestBitmap(AnyView(card.frame(width: container.width, height: container.height)),
                                            size: container, scale: 2)
        XCTAssertTrue(hasInk(rendered))
        XCTAssertTrue(edgesAreClear(rendered, margin: 6))
    }
}

func hasInk(_ rep: NSBitmapImageRep) -> Bool {
    for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
        for y in stride(from: 0, to: rep.pixelsHigh, by: 2) where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 {
            return true
        }
    }
    return false
}

/// True when the outermost `margin` points on every side are fully transparent.
func edgesAreClear(_ rep: NSBitmapImageRep, margin: Int) -> Bool {
    let scale = max(1, rep.pixelsWide / max(1, Int(rep.size.width)))
    let m = margin * scale
    for x in 0..<rep.pixelsWide {
        for y in 0..<rep.pixelsHigh where x < m || y < m || x >= rep.pixelsWide - m || y >= rep.pixelsHigh - m {
            if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.02 { return false }
        }
    }
    return true
}
