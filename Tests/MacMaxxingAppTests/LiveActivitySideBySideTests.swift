import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Yan yana iki canlı aktivite, indirme halkası kaynağı ve iki kulaklı hap çizimi.
@MainActor
final class LiveActivitySideBySideTests: LocalizedTestCase {
    private func activity(
        _ id: String, kind: LiveActivityKind = .media, priority: Int = 10, expiresAt: Date? = nil,
        trailing: LiveActivityTrailing = .text("1")
    ) -> LiveActivity {
        LiveActivity(
            id: id, kind: kind, priority: priority, leading: .symbol("music.note"),
            trailing: trailing, tint: .white, accessibilityLabel: id, expiresAt: expiresAt
        )
    }

    private func enabled(_ kinds: Set<LiveActivityKind> = Set(LiveActivityKind.allCases)) -> NotchExtrasPreferences {
        NotchExtrasPreferences(liveActivitiesEnabled: true, enabledLiveActivities: kinds)
    }

    private func makeDefaults() throws -> InMemoryTestDefaults {
        try XCTUnwrap(InMemoryTestDefaults(suiteName: "LiveActivitySideBySideTests.\(UUID().uuidString)"))
    }

    private func makeCenter(sideBySide: Bool = true) throws -> LiveActivityCenter {
        let preferences = LiveActivitySideBySidePreferences(defaults: try makeDefaults())
        preferences.isEnabled = sideBySide
        let center = LiveActivityCenter(sideBySide: preferences)
        center.update(preferences: enabled())
        return center
    }

    // MARK: Tercih

    func testSideBySideDefaultsOnAndPersistsInInjectedDefaults() throws {
        let preferences = LiveActivitySideBySidePreferences(defaults: try makeDefaults())
        XCTAssertTrue(preferences.isEnabled)
        preferences.isEnabled = false
        XCTAssertFalse(preferences.isEnabled)
        XCTAssertEqual(LiveActivitySideBySidePreferences.key, "liveActivitiesSideBySide")
    }

    // MARK: Çift seçimi

    func testPairWithZeroOneTwoAndThreeActivities() throws {
        let center = try makeCenter()
        XCTAssertNil(center.visiblePair)

        center.post(activity("a", priority: 10))
        XCTAssertEqual(center.visiblePair?.primary.id, "a")
        XCTAssertNil(center.visiblePair?.secondary)

        center.post(activity("b", kind: .charging, priority: 50))
        XCTAssertEqual(center.visiblePair?.primary.id, "b")
        XCTAssertEqual(center.visiblePair?.secondary?.id, "a")

        center.post(activity("c", kind: .meetings, priority: 30))
        XCTAssertEqual(center.visiblePair?.primary.id, "b")
        XCTAssertEqual(center.visiblePair?.secondary?.id, "c", "Üçüncü aktivite görünmez")
        XCTAssertEqual(center.visible?.id, "b", "visible eski davranışını korur")
    }

    func testPairSkipsDisabledKindsAndExpiredActivities() throws {
        let center = try makeCenter()
        center.update(preferences: enabled([.media, .timers]))
        center.post(activity("media", kind: .media, priority: 10))
        center.post(activity("charging", kind: .charging, priority: 90))
        center.post(activity("timer", kind: .timers, priority: 5))
        center.post(activity("stale", kind: .media, priority: 80, expiresAt: Date().addingTimeInterval(-1)))
        XCTAssertEqual(center.visiblePair?.primary.id, "media")
        XCTAssertEqual(center.visiblePair?.secondary?.id, "timer")
    }

    func testTiedPrioritiesKeepTheirSidesAcrossCommitsAndInPlaceUpdates() throws {
        let center = try makeCenter()
        center.post(activity("b", priority: 20))
        center.post(activity("a", kind: .timers, priority: 20))
        // Eşitlikte ilk seçim kimlik sırasıdır.
        XCTAssertEqual(center.commitPair()?.primary.id, "a")
        center.post(activity("b", priority: 20, trailing: .text("2")))
        XCTAssertEqual(center.commitPair()?.primary.id, "a", "Yerinde güncelleme tarafları değiştirmez")

        // Önce b'yi sola oturtan bir kurulum: b tek başına, sonra a eşit öncelikle gelir.
        let other = try makeCenter()
        other.post(activity("b", priority: 20))
        XCTAssertEqual(other.commitPair()?.primary.id, "b")
        other.post(activity("a", kind: .timers, priority: 20))
        XCTAssertEqual(other.commitPair()?.primary.id, "b", "Eşit öncelikte yeni gelen mevcut sol tarafı almaz")
        XCTAssertEqual(other.commitPair()?.secondary?.id, "a")
    }

    func testTiedThirdActivityDoesNotDisplaceShownPair() throws {
        let center = try makeCenter()
        center.post(activity("m", priority: 20))
        center.post(activity("n", kind: .timers, priority: 20))
        _ = center.commitPair()
        center.post(activity("a", kind: .devices, priority: 20))
        let pair = center.commitPair()
        XCTAssertEqual([pair?.primary.id, pair?.secondary?.id], ["m", "n"])
    }

    func testHigherPriorityNewcomerTakesLeftSide() throws {
        let center = try makeCenter()
        center.post(activity("low", priority: 10))
        center.post(activity("mid", kind: .timers, priority: 20))
        _ = center.commitPair()
        center.post(activity("top", kind: .charging, priority: 60))
        let pair = center.commitPair()
        XCTAssertEqual(pair?.primary.id, "top")
        XCTAssertEqual(pair?.secondary?.id, "mid")
    }

    func testSideBySideOffBehavesLikeVisible() throws {
        let center = try makeCenter(sideBySide: false)
        center.post(activity("b", priority: 20))
        center.post(activity("a", kind: .timers, priority: 20))
        let pair = center.commitPair()
        XCTAssertEqual(pair?.primary.id, center.visible?.id)
        XCTAssertNil(pair?.secondary)
        // Yan yana kapalıyken eşitlik kimlik sırasıyla çözülür (önceki sol taraf ezilmez).
        center.post(activity("0", kind: .devices, priority: 20))
        XCTAssertEqual(center.commitPair()?.primary.id, "0")
    }

    // MARK: İndirme kaynağı

    private func state(_ phase: VideoDownloadPhase, _ progress: Double = 0, title: String? = nil) -> LiveActivityDownloadsSource.State {
        .init(phase: phase, progress: progress, title: title)
    }

    func testDownloadActivityMapping() throws {
        XCTAssertNil(LiveActivityDownloadsSource.activity(for: state(.idle), expiresAt: nil))

        let preparing = try XCTUnwrap(LiveActivityDownloadsSource.activity(for: state(.preparing), expiresAt: nil))
        XCTAssertEqual(preparing.kind, .downloads)
        XCTAssertEqual(preparing.priority, 25)
        XCTAssertEqual(preparing.leading, .symbol("arrow.down.circle"))
        XCTAssertEqual(preparing.trailing, .ring(progress: 0, label: nil))
        XCTAssertNil(preparing.expiresAt)

        let downloading = try XCTUnwrap(LiveActivityDownloadsSource.activity(for: state(.downloading, 0.426, title: "Klip"), expiresAt: nil))
        XCTAssertEqual(downloading.trailing, .ring(progress: 0.426, label: "%43"))
        XCTAssertEqual(downloading.detailLines, ["Klip"])

        let expiry = Date().addingTimeInterval(4)
        let done = try XCTUnwrap(LiveActivityDownloadsSource.activity(for: state(.completed, 1), expiresAt: expiry))
        XCTAssertEqual(done.leading, .symbol("checkmark.circle.fill"))
        XCTAssertEqual(done.expiresAt, expiry)

        let failed = try XCTUnwrap(LiveActivityDownloadsSource.activity(for: state(.failed), expiresAt: expiry))
        XCTAssertEqual(failed.leading, .symbol("exclamationmark.triangle"))
        XCTAssertEqual(failed.expiresAt, expiry)
    }

    func testDownloadsSourceLifecycleAndFourSecondTerminalState() {
        let center = LiveActivityCenter()
        center.update(preferences: enabled())
        var current = state(.idle)
        var clock = Date(timeIntervalSince1970: 1_000)
        let source = LiveActivityDownloadsSource(center: center, state: { current }, now: { clock })

        source.start()
        XCTAssertNil(center.activities[LiveActivityDownloadsSource.activityID])

        current = state(.downloading, 0.5)
        source.refresh()
        XCTAssertNotNil(center.activities[LiveActivityDownloadsSource.activityID])

        current = state(.completed, 1)
        source.refresh()
        XCTAssertEqual(center.activities[LiveActivityDownloadsSource.activityID]?.expiresAt, clock.addingTimeInterval(4))

        clock = clock.addingTimeInterval(2)
        source.refresh()
        XCTAssertEqual(center.activities[LiveActivityDownloadsSource.activityID]?.expiresAt, Date(timeIntervalSince1970: 1_004),
                       "Aynı sonuç için 4 sn uzamaz")

        clock = clock.addingTimeInterval(3)
        source.refresh()
        XCTAssertNil(center.activities[LiveActivityDownloadsSource.activityID], "Süre dolunca biter")

        current = state(.failed)
        source.refresh()
        XCTAssertEqual(center.activities[LiveActivityDownloadsSource.activityID]?.leading, .symbol("exclamationmark.triangle"))

        current = state(.idle)
        source.refresh()
        XCTAssertNil(center.activities[LiveActivityDownloadsSource.activityID])

        current = state(.downloading, 0.1)
        source.refresh()
        source.stop()
        XCTAssertNil(center.activities[LiveActivityDownloadsSource.activityID])
    }

    func testCoordinatorPushesDownloadStateToRunningSource() {
        let center = LiveActivityCenter()
        let sources = LiveActivitySources(center: center)
        sources.apply(preferences: enabled([.downloads]))
        XCTAssertTrue(sources.runningKinds.contains(.downloads))
        sources.downloadChanged(phase: .downloading, progress: 0.25, title: "A")
        XCTAssertEqual(center.activities[LiveActivityDownloadsSource.activityID]?.trailing, .ring(progress: 0.25, label: "%25"))
        sources.downloadChanged(phase: .idle, progress: 0, title: nil)
        XCTAssertNil(center.activities[LiveActivityDownloadsSource.activityID])
        sources.stopAll()
    }

    // MARK: Çizim

    private func brightPixels(_ rep: NSBitmapImageRep, columns: Range<Int>) -> Int {
        var count = 0
        for x in columns where x >= 0 && x < rep.pixelsWide {
            for y in 0..<rep.pixelsHigh {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.alphaComponent > 0.5 else { continue }
                if color.redComponent + color.greenComponent + color.blueComponent > 0.9 { count += 1 }
            }
        }
        return count
    }

    func testTwoEarLayoutStaysInsideThePillAtRealSize() throws {
        let notched = LiveActivityLayout.metrics(safeAreaTop: 32, screenWidth: 1512, leftAreaWidth: 660, rightAreaWidth: 660)
        let flat = LiveActivityLayout.metrics(safeAreaTop: 0, screenWidth: 1440, leftAreaWidth: nil, rightAreaWidth: nil)
        let trailings: [LiveActivityTrailing] = [
            .text("%100"), .ring(progress: 0.92, label: "%92"), .countdown(to: Date().addingTimeInterval(3_725)),
            .waveform(isPlaying: true), .symbol("infinity"),
            .twoLine("Edit", "AReallyLongFileNameThatMustTruncate.swift"), .text("Çok uzun bir durum metni")
        ]
        for metrics in [notched, flat] {
            let size = NSSize(width: metrics.windowSize.width, height: metrics.windowSize.height)
            let inset = Int(LiveActivityLayout.hoverInsetX)
            let ear = Int(metrics.earWidth) + inset
            let notchEnd = ear + Int(metrics.notchWidth)
            for (index, trailing) in trailings.enumerated() {
                let first = activity("p", priority: 30, trailing: trailing)
                let second = activity("s", kind: .timers, priority: 20, trailing: trailings[(index + 1) % trailings.count])
                let rep = try renderTestBitmap(
                    AnyView(LiveActivityPill(activity: first, secondary: second, expanded: true, metrics: metrics)
                        .background(Color.gray.opacity(0.2))),
                    size: size, scale: 1, appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2
                )
                let label = "\(metrics.hasNotch ? "notch" : "flat") \(trailing)"
                XCTAssertGreaterThan(brightPixels(rep, columns: inset..<ear), 0, "Sol kulakçık boş: \(label)")
                XCTAssertGreaterThan(brightPixels(rep, columns: (notchEnd + 1)..<rep.pixelsWide), 0, "Sağ kulakçık boş: \(label)")
                XCTAssertEqual(brightPixels(rep, columns: (ear + 2)..<(notchEnd - 2)), 0, "İçerik çentik bölgesine taştı: \(label)")
                XCTAssertEqual(brightPixels(rep, columns: inset..<(inset + 6)), 0, "Sol kenarda kırpılma: \(label)")
                XCTAssertEqual(brightPixels(rep, columns: (rep.pixelsWide - inset - 6)..<(rep.pixelsWide - inset)), 0, "Sağ kenarda kırpılma: \(label)")
                XCTAssertEqual(brightPixels(rep, columns: 0..<inset), 0, "Hap dışına taştı: \(label)")
                XCTAssertEqual(brightPixels(rep, columns: (rep.pixelsWide - inset)..<rep.pixelsWide), 0, "Hap dışına taştı: \(label)")
            }
        }
    }

    func testPairHitTestingPicksEachSide() {
        let model = LiveActivityPresentationModel()
        model.activity = activity("p")
        model.secondary = activity("s", kind: .timers)
        XCTAssertEqual(model.activity(on: .leading)?.id, "p")
        XCTAssertEqual(model.activity(on: .trailing)?.id, "s")
        model.hoveredSide = .trailing
        XCTAssertEqual(model.cardActivity?.id, "s")
        model.secondary = nil
        XCTAssertEqual(model.cardActivity?.id, "p", "Tek aktivitede kart birincili gösterir")
    }
}
