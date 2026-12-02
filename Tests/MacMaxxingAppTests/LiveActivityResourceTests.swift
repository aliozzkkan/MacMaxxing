import AppKit
import MacMaxxingCore
import SwiftUI
@testable import MacMaxxingApp
import XCTest

/// Yoğun kaynak uyarısının saf karar mantığı: süreç → uygulama eşlemesi, işlemci yüzdesi,
/// süreklilik, bellek eşiği ve tekrar bekleme süresi.
@MainActor
final class LiveActivityResourceTests: LocalizedTestCase {
    private typealias Tracker = ResourceHogTracker
    private let gb: UInt64 = 1_073_741_824

    private func usage(_ key: String, cpu: Double, memory: UInt64 = 200 * 1_048_576) -> Tracker.AppUsage {
        Tracker.AppUsage(bundlePath: key, name: key, cpuSeconds: cpu, footprintBytes: memory)
    }

    func testHelperProcessesMapToOutermostApp() {
        XCTAssertEqual(
            Tracker.bundlePath(forExecutable: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/1/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"),
            "/Applications/Google Chrome.app")
        XCTAssertEqual(Tracker.bundlePath(forExecutable: "/Applications/Xcode.app/Contents/MacOS/Xcode"), "/Applications/Xcode.app")
        XCTAssertNil(Tracker.bundlePath(forExecutable: "/usr/libexec/logd"))
        XCTAssertEqual(Tracker.bundlePath(forExecutable: "/opt/homebrew/bin/ffmpeg"), "/opt/homebrew/bin/ffmpeg",
                       "Paket dışındaki araçlar kendi adıyla sayılır")
        XCTAssertEqual(Tracker.displayName(forPath: "/opt/homebrew/bin/ffmpeg"), "ffmpeg")
        XCTAssertEqual(Tracker.displayName(forPath: "/Applications/Google Chrome.app"), "Google Chrome")
        XCTAssertNil(Tracker.bundlePath(forExecutable: "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock"),
                     "Sistem uygulamaları kullanıcıya uyarı olarak gösterilmez")
    }

    func testSustainedHighCPUAlertsOnceAfterTwoMinutes() {
        var tracker = Tracker(physicalMemory: 16 * gb)
        let start = Date(timeIntervalSince1970: 0)
        XCTAssertNil(tracker.ingest([usage("A", cpu: 0)], now: start))
        // 15 sn'de 15 sn işlemci = %100 (bir çekirdek).
        var cpu = 0.0
        var alert: Tracker.Alert?
        for step in 1...7 {
            cpu += 15
            alert = tracker.ingest([usage("A", cpu: cpu)], now: start.addingTimeInterval(Double(step) * 15))
            if step < 8, alert != nil { break }
        }
        XCTAssertNil(alert, "105 sn henüz iki dakika değil")
        cpu += 15
        alert = tracker.ingest([usage("A", cpu: cpu)], now: start.addingTimeInterval(120))
        XCTAssertEqual(alert?.reason, .cpu)
        XCTAssertEqual(alert?.cpuPercent ?? 0, 100, accuracy: 0.5)
        XCTAssertEqual(alert?.duration ?? 0, 120, accuracy: 0.5)
        cpu += 15
        XCTAssertNil(tracker.ingest([usage("A", cpu: cpu)], now: start.addingTimeInterval(135)), "Bekleme süresi içinde tekrar yok")
    }

    func testCPUDipResetsStreak() {
        var tracker = Tracker(physicalMemory: 16 * gb)
        let start = Date(timeIntervalSince1970: 0)
        _ = tracker.ingest([usage("A", cpu: 0)], now: start)
        _ = tracker.ingest([usage("A", cpu: 60)], now: start.addingTimeInterval(60))
        _ = tracker.ingest([usage("A", cpu: 61)], now: start.addingTimeInterval(75))   // düşük
        let alert = tracker.ingest([usage("A", cpu: 121)], now: start.addingTimeInterval(135))
        XCTAssertNil(alert, "Düşüşten sonra sayaç baştan başlar")
    }

    func testMemoryThresholdUsesQuarterOfRAMAndMinimum() {
        XCTAssertEqual(Tracker(physicalMemory: 16 * gb).memoryThreshold, 4 * gb)
        XCTAssertEqual(Tracker(physicalMemory: 8 * gb).memoryThreshold, 3 * gb, "Küçük RAM'de en az 3 GB")
        var tracker = Tracker(physicalMemory: 16 * gb)
        let now = Date(timeIntervalSince1970: 0)
        XCTAssertNil(tracker.ingest([usage("A", cpu: 0, memory: 3 * gb)], now: now))
        let alert = tracker.ingest([usage("A", cpu: 0, memory: 5 * gb)], now: now.addingTimeInterval(15))
        XCTAssertEqual(alert?.reason, .memory)
        XCTAssertEqual(alert?.footprintBytes, 5 * gb)
    }

    func testMemoryRepeatsOnlyAfterGrowthOrRelaunch() {
        var tracker = Tracker(physicalMemory: 16 * gb)
        let now = Date(timeIntervalSince1970: 0)
        XCTAssertNotNil(tracker.ingest([usage("A", cpu: 0, memory: 6 * gb)], now: now))
        XCTAssertNil(tracker.ingest([usage("A", cpu: 0, memory: 7 * gb)], now: now.addingTimeInterval(3 * 3600)),
                     "Büyüme 1,5 katın altında: tekrar uyarı yok")
        XCTAssertNotNil(tracker.ingest([usage("A", cpu: 0, memory: 9 * gb)], now: now.addingTimeInterval(3 * 3600 + 15)))
        XCTAssertNil(tracker.ingest([], now: now.addingTimeInterval(4 * 3600)))
        XCTAssertNotNil(tracker.ingest([usage("A", cpu: 0, memory: 5 * gb)], now: now.addingTimeInterval(4 * 3600 + 15)),
                        "Yeniden açılan uygulama baştan değerlendirilir")
    }

    func testCPUCooldownExpiresAfterThirtyMinutes() {
        var tracker = Tracker(physicalMemory: 16 * gb)
        var now = Date(timeIntervalSince1970: 0)
        var cpu = 0.0
        var alerts = 0
        _ = tracker.ingest([usage("A", cpu: cpu)], now: now)
        for _ in 0..<(40 * 4) {
            now = now.addingTimeInterval(15); cpu += 15
            if tracker.ingest([usage("A", cpu: cpu)], now: now) != nil { alerts += 1 }
        }
        XCTAssertEqual(alerts, 2, "40 dakikalık sürekli yükte 2. dakikada ve 30 dk sonra")
    }

    func testRelaunchedAppDoesNotProduceNegativeCPU() {
        var tracker = Tracker(physicalMemory: 16 * gb)
        let now = Date(timeIntervalSince1970: 0)
        _ = tracker.ingest([usage("A", cpu: 500)], now: now)
        XCTAssertNil(tracker.ingest([usage("A", cpu: 1)], now: now.addingTimeInterval(15)))
    }

    func testActivityTextAndKind() {
        let alert = Tracker.Alert(bundlePath: "/Applications/A.app", name: "Örnek", reason: .cpu,
                                  cpuPercent: 182, footprintBytes: 2 * gb, duration: 150)
        let activity = LiveActivityResourceSource.activity(for: alert, icon: nil, now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(activity.kind, .resourceHogs)
        XCTAssertEqual(activity.trailing, .twoLine("Örnek", L10n.tr("%\(182) işlemci")))
        XCTAssertEqual(activity.expiresAt, Date(timeIntervalSince1970: LiveActivityResourceSource.alertDuration))
        XCTAssertFalse(activity.detailLines.isEmpty)
    }

    // MARK: Çizim

    private let notchMetrics = LiveActivityMetrics(notchWidth: 192, height: 40, earWidth: LiveActivityLayout.earWidth, hasNotch: true)

    private func brightPixels(_ rep: NSBitmapImageRep, columns: Range<Int>) -> Int {
        var count = 0
        for x in columns where x >= 0 && x < rep.pixelsWide {
            for y in 0..<rep.pixelsHigh {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if c.alphaComponent > 0.5, c.redComponent + c.greenComponent + c.blueComponent > 1.2 { count += 1 }
            }
        }
        return count
    }

    /// Uzun uygulama adı ve iki uyarı türü kulakçıklara sığar, çentiğe taşmaz; kart satırları çizilir.
    func testResourcePillAndCardRenderInsideEars() throws {
        let icon = NSWorkspace.shared.icon(forFile: "/System/Applications/Utilities/Activity Monitor.app")
        let alerts = [
            ResourceHogTracker.Alert(bundlePath: "/A.app", name: "Microsoft Edge Helper Uzun Ad", reason: .cpu,
                                     cpuPercent: 447, footprintBytes: 5 * gb, duration: 180),
            ResourceHogTracker.Alert(bundlePath: "/B.app", name: "ffmpeg", reason: .memory,
                                     cpuPercent: 12, footprintBytes: 6 * gb, duration: 0)
        ]
        let size = NSSize(width: notchMetrics.windowSize.width, height: notchMetrics.windowSize.height)
        let inset = Int(LiveActivityLayout.hoverInsetX)
        let ear = Int(notchMetrics.earWidth) + inset
        let notchEnd = ear + Int(notchMetrics.notchWidth)
        for (index, alert) in alerts.enumerated() {
            let activity = LiveActivityResourceSource.activity(for: alert, icon: icon, now: Date())
            let rep = try renderTestBitmap(
                AnyView(LiveActivityPill(activity: activity, expanded: true, metrics: notchMetrics)),
                size: size, scale: 2, appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2
            )
            let scaled = { (v: Int) in v * 2 }
            XCTAssertGreaterThan(brightPixels(rep, columns: scaled(notchEnd + 1)..<rep.pixelsWide), 0)
            XCTAssertEqual(brightPixels(rep, columns: scaled(ear + 8)..<scaled(notchEnd - 8)), 0, "Çentiğe taştı")
            XCTAssertEqual(brightPixels(rep, columns: (rep.pixelsWide - scaled(inset + 6))..<(rep.pixelsWide - scaled(inset))), 0, "Sağda kırpıldı")
            try save(rep, name: "resource-pill-\(index)")

            let model = LiveActivityPresentationModel()
            model.activity = activity
            let card = try renderTestBitmap(
                AnyView(LiveActivityAgentCard(model: model)),
                size: NSSize(width: LiveActivityAgentCard.width, height: LiveActivityAgentCard.height(for: activity)),
                scale: 2, appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2
            )
            XCTAssertGreaterThan(brightPixels(card, columns: 0..<card.pixelsWide), 0)
            try save(card, name: "resource-card-\(index)")
        }
    }

    private func save(_ rep: NSBitmapImageRep, name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["LIVE_PREVIEW_DIR"],
              let data = rep.representation(using: .png, properties: [:]) else { return }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }
}
