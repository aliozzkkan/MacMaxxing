import XCTest
@testable import MacMaxxingApp

final class BrowserDownloadScannerTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("bds-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func entry(_ key: String, final: String, bytes: Int64 = 10, total: Int64? = nil) -> BrowserDownloadEntry {
        BrowserDownloadEntry(key: key, finalName: final, kind: .chromium, bytes: bytes, total: total, modified: Date())
    }

    func testNameDerivation() {
        XCTAssertEqual(BrowserDownloadScanner.classify(fileName: "a.zip.crdownload")?.finalName, "a.zip")
        XCTAssertEqual(BrowserDownloadScanner.classify(fileName: "a.zip.crdownload")?.kind, .chromium)
        XCTAssertEqual(BrowserDownloadScanner.classify(fileName: "b.iso.part")?.kind, .firefox)
        XCTAssertEqual(BrowserDownloadScanner.classify(fileName: "c.pdf.opdownload")?.kind, .opera)
        XCTAssertEqual(BrowserDownloadScanner.classify(fileName: "d.dmg.download")?.finalName, "d.dmg")
        XCTAssertEqual(BrowserDownloadScanner.classify(fileName: "d.dmg.download")?.kind, .safari)
        XCTAssertNil(BrowserDownloadScanner.classify(fileName: ".hidden.crdownload"))
        XCTAssertNil(BrowserDownloadScanner.classify(fileName: "plain.pdf"))
        XCTAssertNil(BrowserDownloadScanner.classify(fileName: ".crdownload"))
    }

    func testDisplayNameTruncatesInMiddle() {
        XCTAssertEqual(BrowserDownloadScanner.displayName("short.zip"), "short.zip")
        let long = String(repeating: "a", count: 40) + ".zip"
        let shown = BrowserDownloadScanner.displayName(long)
        XCTAssertEqual(shown.count, 28)
        XCTAssertTrue(shown.contains("…"))
        XCTAssertTrue(shown.hasSuffix(".zip"))
    }

    func testSafariPlistParsing() throws {
        let bundle = dir.appendingPathComponent("Movie.mov.download", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "DownloadEntryProgressBytesSoFar": 250,
            "DownloadEntryProgressTotalToLoad": 1000,
            "DownloadEntryURL": "https://example.com/secret",
            "DownloadEntryPath": "/Users/x/Downloads/Movie.mov"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: bundle.appendingPathComponent("Info.plist"))

        let scan = BrowserDownloadScanner.scan(directory: dir)
        XCTAssertEqual(scan.entries.count, 1)
        XCTAssertEqual(scan.entries[0].finalName, "Movie.mov")
        XCTAssertEqual(scan.entries[0].bytes, 250)
        XCTAssertEqual(try XCTUnwrap(scan.entries[0].progress), 0.25, accuracy: 0.0001)
    }

    func testSafariZeroTotalIsIndeterminateAndMissingPlistSkipped() throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["DownloadEntryProgressBytesSoFar": 5, "DownloadEntryProgressTotalToLoad": 0], format: .xml, options: 0)
        XCTAssertEqual(BrowserDownloadScanner.parseSafariInfo(data)?.total, 0)
        let bundle = dir.appendingPathComponent("X.bin.download", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        XCTAssertTrue(BrowserDownloadScanner.scan(directory: dir).entries.isEmpty)
        try data.write(to: bundle.appendingPathComponent("Info.plist"))
        let entry = BrowserDownloadScanner.scan(directory: dir).entries.first
        XCTAssertNil(entry?.progress)
        XCTAssertEqual(entry?.bytes, 5)
    }

    func testChromiumUsesFileSizeAndIgnoresHiddenAndStale() throws {
        try Data(count: 2048).write(to: dir.appendingPathComponent("fresh.zip.crdownload"))
        try Data(count: 10).write(to: dir.appendingPathComponent("old.zip.part"))
        try Data(count: 10).write(to: dir.appendingPathComponent(".hidden.zip.crdownload"))
        let old = Date().addingTimeInterval(-25 * 3600)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: dir.appendingPathComponent("old.zip.part").path)

        let scan = BrowserDownloadScanner.scan(directory: dir)
        XCTAssertEqual(scan.entries.map(\.key), ["fresh.zip.crdownload"])
        XCTAssertEqual(scan.entries[0].bytes, 2048)
        XCTAssertNil(scan.entries[0].progress)
        XCTAssertFalse(scan.names.contains(".hidden.zip.crdownload"))
    }

    func testFinalFileExistsAcceptsNumberedVariant() {
        XCTAssertTrue(BrowserDownloadScanner.finalFileExists("a.pdf", in: ["a.pdf"]))
        XCTAssertTrue(BrowserDownloadScanner.finalFileExists("a.pdf", in: ["a (2).pdf"]))
        XCTAssertFalse(BrowserDownloadScanner.finalFileExists("a.pdf", in: ["a (x).pdf", "b.pdf"]))
        XCTAssertTrue(BrowserDownloadScanner.finalFileExists("noext", in: ["noext (1)"]))
    }

    func testTrackerCompletionAndCancel() {
        var tracker = BrowserDownloadTracker()
        let a = entry("a.zip.crdownload", final: "a.zip")
        let b = entry("b.zip.crdownload", final: "b.zip")
        var result = tracker.update(with: BrowserDownloadScan(entries: [a, b], names: [a.key, b.key]))
        XCTAssertEqual(result.active.count, 2)
        XCTAssertTrue(result.finished.isEmpty)
        // a finishes (final file appears), b disappears without a final file.
        result = tracker.update(with: BrowserDownloadScan(entries: [], names: ["a.zip"]))
        XCTAssertEqual(result.finished, [BrowserDownloadFinished(key: a.key, finalName: "a.zip")])
        XCTAssertEqual(result.cancelled, [b.key])
        // Nothing is reported twice.
        result = tracker.update(with: BrowserDownloadScan(entries: [], names: ["a.zip"]))
        XCTAssertTrue(result.finished.isEmpty)
        XCTAssertTrue(result.cancelled.isEmpty)
    }

    func testIndividualActivitiesUpToThree() {
        let entries = (1...3).map { entry("f\($0).zip.crdownload", final: "f\($0).zip", bytes: 5, total: 10) }
        let list = BrowserDownloadActivities.activities(active: entries, finished: [], now: Date())
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(list[0].id, "downloads.browser.f1.zip.crdownload")
        XCTAssertEqual(list[0].priority, 24)
        XCTAssertEqual(list[0].kind, .downloads)
        XCTAssertEqual(list[0].trailing, .ring(progress: 0.5, label: "%50"))
    }

    func testAggregateWhenMoreThanThree() {
        let entries = [
            entry("a.crdownload", final: "a", bytes: 2, total: 10),
            entry("b.crdownload", final: "b", bytes: 6, total: 10),
            entry("c.crdownload", final: "c"),
            entry("d.crdownload", final: "d")
        ]
        let list = BrowserDownloadActivities.activities(active: entries, finished: [], now: Date())
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].id, BrowserDownloadActivities.aggregateID)
        XCTAssertEqual(list[0].trailing, .ring(progress: 0.4, label: "4"))
        XCTAssertEqual(list[0].detailLines.count, 1)
    }

    func testCompletedPillExpiresAndIsGreen() {
        let now = Date()
        let item = BrowserDownloadFinished(key: "a.crdownload", finalName: "a.zip")
        let live = BrowserDownloadActivities.activities(active: [], finished: [(item, now.addingTimeInterval(4))], now: now)
        XCTAssertEqual(live.count, 1)
        XCTAssertEqual(live[0].detailLines, ["a.zip"])
        XCTAssertEqual(live[0].expiresAt, now.addingTimeInterval(4))
        XCTAssertNotNil(live[0].tint)
        let expired = BrowserDownloadActivities.activities(active: [], finished: [(item, now.addingTimeInterval(-1))], now: now)
        XCTAssertTrue(expired.isEmpty)
    }
}
