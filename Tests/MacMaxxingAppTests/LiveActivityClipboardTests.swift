import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

@MainActor
final class LiveActivityClipboardTests: LocalizedTestCase {
    typealias Source = LiveActivityClipboardSource

    func testConcealedAndTransientTypesAreSkipped() {
        XCTAssertTrue(Source.shouldSkip(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"], frontmostBundleID: "a.b", ownBundleID: "x.y"))
        XCTAssertTrue(Source.shouldSkip(types: ["org.nspasteboard.TransientType"], frontmostBundleID: nil, ownBundleID: nil))
        XCTAssertTrue(Source.shouldSkip(types: ["com.agilebits.onepassword"], frontmostBundleID: nil, ownBundleID: nil))
        XCTAssertFalse(Source.shouldSkip(types: ["public.utf8-plain-text"], frontmostBundleID: "a.b", ownBundleID: "x.y"))
    }

    func testOwnCopiesAreSkipped() {
        XCTAssertTrue(Source.shouldSkip(types: ["public.utf8-plain-text"], frontmostBundleID: "x.y", ownBundleID: "x.y"))
    }

    func testClassification() {
        XCTAssertEqual(Source.classify(types: ["public.file-url"], fileCount: 3, text: nil), .files(3))
        XCTAssertEqual(Source.classify(types: ["public.utf8-plain-text"], fileCount: 0, text: "https://example.com/a"), .link)
        XCTAssertEqual(Source.classify(types: ["public.utf8-plain-text"], fileCount: 0, text: "merhaba dünya"), .text)
        XCTAssertEqual(Source.classify(types: ["public.utf8-plain-text"], fileCount: 0, text: "https://example.com a"), .text)
        XCTAssertEqual(Source.classify(types: ["public.png"], fileCount: 0, text: nil), .image)
        XCTAssertEqual(Source.classify(types: ["public.html", "public.utf8-plain-text", "public.tiff"], fileCount: 0, text: "x"), .text)
        XCTAssertNil(Source.classify(types: ["com.example.custom"], fileCount: 0, text: nil))
    }

    func testCopyActivityIsShortAndNeverShowsContent() {
        let now = Date()
        let activity = Source.copyActivity(kind: .text, now: now)
        XCTAssertEqual(activity.kind, .clipboard)
        XCTAssertEqual(activity.expiresAt, now.addingTimeInterval(2))
        XCTAssertNil(activity.tapAction)
        XCTAssertEqual(activity.trailing, .text(Source.Kind.text.hint))
    }

    func testQuarantineParsing() {
        XCTAssertEqual(Source.quarantineAgent("0083;5f3a1b2c;sharingd;1A2B3C"), "sharingd")
        XCTAssertTrue(Source.isAirDrop(quarantine: "0083;5f3a1b2c;sharingd;1A2B3C"))
        XCTAssertFalse(Source.isAirDrop(quarantine: "0081;5f3a1b2c;Safari;1A2B3C"))
        XCTAssertFalse(Source.isAirDrop(quarantine: "0081"))
        XCTAssertFalse(Source.isAirDrop(quarantine: "0081;5f;;"))
    }

    func testNewArrivalsFiltersKnownHiddenAndPartial() {
        let result = Source.newArrivals(previous: ["a.txt"], current: ["a.txt", "b.pdf", ".DS_Store", "c.crdownload", "d.zip"])
        XCTAssertEqual(result, ["b.pdf", "d.zip"])
    }

    func testTruncationKeepsExtension() {
        XCTAssertEqual(Source.truncated("kısa.png"), "kısa.png")
        let long = String(repeating: "a", count: 60) + ".pdf"
        let result = Source.truncated(long, limit: 20)
        XCTAssertEqual(result.count, 20)
        XCTAssertTrue(result.hasSuffix("….pdf"))
    }

    func testAirDropActivityRunsTapAction() {
        var tapped = false
        let activity = Source.airDropActivity(fileName: "x.png", now: Date()) { tapped = true }
        XCTAssertEqual(activity.expiresAt.map { $0.timeIntervalSinceNow.rounded() }, 5)
        activity.tapAction?()
        XCTAssertTrue(tapped)
    }

    func testStopRemovesActivities() {
        let center = LiveActivityCenter()
        let source = Source(center: center, pasteboard: NSPasteboard(name: NSPasteboard.Name("mm.test.\(UUID().uuidString)")), downloadsDirectory: nil)
        source.start()
        center.post(Source.copyActivity(kind: .text, now: Date()))
        source.stop()
        XCTAssertNil(center.activities[Source.copyID])
    }
}
