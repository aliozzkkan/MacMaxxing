import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

@MainActor
private final class FakeRecordingEngine: ScreenRecordingEngine {
    var onUnexpectedStop: (@MainActor (Error?) -> Void)?
    var startError: Error?
    var writesFile = true
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private(set) var lastRequest: ScreenRecordingRequest?

    func start(_ request: ScreenRecordingRequest) async throws {
        startCount += 1
        lastRequest = request
        if let startError { throw startError }
        if writesFile { try Data("movie".utf8).write(to: request.outputURL) }
    }

    func stop() async throws { stopCount += 1 }
}

@MainActor
private final class FakeSelector: ScreenRecordingTargetSelecting {
    var result: ResolvedRecordingTarget? = .display(id: 1)
    var suspends = false
    private var waiter: CheckedContinuation<ResolvedRecordingTarget?, Never>?
    private(set) var requested: [ScreenRecordingTarget] = []

    func resolve(_ target: ScreenRecordingTarget) async throws -> ResolvedRecordingTarget? {
        requested.append(target)
        if suspends { return await withCheckedContinuation { waiter = $0 } }
        return result
    }

    func cancelSelection() {
        waiter?.resume(returning: nil)
        waiter = nil
    }

    func scale(for target: ResolvedRecordingTarget) -> CGFloat { 2 }
}

@MainActor
final class ScreenRecorderTests: LocalizedTestCase {
    private var directory: URL!
    private var engine: FakeRecordingEngine!
    private var selector: FakeSelector!
    private var center: LiveActivityCenter!
    private var sleeps: [TimeInterval] = []
    private var permissionDenied = 0
    private var failures: [String] = []

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ScreenRecorderTests-\(UUID().uuidString)")
        engine = FakeRecordingEngine()
        selector = FakeSelector()
        center = LiveActivityCenter()
        sleeps = []
        permissionDenied = 0
        failures = []
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        try await super.tearDown()
    }

    private func makeService(granted: Bool = true) -> ScreenRecorderService {
        let service = ScreenRecorderService(
            engine: engine, selector: selector, liveActivities: center,
            permissionGranted: { granted }, sleep: { [unowned self] in self.sleeps.append($0) },
            now: { Date(timeIntervalSince1970: 1_800_000_000) })
        service.outputDirectory = directory
        service.onPermissionDenied = { [unowned self] in self.permissionDenied += 1 }
        service.onFailure = { [unowned self] in self.failures.append($0) }
        return service
    }

    private var noCountdown: ScreenRecordingOptions {
        var options = ScreenRecordingOptions()
        options.countdown = false
        return options
    }

    // MARK: State machine

    func testStartStopFinishesWithFile() async {
        let service = makeService()
        var delivered: URL?
        service.onFinished = { delivered = $0 }
        XCTAssertEqual(service.state, .idle)
        await service.start(.display(nil), options: noCountdown).value
        XCTAssertTrue(service.isRecording)
        XCTAssertEqual(engine.startCount, 1)
        await service.stopAndWait()
        guard case .finished(let url) = service.state else { return XCTFail("finished bekleniyordu: \(service.state)") }
        XCTAssertEqual(url, delivered)
        XCTAssertEqual(service.lastFile, url)
        XCTAssertEqual(engine.stopCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(url.pathExtension, "mov")
    }

    func testSecondStartWhileBusyIsIgnored() async {
        let service = makeService()
        await service.start(.display(nil), options: noCountdown).value
        await service.start(.display(nil), options: noCountdown).value
        XCTAssertEqual(engine.startCount, 1)
        await service.stopAndWait()
    }

    func testEngineFailureMovesToFailed() async {
        engine.startError = ScreenRecordingError(message: "boom")
        let service = makeService()
        await service.start(.display(nil), options: noCountdown).value
        XCTAssertEqual(service.state, .failed("boom"))
        XCTAssertEqual(failures, ["boom"])
        XCTAssertNil(center.activities[ScreenRecorderService.liveActivityID])
        // A failed state allows a new attempt.
        engine.startError = nil
        await service.start(.display(nil), options: noCountdown).value
        XCTAssertTrue(service.isRecording)
        await service.stopAndWait()
    }

    func testPermissionDeniedShowsExplanationAndNeverStartsEngine() async {
        let service = makeService(granted: false)
        await service.start(.area, options: noCountdown).value
        XCTAssertEqual(permissionDenied, 1)
        XCTAssertEqual(engine.startCount, 0)
        XCTAssertTrue(selector.requested.isEmpty)
        if case .failed = service.state {} else { XCTFail("failed bekleniyordu") }
    }

    func testStreamDeclinedErrorIsTreatedAsPermission() async {
        engine.startError = NSError(domain: "com.apple.ScreenCaptureKit.SCStreamErrorDomain", code: -3801)
        let service = makeService()
        await service.start(.display(nil), options: noCountdown).value
        XCTAssertEqual(permissionDenied, 1)
        XCTAssertTrue(failures.isEmpty)
    }

    func testSelectionCancelReturnsToIdle() async {
        selector.result = nil
        let service = makeService()
        await service.start(.window, options: noCountdown).value
        XCTAssertEqual(service.state, .idle)
        XCTAssertEqual(engine.startCount, 0)
    }

    func testCancelWhilePreparingStopsSelection() async {
        selector.suspends = true
        let service = makeService()
        let task = service.start(.area, options: noCountdown)
        await Task.yield()
        XCTAssertEqual(service.state, .preparing)
        service.cancel()
        await task.value
        XCTAssertEqual(service.state, .idle)
        XCTAssertEqual(engine.startCount, 0)
    }

    func testCancelWhileRecordingDiscardsFile() async {
        let service = makeService()
        await service.start(.display(nil), options: noCountdown).value
        let url = engine.lastRequest!.outputURL
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        service.cancel()
        while service.state.isBusy { await Task.yield() }
        XCTAssertEqual(service.state, .idle)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNil(service.lastFile)
    }

    func testUnexpectedStopKeepsPartialFile() async {
        let service = makeService()
        await service.start(.display(nil), options: noCountdown).value
        engine.onUnexpectedStop?(NSError(domain: "x", code: 1))
        while service.state.isBusy { await Task.yield() }
        if case .finished = service.state {} else { XCTFail("finished bekleniyordu: \(service.state)") }
        XCTAssertEqual(failures.count, 1)
    }

    func testUnexpectedStopWithoutFileFails() async {
        engine.writesFile = false
        let service = makeService()
        await service.start(.display(nil), options: noCountdown).value
        engine.onUnexpectedStop?(nil)
        while service.state.isBusy { await Task.yield() }
        if case .failed = service.state {} else { XCTFail("failed bekleniyordu: \(service.state)") }
    }

    // MARK: Countdown

    func testCountdownSleepsThreeSecondsWhenEnabled() async {
        let service = makeService()
        var options = ScreenRecordingOptions()
        options.countdown = true
        await service.start(.display(nil), options: options).value
        XCTAssertEqual(sleeps, [1, 1, 1])
        XCTAssertEqual(service.countdownRemaining, 0)
        XCTAssertTrue(service.isRecording)
        await service.stopAndWait()
    }

    func testCountdownSkippedWhenDisabled() async {
        let service = makeService()
        await service.start(.display(nil), options: noCountdown).value
        XCTAssertTrue(sleeps.isEmpty)
        await service.stopAndWait()
    }

    // MARK: Live activity

    func testLiveActivityPostedWhileRecordingAndEndedAfterStop() async throws {
        let service = makeService()
        await service.start(.area, options: noCountdown).value
        let activity = try XCTUnwrap(center.activities[ScreenRecorderService.liveActivityID])
        XCTAssertEqual(activity.kind, .recording)
        XCTAssertEqual(activity.priority, 55)
        if case .elapsed = activity.trailing {} else { XCTFail("elapsed bekleniyordu") }
        XCTAssertEqual(activity.detailLines.count, 2)
        XCTAssertNotNil(activity.tapAction)
        await service.stopAndWait()
        XCTAssertNil(center.activities[ScreenRecorderService.liveActivityID])
    }

    func testTappingTheActivityStopsTheRecording() async throws {
        let service = makeService()
        await service.start(.display(nil), options: noCountdown).value
        let tap = try XCTUnwrap(center.activities[ScreenRecorderService.liveActivityID]?.tapAction)
        tap()
        while service.state.isBusy { await Task.yield() }
        if case .finished = service.state {} else { XCTFail("finished bekleniyordu") }
        XCTAssertNil(center.activities[ScreenRecorderService.liveActivityID])
    }

    func testOtherKindsKeepNoTapAction() {
        let activity = LiveActivity(id: "m", kind: .media, priority: 1, leading: .symbol("music.note"),
                                    trailing: .text("x"), tint: nil, accessibilityLabel: "m", expiresAt: nil)
        XCTAssertNil(activity.tapAction)
    }

    // MARK: Files

    func testFileNameFormat() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = Date(timeIntervalSince1970: 1_762_351_402) // 2025-11-05 14:03:22 UTC
        XCTAssertEqual(ScreenRecordingFileNamer.baseName(for: date, calendar: calendar), "Ekran Kaydı 2025-11-05 14.03.22")
    }

    func testCollisionAddsCounter() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let date = Date(timeIntervalSince1970: 1_762_351_402)
        let first = ScreenRecordingFileNamer.uniqueURL(in: directory, date: date)
        try Data().write(to: first)
        let second = ScreenRecordingFileNamer.uniqueURL(in: directory, date: date)
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(second.lastPathComponent.hasSuffix(" 2.mov"))
        try Data().write(to: second)
        XCTAssertTrue(ScreenRecordingFileNamer.uniqueURL(in: directory, date: date).lastPathComponent.hasSuffix(" 3.mov"))
        XCTAssertEqual(ScreenRecordingFileNamer.uniqueURL(in: directory, date: date, fileExtension: "mp4").pathExtension, "mp4")
    }

    func testRecordingsAreCreatedInTheChosenFolder() async {
        let service = makeService()
        await service.start(.display(nil), options: noCountdown).value
        XCTAssertEqual(engine.lastRequest?.outputURL.deletingLastPathComponent().standardizedFileURL, directory.standardizedFileURL)
        await service.stopAndWait()
    }

    // MARK: Settings

    func testOptionsPersistAndReload() {
        let defaults = InMemoryTestDefaults(suiteName: "screen-recorder-\(UUID().uuidString)")!
        let store = FeatureDefaults(featureID: "screen-recorder", defaults: defaults)
        let model = ScreenRecorderSettingsModel(store: store)
        XCTAssertEqual(model.options, ScreenRecordingOptions())
        XCTAssertEqual(model.folder, ScreenRecordingFileNamer.defaultDirectory)
        model.options.systemAudio = true
        model.options.microphone = true
        model.options.framesPerSecond = 60
        model.options.quality = .medium
        model.options.countdown = false
        model.options.showsCursor = false
        model.folder = URL(fileURLWithPath: "/tmp/recs", isDirectory: true)
        model.setHotkey(Hotkey(keyCode: 15, modifiers: 256))

        let reloaded = ScreenRecorderSettingsModel(store: store)
        XCTAssertEqual(reloaded.options, model.options)
        XCTAssertEqual(reloaded.folder.path, "/tmp/recs")
        XCTAssertEqual(reloaded.hotkey, Hotkey(keyCode: 15, modifiers: 256))
        reloaded.setHotkey(nil)
        XCTAssertNil(ScreenRecorderSettingsModel(store: store).hotkey)
    }

    func testInvalidStoredFrameRateFallsBack() {
        let defaults = InMemoryTestDefaults(suiteName: "screen-recorder-\(UUID().uuidString)")!
        let store = FeatureDefaults(featureID: "screen-recorder", defaults: defaults)
        var options = ScreenRecordingOptions()
        options.framesPerSecond = 24
        store.setValue(options, for: "options")
        XCTAssertEqual(ScreenRecorderSettingsModel(store: store).options.framesPerSecond, 30)
    }

    func testFeatureIsEnabledByDefaultAndRegistered() {
        let feature = ScreenRecorderFeature()
        XCTAssertTrue(feature.defaultEnabled)
        XCTAssertEqual(feature.id, "screen-recorder")
        XCTAssertEqual(feature.category, .screen)
        XCTAssertTrue(FeatureRegistry.makeAll().contains { $0.id == "screen-recorder" })
    }

    // MARK: Geometry

    func testNormalizedRectIgnoresDragDirection() {
        let expected = CGRect(x: 10, y: 20, width: 90, height: 60)
        XCTAssertEqual(ScreenRecordingGeometry.normalizedRect(from: CGPoint(x: 10, y: 20), to: CGPoint(x: 100, y: 80)), expected)
        XCTAssertEqual(ScreenRecordingGeometry.normalizedRect(from: CGPoint(x: 100, y: 80), to: CGPoint(x: 10, y: 20)), expected)
        XCTAssertEqual(ScreenRecordingGeometry.normalizedRect(from: CGPoint(x: 100, y: 20), to: CGPoint(x: 10, y: 80)), expected)
    }

    func testValidatedAreaClampsAndRejectsTinySelections() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
        XCTAssertEqual(ScreenRecordingGeometry.validatedArea(CGRect(x: 900, y: 700, width: 300, height: 300), in: bounds),
                       CGRect(x: 900, y: 700, width: 100, height: 100))
        XCTAssertNil(ScreenRecordingGeometry.validatedArea(CGRect(x: 10, y: 10, width: 5, height: 200), in: bounds))
        XCTAssertNil(ScreenRecordingGeometry.validatedArea(CGRect(x: 2000, y: 0, width: 100, height: 100), in: bounds))
    }

    func testDisplayCoordinateConversionFlipsYAndOffsetsSecondaryDisplays() {
        // Main display 1440x900 at the origin; selection 100pt from the bottom.
        let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
        XCTAssertEqual(ScreenRecordingGeometry.displayRect(fromCocoa: CGRect(x: 50, y: 100, width: 300, height: 200), screenFrame: main),
                       CGRect(x: 50, y: 600, width: 300, height: 200))
        // A display to the right and above the main one.
        let secondary = CGRect(x: 1440, y: 300, width: 1920, height: 1080)
        XCTAssertEqual(ScreenRecordingGeometry.displayRect(fromCocoa: CGRect(x: 1540, y: 1280, width: 400, height: 100), screenFrame: secondary),
                       CGRect(x: 100, y: 0, width: 400, height: 100))
    }

    func testEvenPixelSize() {
        XCTAssertEqual(ScreenRecordingGeometry.evenPixelSize(width: 301, height: 200.5, scale: 2).width, 602)
        XCTAssertEqual(ScreenRecordingGeometry.evenPixelSize(width: 100.5, height: 99, scale: 1).width, 100)
        XCTAssertEqual(ScreenRecordingGeometry.evenPixelSize(width: 99, height: 99, scale: 1).height, 98)
        XCTAssertEqual(ScreenRecordingGeometry.evenPixelSize(width: 0, height: 0, scale: 2).width, 2)
    }

    // MARK: Formatting

    func testElapsedFormatting() {
        XCTAssertEqual(ScreenRecordingFormat.elapsed(0), "0:00")
        XCTAssertEqual(ScreenRecordingFormat.elapsed(59), "0:59")
        XCTAssertEqual(ScreenRecordingFormat.elapsed(59.9), "0:59")
        XCTAssertEqual(ScreenRecordingFormat.elapsed(60), "1:00")
        XCTAssertEqual(ScreenRecordingFormat.elapsed(3599), "59:59")
        XCTAssertEqual(ScreenRecordingFormat.elapsed(3600), "1:00:00")
        XCTAssertEqual(ScreenRecordingFormat.elapsed(-5), "0:00")
        XCTAssertEqual(LiveActivityFormat.elapsed(61), "1:01")
    }

    // MARK: Trim

    func testTrimRangeValidation() {
        XCTAssertEqual(RecordingTrimRange.validated(start: 2, end: 8, clipDuration: 10), RecordingTrimRange(start: 2, end: 8))
        XCTAssertEqual(RecordingTrimRange.validated(start: -3, end: 99, clipDuration: 10), RecordingTrimRange(start: 0, end: 10))
        XCTAssertEqual(RecordingTrimRange.validated(start: 5, end: 5, clipDuration: 10), RecordingTrimRange(start: 5, end: 5.5))
        XCTAssertEqual(RecordingTrimRange.validated(start: 10, end: 10, clipDuration: 10), RecordingTrimRange(start: 9.5, end: 10))
        XCTAssertNil(RecordingTrimRange.validated(start: 0, end: 0.1, clipDuration: 0.2))
        XCTAssertNil(RecordingTrimRange.validated(start: 0, end: 1, clipDuration: .nan))
        XCTAssertTrue(RecordingTrimRange(start: 0, end: 10).isFullClip(of: 10))
        XCTAssertFalse(RecordingTrimRange(start: 1, end: 10).isFullClip(of: 10))
    }

    func testTrimmedCopyNeverOverwritesTheOriginal() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appendingPathComponent("Kayıt.mov")
        try Data().write(to: source)
        let first = RecordingTrimExporter.trimmedURL(for: source)
        XCTAssertNotEqual(first, source)
        try Data().write(to: first)
        let second = RecordingTrimExporter.trimmedURL(for: source)
        XCTAssertNotEqual(second, first)
        XCTAssertEqual(second.pathExtension, "mov")
    }

    // MARK: Rendering

    private func opaquePixels(_ rep: NSBitmapImageRep, columns: Range<Int>) -> Int {
        var count = 0
        for x in columns where x >= 0 && x < rep.pixelsWide {
            for y in 0..<rep.pixelsHigh {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.alphaComponent > 0.5 else { continue }
                if color.redComponent + color.greenComponent + color.blueComponent > 0.9 { count += 1 }
            }
        }
        return count
    }

    func testResultCardRendersInsideItsBounds() throws {
        let thumbnail = NSImage(size: NSSize(width: 120, height: 80), flipped: false) { rect in
            NSColor.systemTeal.setFill(); rect.fill(); return true
        }
        for (duration, bytes) in [(42.0, Int64(12_300_000)), (36_000.0, Int64(48_000_000_000))] {
            let info = RecordingInfo(url: URL(fileURLWithPath: "/tmp/Ekran Kaydı.mov"), duration: duration, bytes: bytes, thumbnail: thumbnail)
            let model = RecordingResultModel(info: info)
            let size = RecordingResultCard.size
            let rep = try renderTestBitmap(
                AnyView(RecordingResultCard(model: model).background(Color.gray.opacity(0.3))),
                size: NSSize(width: size.width + 20, height: size.height + 20), scale: 1,
                appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2)
            XCTAssertGreaterThan(opaquePixels(rep, columns: 0..<rep.pixelsWide), 200, "Kart boş çizildi")
            // Nothing bright may leak into the outer margin around the card.
            XCTAssertEqual(opaquePixels(rep, columns: 0..<2), 0)
            XCTAssertEqual(opaquePixels(rep, columns: (rep.pixelsWide - 2)..<rep.pixelsWide), 0)
        }
    }

    private let notchMetrics = LiveActivityMetrics(notchWidth: 192, height: 40, earWidth: LiveActivityLayout.earWidth, hasNotch: true)

    func testPillWithElapsedTrailingStaysInsideEars() throws {
        let size = NSSize(width: notchMetrics.windowSize.width, height: notchMetrics.windowSize.height)
        let inset = Int(LiveActivityLayout.hoverInsetX)
        let ear = Int(notchMetrics.earWidth) + inset
        let notchEnd = ear + Int(notchMetrics.notchWidth)
        for elapsed in [5.0, 3_725.0, 36_000.0] {
            let activity = LiveActivity(
                id: "rec", kind: .recording, priority: 55, leading: .symbol("circle.fill"),
                trailing: .elapsed(since: Date().addingTimeInterval(-elapsed)), tint: .red,
                accessibilityLabel: "rec", expiresAt: nil)
            let rep = try renderTestBitmap(
                AnyView(LiveActivityPill(activity: activity, expanded: true, metrics: notchMetrics).background(Color.gray.opacity(0.2))),
                size: size, scale: 1, appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2)
            XCTAssertGreaterThan(opaquePixels(rep, columns: inset..<ear), 0, "Sol kulakçıkta kırmızı nokta yok")
            XCTAssertGreaterThan(opaquePixels(rep, columns: (notchEnd + 1)..<rep.pixelsWide), 0, "Sağ kulakçıkta süre yok")
            XCTAssertEqual(opaquePixels(rep, columns: (rep.pixelsWide - inset - 6)..<(rep.pixelsWide - inset)), 0, "Sağ kenarda kırpılma")
        }
    }

    func testCondensedElapsedTrailingRenders() throws {
        let view = LiveActivityCondensedTrailingView(trailing: .elapsed(since: Date().addingTimeInterval(-61)), tint: .red)
        let rep = try renderTestBitmap(AnyView(view.background(Color.black)), size: NSSize(width: 70, height: 24), scale: 1,
                                       appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2)
        XCTAssertGreaterThan(opaquePixels(rep, columns: 0..<rep.pixelsWide), 0)
    }
}
