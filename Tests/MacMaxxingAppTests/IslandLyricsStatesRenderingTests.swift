import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Söz görünümü: yükleniyor, boş (bulunamadı), düz ve zamanlı durumlar kuyruk sütunu ölçüsünde
/// çizilir ve çerçeve dışına taşmaz; zamanlı pencere hesabının uç durumları.
@MainActor
final class IslandLyricsStatesRenderingTests: LocalizedTestCase {
    private func model(_ state: LyricsState) -> IslandModel {
        let model = IslandModel(dataSource: IslandDataSource(
            readMedia: { nil }, readCalendar: { CalendarSnapshot(status: .unavailable, events: []) },
            sendCommand: { _, _ in }, seek: { _, _ in }
        ))
        model.setLyricsForPreview(state)
        return model
    }

    private func synced(_ count: Int, long: Bool = false) -> [LyricLine] {
        let text = long ? String(repeating: "çok uzun bir söz satırı ", count: 12) : "Satır"
        return LyricsParser.parseSynced((1...count).map { String(format: "[00:%02d.00]%@ %d", $0 * 5, text, $0) }.joined(separator: "\n"))
    }

    func testEveryLyricsStateStaysInsideTheQueueColumn() throws {
        let long = (1...40).map { "Çok uzun bir düz söz satırı numara \($0) " + String(repeating: "x", count: 80) }
        let states: [(String, LyricsState)] = [
            ("bosta", .idle),
            ("yukleniyor", .loading),
            ("bulunamadi", .content(.notFound)),
            ("duz-kisa", .content(.plain(["Bir", "", "İki"]))),
            ("duz-uzun", .content(.plain(long))),
            ("zamanli", .content(.synced(synced(10)))),
            ("zamanli-uzun", .content(.synced(synced(10, long: true)))),
            ("zamanli-tek", .content(.synced(synced(1))))
        ]
        let content = NSSize(width: IslandLayoutMetrics.queueWidth, height: IslandLayoutMetrics.mediaArtwork)
        let margin: CGFloat = 12
        let size = NSSize(width: content.width + margin * 2, height: content.height + margin * 2)
        for (name, state) in states {
            let view = ZStack { Color.black; IslandLyricsView(model: model(state)).frame(width: content.width) }
                .frame(width: size.width, height: size.height)
            let bitmap = try renderTestBitmap(AnyView(view), size: size, scale: 2)
            var inside = 0, ring = 0
            let m = Int(margin * 2)
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 1) {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: 1) {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                          max(color.redComponent, color.greenComponent, color.blueComponent) > 0.3 else { continue }
                    let isInside = x >= m && x < bitmap.pixelsWide - m && y >= m && y < bitmap.pixelsHigh - m
                    if isInside { inside += 1 } else { ring += 1 }
                }
            }
            XCTAssertGreaterThan(inside, 40, "\(name): hiçbir şey çizilmedi")
            XCTAssertEqual(ring, 0, "\(name): içerik çerçevenin dışına taşıyor")
        }
    }

    func testSyncedWindowEdgeCases() {
        XCTAssertEqual(SyncedLyricsList.window(count: 0, current: nil), 0..<0)
        XCTAssertEqual(SyncedLyricsList.window(count: 0, current: 3), 0..<0)
        XCTAssertEqual(SyncedLyricsList.window(count: 10, current: nil), 0..<3, "ilk satırdan önce baştan başlar")
        XCTAssertEqual(SyncedLyricsList.window(count: 10, current: 0), 0..<3)
        XCTAssertEqual(SyncedLyricsList.window(count: 10, current: 5), 3..<8)
        XCTAssertEqual(SyncedLyricsList.window(count: 10, current: 9), 7..<10, "sonda kırpılır")
        XCTAssertEqual(SyncedLyricsList.window(count: 3, current: 1, before: 0, after: 0), 1..<2)
        let current = SyncedLyricsList.window(count: 10, current: 40)
        XCTAssertTrue(current.isEmpty || current.upperBound <= 10, "aralık dışı indeks dizi sınırını aşmaz")
    }
}
