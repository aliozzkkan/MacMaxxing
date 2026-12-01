import AppKit
import CryptoKit
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetFoundation
import MacMaxxingWidgetRuntime
import SonyHeadphonesKit
import SwiftUI
import XCTest

/// Visual design audit: renders every bundled/migration package as tiles (declared sizes) and as detail,
/// with realistic mock capability data. Runs only when MACMAXXING_VISUAL_AUDIT_DIR is set; MACMAXXING_VISUAL_AUDIT_ONLY=id,id limits it to those short ids.
@MainActor
final class VisualAuditRenderingTests: LocalizedTestCase {
    private static let auditSizes = ["1x1", "2x1", "2x2", "3x2", "3x3", "4x3", "4x4"]
    private static let detailSize = NSSize(width: 600, height: CGFloat(NotchPanelLayout.dashboardPopupHeight))

    private var outputDirectory: URL!
    private var notes: [String] = []
    private var unsupported: [String] = []
    private var written = 0

    // MARK: Test

    func testRenderVisualAudit() async throws {
        guard let path = ProcessInfo.processInfo.environment["MACMAXXING_VISUAL_AUDIT_DIR"], !path.isEmpty else {
            throw XCTSkip("MACMAXXING_VISUAL_AUDIT_DIR is not set")
        }
        outputDirectory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        // Native detail pages follow the audit language too (LocalizedTestCase pins tr).
        var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments["AppleLanguages"] = [Self.auditLanguage]
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)

        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var envelopes: [WidgetPackageEnvelope] = []
        for folder in ["Resources/BundledWidgets", "Resources/MigrationWidgets"] {
            let dir = root.appendingPathComponent(folder)
            let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "mxwidget" }
            for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard case .v2(let envelope) = try WidgetPackageDocument.decode(Data(contentsOf: file)) else {
                    notes.append("\(file.lastPathComponent): not a v2 envelope")
                    continue
                }
                envelopes.append(envelope)
            }
        }
        // MACMAXXING_VISUAL_AUDIT_ONLY="keep-awake,system-health" renders only those short ids.
        let only = Set((ProcessInfo.processInfo.environment["MACMAXXING_VISUAL_AUDIT_ONLY"] ?? "")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        if only.isEmpty {
            XCTAssertEqual(envelopes.count, 35)
        } else {
            envelopes = envelopes.filter { only.contains($0.manifest.id.rawValue.replacingOccurrences(of: "app.macmaxxing.", with: "")) }
            XCTAssertFalse(envelopes.isEmpty, "MACMAXXING_VISUAL_AUDIT_ONLY matched no package")
        }

        let mocks = try Self.mockData(now: Date())
        for envelope in envelopes {
            let id = envelope.manifest.id.rawValue
            let short = id.replacingOccurrences(of: "app.macmaxxing.", with: "")
            let model = await runningModel(envelope, capabilities: mocks)
            if case .object(let state) = model.state, state.keys.filter({ $0 != "settings" }).isEmpty {
                notes.append("\(short): script produced no state (empty); tiles render with settings only")
            }

            let declared = Set(envelope.manifest.presentation.allowedSizes.map(\.rawValue))
            let missing = Self.auditSizes.filter { !declared.contains($0) }
            unsupported.append("\(short): " + (missing.isEmpty ? "-" : missing.joined(separator: ", ")))
            for sizeName in Self.auditSizes where declared.contains(sizeName) {
                guard let size = AppWidgetSize(rawValue: sizeName) else { continue }
                try renderTile(model, size: size, name: "tile-\(short)-\(sizeName)")
            }

            if let detail = try nativeDetail(for: id) {
                try save(try renderTestBitmap(AnyView(detail.environment(\.colorScheme, .dark)), size: Self.detailSize), name: "detail-\(short)")
            } else {
                notes.append("\(short): no native detail, recipe detail rendered")
                let tile = PackageWidgetTile(model: model, size: .fourByFour, surface: .detail,
                                             onAction: { _, _ in }, onOpenDetails: {}, onClose: {})
                let view = ZStack { Color.black; tile }
                try save(try renderTestBitmap(AnyView(view.environment(\.colorScheme, .dark)), size: Self.detailSize), name: "detail-\(short)")
            }
        }

        try unsupported.joined(separator: "\n").appending("\n").write(to: outputDirectory.appendingPathComponent("unsupported.txt"), atomically: true, encoding: .utf8)
        try (notes.joined(separator: "\n") + "\n").write(to: outputDirectory.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        print("VISUAL_AUDIT wrote \(written) PNGs")
    }

    // MARK: Rendering

    private func renderTile(_ model: PackageTileModel, size: AppWidgetSize, name: String) throws {
        let span = WidgetGridLayout.span(for: size)
        let unit = CGFloat(NotchPanelLayout.dashboardGridRowHeight)
        let gap = CGFloat(NotchPanelLayout.dashboardGridRowSpacing)
        let frame = NSSize(
            width: CGFloat(span.columns) * unit + CGFloat(max(0, span.columns - 1)) * gap,
            height: CGFloat(span.rows) * unit + CGFloat(max(0, span.rows - 1)) * gap
        )
        let margin: CGFloat = 12
        let tile = PackageWidgetTile(model: model, size: size, surface: .card, onAction: { _, _ in }, onOpenDetails: {})
            .frame(width: frame.width, height: frame.height)
            .padding(margin)
            .background(Color.black)
            .environment(\.colorScheme, .dark)
            .environment(\.widgetContentResolver, AuditContentResolver())
        let image = try renderTestBitmap(AnyView(tile), size: NSSize(width: frame.width + 2 * margin, height: frame.height + 2 * margin))
        try save(image, name: name)
    }

    private func save(_ image: NSBitmapImageRep, name: String) throws {
        let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
        try data.write(to: outputDirectory.appendingPathComponent("\(name).png"), options: .atomic)
        written += 1
    }

    // MARK: Runtime

    private func runningModel(_ envelope: WidgetPackageEnvelope, capabilities: [String: JSONValue]) async -> PackageTileModel {
        let settings = PackageWidgetSettings.resolved(manifest: envelope.manifest, stored: nil)
        let runtime = WidgetScriptRuntime(
            envelope: envelope,
            instance: WidgetInstanceID(pageID: UUID(), widget: .package(envelope.manifest.id)),
            settings: settings,
            bridge: AuditBridge(data: capabilities),
            trust: .official,
            log: { _ in }
        )
        let box = StateBox()
        let collector = Task { for await update in runtime.updates { box.set(update.state) } }
        await runtime.start()
        try? await Task.sleep(nanoseconds: 700_000_000)
        await runtime.stop()
        collector.cancel()
        let presentation = PackageWidgetLocale.presentation(of: envelope, languages: [Self.auditLanguage])
        return PackageTileModel(
            title: presentation.title,
            symbol: presentation.systemImageName,
            accent: PackageWidgetAccent.role(for: presentation),
            envelope: envelope,
            state: PackageWidgetSettings.mirroring(settings, into: box.value),
            status: .running,
            locale: PackageWidgetLocale.select(from: envelope.locales, languages: [Self.auditLanguage])
        )
    }

    /// System Health readings in the audit language (the real app builds these with L10n).
    static func healthMockRows() -> [OfficialWidgetRow] {
        let pct = { (value: Int) in loc("%\(value)", "\(value)%") }
        return [
            OfficialWidgetRow(id: "cpu", title: "CPU", value: pct(38), detail: "Load Avg: 1.84, 2.01, 1.92", utilizationPercent: 38),
            OfficialWidgetRow(id: "memory", title: loc("Bellek", "Memory"), value: pct(67),
                              detail: loc("17 GB kullanımda (2 GB sabit), 7 GB boş.", "17 GB used (2 GB wired), 7 GB free."), utilizationPercent: 67),
            OfficialWidgetRow(id: "gpu", title: "GPU", value: pct(18), detail: loc("Apple grafik birimi", "Apple graphics unit"), utilizationPercent: 18),
            OfficialWidgetRow(id: "disk", title: "Disk", value: pct(72), detail: loc("142 GB boş", "142 GB free"), utilizationPercent: 72),
            OfficialWidgetRow(id: "network", title: loc("Ağ", "Network"), value: loc("↓ 8,4 MB/sn", "↓ 8.4 MB/s"), detail: loc("↑ 1,2 MB/sn", "↑ 1.2 MB/s")),
            OfficialWidgetRow(id: "thermal", title: loc("Termal durum", "Thermal state"), value: "Normal", detail: loc("Sistem rahat çalışıyor", "System is running comfortably")),
            OfficialWidgetRow(id: "uptime", title: loc("Çalışma süresi", "Uptime"), value: loc("3 gün 7 sa", "3 d 7 hr"), detail: loc("Son yeniden başlatmadan beri", "Since last restart"))
        ]
    }

    /// MACMAXXING_VISUAL_AUDIT_LANG picks the package language (default tr).
    static func loc(_ tr: String, _ en: String) -> String { auditLanguage == "en" ? en : tr }

    private static var auditLanguage: String {
        ProcessInfo.processInfo.environment["MACMAXXING_VISUAL_AUDIT_LANG"].flatMap { $0.isEmpty ? nil : $0 } ?? "tr"
    }

    // MARK: Mock capability data

    private static func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    private static func mockData(now: Date) throws -> [String: JSONValue] {
        let t = now.timeIntervalSince1970
        func at(_ offset: Double) -> Double { t + offset }
        let hm = DateFormatter()
        hm.dateFormat = "HH:mm"
        func range(_ start: Double, _ minutes: Double) -> String {
            hm.string(from: Date(timeIntervalSince1970: start)) + " \u{2013} " + hm.string(from: Date(timeIntervalSince1970: start + minutes * 60))
        }
        func event(_ id: String, _ title: String, startIn: Double, minutes: Double, service: String?, url: String?) -> String {
            let start = at(startIn * 60)
            let end = start + minutes * 60
            var s = "{\"id\":\"\(id)\",\"title\":\"\(title)\",\"start\":\(start),\"end\":\(end),\"timeRange\":\"\(range(start, minutes))\""
            if let service { s += ",\"service\":\"\(service)\"" }
            if let url { s += ",\"meetingURL\":\"\(url)\"" }
            return s + "}"
        }
        let events = [
            event("e1", "Haftalık senkron", startIn: 12, minutes: 30, service: "Google Meet", url: "https://meet.google.com/abc-defg-hij"),
            event("e2", "Tasarım incelemesi", startIn: 95, minutes: 45, service: "Zoom", url: "https://zoom.us/j/123"),
            event("e3", "Müşteri görüşmesi", startIn: 180, minutes: 60, service: "Microsoft Teams", url: "https://teams.microsoft.com/l/1"),
            event("e4", "Sprint planlama", startIn: 270, minutes: 60, service: nil, url: nil),
            event("e5", "Retro", startIn: 360, minutes: 30, service: nil, url: nil)
        ].joined(separator: ",")
        let calendar = try json("{\"status\":\"ok\",\"events\":[\(events)]}")

        var powerHistory: [String] = []
        for i in 0..<24 {
            powerHistory.append("{\"t\":\(at(Double(i - 24) * 10)),\"in\":\(30 + (i % 5) * 4),\"load\":\(12 + (i % 7) * 3)}")
        }
        let power = try json("""
        {"incomingW":34.2,"systemLoadW":21.6,"batteryWatts":12.6,"batteryPercent":78,"charging":true,"connected":true,
         "adapter":{"watts":96,"name":"96 W"},"adapterState":"fast","timeRemaining":"\(Self.loc("1 sa 20 dk sonra dolu", "1 hr 20 min until full"))",
         "flow":[{"label":"\(Self.loc("Giren", "Input"))","value":34.2},{"label":"\(Self.loc("Çıkan", "Output"))","value":21.6}],
         "history":[\(powerHistory.joined(separator: ","))],
         "insight":{"title":"\(Self.loc("Şarj oluyor", "Charging"))","detail":"\(Self.loc("Adaptör Mac'i besliyor ve pili dolduruyor.", "The adapter powers the Mac and charges the battery."))","level":"good","trend":"\(Self.loc("Son ölçümlerde artıyor", "Rising in recent readings"))"}}
        """)

        let healthRows = Self.healthMockRows()
        // Epoch-second timestamps two seconds apart, like the live sampler; the chart plots offsets from the first sample.
        // Typed in steps: as one closure expression the Xcode 26.3 type checker gives up (CI).
        let healthHistory: [SystemHealthCapability.Sample] = (0..<60).map { (index: Int) -> SystemHealthCapability.Sample in
            let step = Double(index)
            let time: Double = t - Double(60 - index) * 2
            let cpuWave: Double = 16 * sin(step / 5)
            let cpu: Int = Int(34 + cpuWave + Double((index * 7) % 6))
            let memoryWave: Int = Int(3 * sin(step / 9))
            let memory: Int = 64 + memoryWave + index / 20
            return SystemHealthCapability.Sample(time: time, cpu: cpu, memory: memory)
        }
        let health = SystemHealthCapability.value(
            for: OfficialWidgetSnapshot(primaryText: "CPU \(Self.loc("%38", "38%"))", secondaryText: "RAM \(Self.loc("%67", "67%")) · Normal", rows: healthRows),
            history: healthHistory
        )

        var data: [String: JSONValue] = [:]
        data["system.health"] = health
        data["power.metrics"] = power
        data["calendar.events"] = calendar
        data["ai.usage.snapshot"] = try json("""
        {"providers":[
         {"name":"Codex","metrics":[{"title":"\(Self.loc(Self.loc("Oturum", "Session"), "Session"))","utilization":33,"resetAt":\(at(2 * 3600 + 14 * 60))},{"title":"\(Self.loc(Self.loc("Haftalık", "Weekly"), "Weekly"))","utilization":3,"resetAt":\(at(6 * 86400))}]},
         {"name":"GitHub Copilot","metrics":[{"title":"\(Self.loc(Self.loc("Aylık", "Monthly"), "Monthly"))","utilization":48,"resetAt":\(at(12 * 86400))}]},
         {"name":"Claude","metrics":[{"title":"\(Self.loc(Self.loc("Oturum", "Session"), "Session"))","utilization":77,"resetAt":\(at(3600))},{"title":"\(Self.loc(Self.loc("Haftalık", "Weekly"), "Weekly"))","utilization":41,"resetAt":\(at(4 * 86400))}]},
         {"name":"Cursor","metrics":[{"title":"\(Self.loc(Self.loc("Aylık", "Monthly"), "Monthly"))","utilization":56,"resetAt":\(at(3 * 86400))}]}]}
        """)
        data["power.processes"] = try json("""
        {"items":[{"bundleID":"com.apple.WindowServer","name":"WindowServer","watts":5.0,"share":0.34},
         {"bundleID":"com.apple.dt.Xcode","name":"Xcode","watts":3.1,"share":0.21},
         {"bundleID":"com.tinyspeck.slackmacgap","name":"Slack","watts":1.2,"share":0.08},
         {"bundleID":"com.microsoft.edgemac","name":"Microsoft Edge","watts":0.8,"share":0.05},
         {"bundleID":"com.apple.trustd","name":"trustd","watts":0.2,"share":0.01},
         {"bundleID":"com.apple.Safari","name":"Safari","watts":0.6,"share":0.04}]}
        """)
        data["network.apps"] = try json("""
        {"totalDownBps":1572864,"totalUpBps":61440,"items":[
         {"id":"com.apple.Safari","name":"Safari","downBps":1258291,"upBps":40960,"totalIn":734003200,"totalOut":10485760},
         {"id":"com.spotify.client","name":"Spotify","downBps":204800,"upBps":2048,"totalIn":52428800,"totalOut":1048576},
         {"id":"com.tinyspeck.slackmacgap","name":"Slack","downBps":71680,"upBps":18432,"totalIn":8388608,"totalOut":2097152},
         {"id":"com.dropbox.client","name":"Dropbox","downBps":0,"upBps":512,"totalIn":1048576,"totalOut":314572800},
         {"id":"com.apple.mail","name":"Mail","downBps":2048,"upBps":0,"totalIn":4194304,"totalOut":65536}]}
        """)
        data["network.control"] = try json("""
        {"engine":"needsApproval","rules":{"com.dropbox.client":{"blocked":true},"com.spotify.client":{"blocked":false,"limitKBps":1024}},"blockCount":1,"limitCount":1}
        """)
        data["camera.studio"] = try json("{\"permission\":\"authorized\",\"recording\":false}")
        data["clipboard.history.list"] = try json("""
        {"items":[{"id":"c1","kind":"link","title":"https://appnor.io/notlar","detail":"Safari"},
         {"id":"c2","kind":"text","title":"Tasarım toplantısı notları","detail":"Notlar","pinned":true},
         {"id":"c3","kind":"file","title":"Rapor-Q3.pdf","detail":"Finder"},
         {"id":"c4","kind":"text","title":"npm run build && swift test","detail":"Terminal"},
         {"id":"c5","kind":"image","title":"Ekran Resmi 2026-10-26","detail":"Önizleme","image":"h_shot3"},
         {"id":"c6","kind":"text","title":"Merhaba, yarın görüşelim.","detail":"Mesajlar"},
         {"id":"c7","kind":"link","title":"https://github.com/appnor/macmaxxing/pull/412","detail":"Chrome"},
         {"id":"c8","kind":"text","title":"Fatura no: 2026-10-0412","detail":"Notlar"},
         {"id":"c9","kind":"file","title":"logo@2x.png","detail":"Finder"},
         {"id":"c10","kind":"text","title":"Yarın 14:00 toplantı bağlantısı","detail":"Takvim"}]}
        """)
        data["power.metrics.snapshot"] = power
        data["devices.batteries"] = try json("""
        {"status":"ok","summary":"4 bağlı cihaz","caption":"Magic Mouse %12",
         "devices":[{"name":"AirPods Pro","percent":72,"valueText":"%72"},{"name":"Magic Mouse","percent":12,"valueText":"%12","note":"Düşük pil"},
          {"name":"Magic Keyboard","percent":45,"valueText":"%45"},{"name":"MX Master","percent":88,"valueText":"%88"}]}
        """)
        data["files.shelf"] = try json("""
        {"items":[{"id":"f1","name":"Sunum.key","kind":"file","size":18874368},{"id":"f2","name":"Fatura-Ekim.pdf","kind":"file","size":482304},
         {"id":"f3","name":"https://appnor.io","kind":"link"},{"id":"f4","name":"Taslak metin","kind":"text"},{"id":"f5","name":"logo@2x.png","kind":"file","size":96256}]}
        """)
        data["github.notifications"] = try json("""
        {"status":"ok","unread":12,
         "items":[{"id":"n1","title":"Fix tile clipping on 2x1","repo":"appnor/macmaxxing","reasonLabel":"İnceleme"},
          {"id":"n2","title":"Widget platform v1.2.0","repo":"appnor/macmaxxing","reasonLabel":"Mention"},
          {"id":"n3","title":"CI failed on main","repo":"appnor/catalog","reasonLabel":"CI"},
          {"id":"n4","title":"Add Korean locale","repo":"appnor/catalog","reasonLabel":"Atama"}],
         "reasons":[{"label":"İnceleme","count":4},{"label":"Mention","count":3},{"label":"CI","count":2},{"label":"Diğer","count":3}]}
        """)
        let hourlyWeather = (0..<12).map { index in
            "{\"t\":\(Int(now.timeIntervalSince1970) + index * 3600),\"hour\":\"\(String(format: "%02d", (13 + index) % 24))\",\"temperature\":\(21 - index / 2),\"symbol\":\"\(["cloud.sun", "cloud.rain", "sun.max"][index % 3])\",\"code\":\([2, 61, 0][index % 3])}"
        }.joined(separator: ",")
        data["weather.current"] = try json("""
        {"status":"ok","place":"İstanbul","units":"metric","temperature":21,"feelsLike":18,"windSpeed":14,"humidity":58,"code":2,"symbol":"cloud.sun","condition":"Parçalı bulutlu","group":"cloudy","isDay":true,"high":24,"low":15,"fetchedAt":\(Int(now.timeIntervalSince1970)),"isStale":false,"hourly":[\(hourlyWeather)]}
        """)
        data["focus.timer"] = try json("""
        {"phase":"focus","runState":"running","remainingSeconds":900,"totalSeconds":1500,"endsAt":\(at(900)),"completedInCycle":2,"completedToday":3,"minutesToday":75,"hourly":[{"label":"09","value":2},{"label":"10","value":0},{"label":"11","value":1}],"config":{"focusMinutes":25,"shortBreakMinutes":5,"longBreakMinutes":15,"sessionsBeforeLongBreak":4,"autoStartBreaks":true,"notifications":true}}
        """)
        data["network.health"] = try json("""
        {"status":"good","statusText":"Bağlantı iyi","pingMs":18,"loss":0,"download":412,"measuredText":"5 dk önce","isTesting":false}
        """)
        // MACMAXXING_VISUAL_AUDIT_AWAKE=idle|indefinite renders Keep Awake in its other states.
        switch ProcessInfo.processInfo.environment["MACMAXXING_VISUAL_AUDIT_AWAKE"] {
        case "idle": data["system.awake"] = try json("{\"active\":false}")
        case "indefinite": data["system.awake"] = try json("{\"active\":true,\"mode\":\"indefinite\"}")
        default: data["system.awake"] = try json("{\"active\":true,\"mode\":\"timed\",\"endsAt\":\(at(1800)),\"remainingSeconds\":1800}")
        }
        data["system.localServers"] = try json("""
        {"status":"ok","summary":"6 sunucu","caption":"node :3000","total":6,"items":[
         {"id":"s1","process":"node","port":3000,"scope":"Yerel","pid":4012,"address":"127.0.0.1","purpose":"Geliştirme sunucusu","protocolHint":"HTTP","cwdName":"macmaxxing-site"},
         {"id":"s2","process":"postgres","port":5432,"scope":"Yerel","pid":812,"address":"127.0.0.1","purpose":"Veritabanı","protocolHint":"TCP"},
         {"id":"s3","process":"redis-server","port":6379,"scope":"Ağ","pid":830,"address":"*","purpose":"Önbellek","protocolHint":"TCP"},
         {"id":"s4","process":"python3","port":8000,"scope":"Yerel","pid":5120,"address":"127.0.0.1","purpose":"Geliştirme sunucusu","protocolHint":"HTTP","cwdName":"api"},
         {"id":"s5","process":"ollama","port":11434,"scope":"Yerel","pid":901,"address":"127.0.0.1","purpose":"Yerel model","protocolHint":"HTTP"},
         {"id":"s6","process":"node","port":5173,"scope":"Yerel","pid":4100,"address":"127.0.0.1","purpose":"Vite","protocolHint":"HTTP","cwdName":"dashboard"}]}
        """)
        data["media.nowPlaying"] = try json("""
        {"state":"playing","title":"Gece Yarısı","artist":"Sanatçı Adı","album":"Albüm Adı","appName":"Müzik","artwork":"",
         "elapsed":83,"duration":241,"rate":1,"at":\(t),"sourceURL":"https://music.apple.com/x",
         "queue":[{"title":"Sonraki Parça","artist":"Sanatçı Adı"},{"title":"Üçüncü Parça","artist":"Başka Sanatçı"},{"title":"Dördüncü Parça","artist":"Sanatçı Adı"}]}
        """)
        data["reminders.list"] = try json("""
        {"status":"ok","items":[{"title":"Faturayı öde","dueText":"Bugün","priority":"high","priorityLabel":"Yüksek"},
         {"title":"Raporu gönder","dueText":"14:00","priority":"medium","priorityLabel":"Orta"},
         {"title":"Süt al","dueText":"Bugün","priority":"none","priorityLabel":"Yok"},
         {"title":"Diş randevusu","dueText":"Tarihsiz","priority":"low","priorityLabel":"Düşük"}]}
        """)
        data["screenshots.history"] = try json("""
        {"scanStatus":"ok","items":[
         {"id":"p1","name":"Ekran Resmi 2026-10-26 10.14.png","thumbnail":"h_shot1","file":"h_file1","modifiedAt":\(at(-600))},
         {"id":"p2","name":"Ekran Resmi 2026-10-26 09.02.png","thumbnail":"h_shot2","file":"h_file2","modifiedAt":\(at(-4000))},
         {"id":"p3","name":"Ekran Resmi 2026-10-25 17.40.png","thumbnail":"h_shot3","file":"h_file3","modifiedAt":\(at(-60000))},
         {"id":"p4","name":"Ekran Resmi 2026-10-25 11.20.png","thumbnail":"h_shot4","file":"h_file4","modifiedAt":\(at(-70000))},
         {"id":"p5","name":"Ekran Resmi 2026-10-23 16.05.png","thumbnail":"h_shot5","file":"h_file5","modifiedAt":\(at(-250000))},
         {"id":"p6","name":"Ekran Resmi 2026-10-22 13.31.png","thumbnail":"h_shot6","file":"h_file6","modifiedAt":\(at(-330000))},
         {"id":"p7","name":"Ekran Resmi 2026-10-21 09.48.png","thumbnail":"h_shot7","file":"h_file7","modifiedAt":\(at(-700000))},
         {"id":"p8","name":"Ekran Resmi 2026-10-20 18.12.png","thumbnail":"h_shot8","file":"h_file8","modifiedAt":\(at(-900000))},
         {"id":"p9","name":"Ekran Resmi 2026-10-19 10.05.png","thumbnail":"h_shot9","file":"h_file9","modifiedAt":\(at(-1000000))},
         {"id":"p10","name":"Ekran Resmi 2026-10-18 15.40.png","thumbnail":"h_shot10","file":"h_file10","modifiedAt":\(at(-1100000))},
         {"id":"p11","name":"Ekran Resmi 2026-10-17 12.20.png","thumbnail":"h_shot11","file":"h_file11","modifiedAt":\(at(-1200000))},
         {"id":"p12","name":"Ekran Resmi 2026-10-16 09.15.png","thumbnail":"h_shot12","file":"h_file12","modifiedAt":\(at(-1300000))}]}
        """)
        data["secure.shelf.state"] = try json("{\"locked\":false,\"itemCount\":5}")
        data["secure.shelf.list"] = try json("""
        {"items":[{"id":"a","name":"Pasaport.pdf","kind":"file"},{"id":"b","name":"Not: Wi-Fi parolası","kind":"note"},
         {"id":"c","name":"kimlik.png","kind":"image"},{"id":"d","name":"Sözleşme.pdf","kind":"file"},{"id":"e","name":"API anahtarları","kind":"note"}]}
        """)
        data["sony.headphones"] = try json("""
        {"connection":"connected","deviceName":"WH-1000XM6","battery":{"level":76,"charging":false},"noiseControl":"noiseCancelling","ambientLevel":12,
         "devices":[{"id":"AA","name":"MacBook Pro","active":true},{"id":"BB","name":"iPhone","active":false}]}
        """)
        data["system.controls"] = try json("{\"volume\":62,\"muted\":false}")
        data["teleprompter"] = try json("{\"wordCount\":128,\"preview\":\"Merhaba, bugün size yeni sürümü tanıtacağım…\",\"running\":false,\"finished\":false}")
        data["system.timeMachine"] = try json("""
        {"status":"ok","summary":"3 sa önce","caption":"Son yedekleme","statusText":"Hazır","lastBackup":\(at(-10800)),"lastBackupText":"3 sa önce",
         "nextBackup":\(at(3000)),"destination":"Yedek Diski"}
        """)
        // MACMAXXING_VISUAL_AUDIT_VIDEO=idle|finished|failed renders Video Downloader in its other states.
        switch ProcessInfo.processInfo.environment["MACMAXXING_VISUAL_AUDIT_VIDEO"] {
        case "idle": data["video.download"] = try json("""
            {"state":"idle","progress":0,"title":"","message":"Video bağlantısını buraya bırak","lastFile":""}
            """)
        case "finished": data["video.download"] = try json("""
            {"state":"finished","progress":100,"title":"Örnek video","message":"İndirme tamamlandı","lastFile":"/Users/test/Downloads/Örnek video.mp4"}
            """)
        case "failed": data["video.download"] = try json("""
            {"state":"failed","progress":0,"title":"","message":"Bağlantı desteklenmiyor","lastFile":""}
            """)
        default: data["video.download"] = try json("""
            {"state":"downloading","progress":42,"title":"Örnek video","message":"Video indiriliyor","lastFile":""}
            """)
        }
        return data
    }

    // MARK: Native details (sample models copied from the *DetailRenderingTests)

    private static let entry = OfficialDetailEntry(make: { _ in AnyView(EmptyView()) })
    private static let flushEntry = OfficialDetailEntry(contentInset: 0, make: { _ in AnyView(EmptyView()) })

    private func surface(_ entry: OfficialDetailEntry, _ content: some View) -> AnyView {
        let view = OfficialDetailSurface(entry: entry, content: AnyView(content))
            .frame(width: Self.detailSize.width, height: Self.detailSize.height)
        return AnyView(ZStack { Color.black; view })
    }

    private static func aiProvider(_ name: String, subtitle: String, quotas: [(String, Int, String, Double)], supplementary: (String, String)) -> AIUsageProviderGroup {
        let quotaRows = quotas.enumerated().map { index, quota in
            OfficialWidgetRow(
                id: "\(name)-\(index)", title: quota.0, value: "%\(quota.1) kaldı", detail: "Sıfırlanma: \(quota.2)",
                remainingPercent: quota.1, resetAfterSeconds: quota.3,
                aiUsageProviderID: AIUsageProviderID.provider(for: name)?.rawValue, metricTitle: quota.0
            )
        }
        return AIUsageProviderGroup(name: name, subtitle: subtitle, rows: quotaRows + [OfficialWidgetRow(id: "\(name)-supplementary", title: supplementary.0, value: supplementary.1)])
    }

    private static func powerLines() -> [PowerCenterProcessLine] {
        [
            PowerCenterProcessLine(title: "WindowServer", value: "~5.0 W", detail: Self.loc("%42.0 CPU", "42.0% CPU")),
            PowerCenterProcessLine(title: "Xcode", value: "~3.1 W", detail: Self.loc("%27.5 CPU", "27.5% CPU")),
            PowerCenterProcessLine(title: "Slack", value: "~1.2 W", detail: Self.loc("%9.0 CPU", "9.0% CPU")),
            PowerCenterProcessLine(title: "Microsoft Edge", value: "~0.8 W", detail: Self.loc("%6.1 CPU", "6.1% CPU")),
            PowerCenterProcessLine(title: "trustd", value: "~0.2 W", detail: Self.loc("%1.4 CPU", "1.4% CPU"))
        ]
    }

    private static func server(_ command: String, port: Int, address: String = "127.0.0.1") -> OfficialWidgetRow {
        let metadata = LocalServerMetadata(
            pid: 1_000 + port, address: address, port: port,
            commandLine: "/usr/local/bin/\(command) --serve", executablePath: "/usr/local/bin/\(command)",
            workingDirectory: "/Users/ali/Projects/\(command)", purpose: "Geliştirme sunucusu", protocolHint: "HTTP"
        )
        return OfficialWidgetRow(id: "\(metadata.pid)-\(port)", title: command, value: ":\(port)", localServer: metadata)
    }

    private func nativeDetail(for id: String) throws -> AnyView? {
        let now = Date()
        switch id {
        case "app.macmaxxing.system-health":
            let rows = Self.healthMockRows()
            return surface(Self.entry, SystemHealthDetailView(rows: rows, onClose: {}))
        case "app.macmaxxing.keep-awake":
            let idle = ProcessInfo.processInfo.environment["MACMAXXING_VISUAL_AUDIT_AWAKE"] == "idle"
            let timed = idle
                ? AwakeSessionStatus(isActive: false, mode: "timed")
                : AwakeSessionStatus(isActive: true, mode: "timed", remainingSeconds: 1_800, endsAt: now.addingTimeInterval(1_800))
            return surface(Self.flushEntry, AwakeControlDetailView(
                status: timed, options: AwakeOptions(), onClose: {}, onActivate: { _, _ in }, onDeactivate: {}, onConfigure: { _ in }, planDefaults: nil))
        case "app.macmaxxing.media":
            let snapshot = NowPlayingSnapshot(state: .playing, title: "Gece Yarısı", artist: "Sanatçı Adı", appName: "Müzik", albumTitle: "Albüm Adı", elapsedTime: 83, duration: 241, sourceURL: URL(string: "https://music.apple.com/x"))
            return surface(OfficialDetailEntry(accent: .pink, make: { _ in AnyView(EmptyView()) }),
                           NowPlayingDetailView(snapshot: snapshot, actions: WidgetDetailMediaActions(), onClose: {}))
        case "app.macmaxxing.ai-usage":
            let groups = [
                Self.aiProvider("Codex", subtitle: "Pro 5x",
                                quotas: [(Self.loc("Oturum", "Session"), 67, "2 sa 14 dk sonra", 2 * 3_600 + 14 * 60), (Self.loc("Haftalık", "Weekly"), 97, "6 gün sonra", 6 * 86_400), (Self.loc("Spark · Haftalık", "Spark · Weekly"), 97, "6 gün sonra", 6 * 86_400)],
                                supplementary: (Self.loc("Limit sıfırlama hakkı", "Limit reset credits"), Self.loc("0 adet", "0"))),
                Self.aiProvider("GitHub Copilot", subtitle: "Pro", quotas: [(Self.loc("Aylık", "Monthly"), 52, "12 gün sonra", 12 * 86_400)], supplementary: (Self.loc("Premium istekler", "Premium requests"), "145 / 300")),
                Self.aiProvider("Claude", subtitle: "Pro", quotas: [(Self.loc("Oturum", "Session"), 23, "1 sa sonra", 3_600), (Self.loc("Haftalık", "Weekly"), 59, "4 gün sonra", 4 * 86_400)], supplementary: (Self.loc("Krediler", "Credits"), Self.loc("$12.40 · 1.240 kredi", "$12.40 · 1,240 credits"))),
                Self.aiProvider("Cursor", subtitle: "Pro", quotas: [(Self.loc("Aylık", "Monthly"), 44, "3 gün sonra", 3 * 86_400)], supplementary: (Self.loc("Bakiye", "Balance"), "$8.75"))
            ]
            return surface(Self.entry, AIUsageCenterDetailView(groups: groups, statusText: L10n.tr("Anlık"), accent: .green, onClose: {}))
        case "app.macmaxxing.calendar":
            let cal = Calendar.current
            let ten = cal.date(bySettingHour: 10, minute: 15, second: 0, of: now) ?? now
            return surface(Self.entry, CalendarDetailView(state: .available, rows: [
                .init(id: "1", title: "Günlük toplantı", timeText: "09:30"),
                .init(id: "2", title: "Tasarım incelemesi", timeText: "13:00"),
                .init(id: "3", title: "Plan", timeText: "17:45")
            ], now: ten, onRequestPermission: {}, onClose: {}))
        case "app.macmaxxing.reminders":
            return surface(Self.entry, RemindersDetailView(state: .available, items: [
                .init(id: "1", title: "Faturayı öde", dueText: "12.03.25"),
                .init(id: "2", title: "Raporu gönder", dueText: L10n.tr("Bugün")),
                .init(id: "3", title: "Not al", dueText: L10n.tr("Tarihsiz"))
            ], onRequestPermission: {}, onClose: {}))
        case "app.macmaxxing.next-meeting":
            let rows: [NextMeetingDetailView.Row] = [
                .init(id: "1", title: "Haftalık senkron", value: L10n.tr("\(12) dk"), detail: "meet.google.com"),
                .init(id: "2", title: "Müşteri görüşmesi", value: L10n.tr("\(1) sa \(5) dk"), detail: "zoom.us"),
                .init(id: "3", title: "Retro", value: L10n.tr("\(3) sa \(0) dk"), detail: nil)
            ]
            return surface(Self.entry, NextMeetingDetailView(state: .available, primaryText: L10n.tr("\(12) dk sonra"), secondaryText: "Haftalık senkron", rows: rows, onJoin: nil, onClose: {}))
        case "app.macmaxxing.github-center":
            let titles = ["İnceleme", "Mention/Atama", "Başarısız CI", "Diğer"]
            let rows = zip(titles, [3, 5, 1, 2]).enumerated().map { GitHubCenterDetailView.Row(id: "\($0.offset)", title: $0.element.0, value: "\($0.element.1)") }
            return surface(Self.entry, GitHubCenterDetailView(state: .available, primaryText: "1 kontrol başarısız", secondaryText: nil, rows: rows, onOpenFailingRun: {}, onClose: {}))
        case "app.macmaxxing.current-power":
            var history = PowerHistory(capacity: 24)
            for index in 0..<24 {
                history.add(PowerHistory.Sample(incomingWatts: 30 + Double(index % 5) * 4, systemLoadWatts: 12 + Double(index % 7) * 3, batteryWatts: 18 - Double(index % 6) * 2))
            }
            let hero = PowerCenterDetailHero(
                primaryValue: "+12.6 W", inputValue: "~34.2 W", outputValue: "~21.6 W", batteryValue: Self.loc("%78", "78%"),
                batteryTimeRemainingValue: Self.loc("1 sa 20 dk sonra dolu", "1 hr 20 min until full"), history: history.normalizedPoints(),
                insight: PowerInsight(title: Self.loc("Şarj oluyor", "Charging"), detail: Self.loc("Adaptör Mac'i besliyor ve pili dolduruyor.", "The adapter powers the Mac and charges the battery."), level: .good, trend: Self.loc("Son ölçümlerde artıyor", "Rising in recent readings")))
            return surface(Self.flushEntry, IslandPowerDetailPopup(hero: hero, processes: Self.powerLines(), processCount: 5, onClose: {}))
        case "app.macmaxxing.app-power":
            return surface(Self.entry, AppPowerDetailView(title: "Uygulama Gücü", content: AppPowerLiveDetail.content(for: Self.powerLines()), onClose: {}))
        case "app.macmaxxing.system-controls":
            return surface(Self.entry, SystemControlsDetailView(title: "Sistem Kontrolleri", volume: 62, isMuted: false, state: .available,
                                                                onMute: {}, onVolumeDown: {}, onVolumeUp: {}, onDisplaySleep: {}, onClose: {}))
        case "app.macmaxxing.device-batteries":
            func battery(_ n: String, _ p: Int) -> OfficialWidgetRow { OfficialWidgetRow(title: n, value: "%\(p)", remainingPercent: p) }
            let content = StatusDetailContent(primaryText: "4 bağlı cihaz", secondaryText: "En düşük %12",
                                              rows: [battery("AirPods Pro", 72), battery("Magic Mouse", 12), battery("Magic Keyboard", 45), battery("MX Master", 88)])
            return surface(Self.entry, DeviceBatteriesDetailView(title: "Cihaz Pilleri", content: content, onClose: {}))
        case "app.macmaxxing.time-machine":
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd-HHmmss"
            let path = "/Volumes/Yedek/Backups.backupdb/Mac/" + formatter.string(from: now.addingTimeInterval(-3 * 3_600))
            let content = StatusDetailContent(primaryText: "3 sa önce", secondaryText: "Son başarılı yedekleme", rows: [OfficialWidgetRow(title: "Durum", value: "Hazır", detail: path)])
            return surface(Self.entry, TimeMachineDetailView(title: "Time Machine", content: content, now: now, onClose: {}))
        case "app.macmaxxing.local-servers":
            let rows = [Self.server("node", port: 3000), Self.server("postgres", port: 5432), Self.server("redis-server", port: 6379, address: "*"),
                        Self.server("python3", port: 8000), Self.server("ollama", port: 11434), Self.server("rapportd", port: 49152)]
            return surface(Self.entry, LocalServersDetailView(rows: rows, onClose: {}, onReveal: { _ in }, onStop: { _ in }))
        case "app.macmaxxing.internet-health":
            let speed = [
                OfficialWidgetRow(id: "ping", title: "Ping", value: "18.4 ms"),
                OfficialWidgetRow(id: "packet-loss", title: "Paket kaybı", value: "0%"),
                OfficialWidgetRow(id: "download-speed", title: "İndirme", value: "412 Mbps", detail: "fast.com"),
                OfficialWidgetRow(id: "last-speed-test", title: "Son hız testi", value: "5 dk önce", detail: "Yaklaşık 82.0 MB indirildi")
            ]
            return surface(Self.entry, InternetHealthDetailView(
                title: "İnternet Sağlığı", content: StatusDetailContent(primaryText: "412 Mbps", secondaryText: "Bağlantı iyi", rows: speed),
                isTesting: false, currentDownloadMbps: nil, onClose: {}, onStartSpeedTest: {}))
        case "app.macmaxxing.clipboard-history":
            let samples: [(String, String, String, Bool)] = [
                ("link", "https://appnor.io/surum-notlari", "Safari", false),
                ("text", "Toplantı notları: tasarım gözden geçirme yarın 14:00'te, herkesin hazır olması rica olunur.", "Notlar", true),
                ("file", "Rapor-Q3.pdf", "Finder", false),
                ("text", "npm run build && swift test", "Terminal", false),
                ("image", "Ekran Resmi 2026-10-26 10.14", "Önizleme", false),
                ("text", "Merhaba, yarın görüşelim.", "Mesajlar", false),
                ("link", "https://github.com/appnor/macmaxxing/pull/412", "Chrome", false),
                ("text", "IBAN: TR00 0000 0000 0000 0000 0000 00", "Notlar", false),
                ("file", "logo@2x.png", "Finder", false),
                ("text", "Yarın 14:00 toplantı bağlantısı", "Takvim", false)
            ]
            let entries = samples.enumerated().map { index, sample in
                ClipboardHistoryEntry(id: "c\(index)", kind: sample.0, title: sample.1, detail: sample.2,
                                      copiedAt: Date().addingTimeInterval(-Double(index) * 1_300 - 120), pinned: sample.3)
            }
            return surface(Self.entry, ClipboardHistoryDetailView(entries: entries,
                                                                  onCopy: { _ in true }, onCopyCleanLink: { _ in true }, onClose: {}))
        case "app.macmaxxing.screenshot-shelf":
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("visual-audit-shots-\(UUID().uuidString)", isDirectory: true).appendingPathComponent("Desktop", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let items = (0..<12).map { index -> ScreenshotDetailItem in
                let captured = now.addingTimeInterval(-Double(index) * 5_400 - 600)
                let stamp = DateFormatter()
                stamp.locale = Locale(identifier: "en_US_POSIX")
                stamp.dateFormat = "yyyy-MM-dd HH.mm"
                let name = "\(Self.loc("Ekran Resmi", "Screenshot")) \(stamp.string(from: captured)).png"
                let url = directory.appendingPathComponent(name)
                if let tiff = AuditContentResolver.mockImage(seed: index, side: 160).tiffRepresentation,
                   let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    try? png.write(to: url)
                }
                return ScreenshotDetailItem(id: "s\(index)", name: name, path: url.path,
                                            modifiedAt: captured)
            }
            return surface(Self.entry, ScreenshotShelfDetailView(items: items, scanStatus: .ready, actions: ScreenshotShelfDetailActions(), onClose: {}))
        case "app.macmaxxing.file-shelf":
            let entries = (0..<9).map { i in
                FileShelfDetailEntry(id: "f\(i)", item: FileShelfItem(
                    name: "Dosya \(i).pdf", path: i == 3 ? "https://example.com/\(i)" : "/Users/test/Documents/Dosya \(i).pdf",
                    kind: i == 3 ? .link : (i == 4 ? .text : .file)))
            }
            return surface(Self.entry, FileShelfDetailView(entries: entries, onOpen: { _ in }, onClose: {}))
        case "app.macmaxxing.secure-shelf":
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("visual-audit-secure-\(UUID().uuidString)", isDirectory: true)
            let store = SecureShelfStore(directory: directory, observeSystem: false)
            try store.openForTesting(key: SymmetricKey(size: .bits256))
            for index in 0..<6 { _ = store.saveNote(text: "Not \(index)\n" + String(repeating: "içerik ", count: 10)) }
            return surface(Self.entry, SecureShelfDetailView(store: store, onClose: {}))
        case "app.macmaxxing.video-downloader":
            var download = VideoDownloaderDetailDownload(phase: .downloading, progress: 0.42, title: "Örnek video",
                                                         destinationPath: "/Users/test/Downloads/Örnek video.mp4", message: "Video indiriliyor")
            switch ProcessInfo.processInfo.environment["MACMAXXING_VISUAL_AUDIT_VIDEO"] {
            case "idle": download = VideoDownloaderDetailDownload()
            case "finished": download = VideoDownloaderDetailDownload(phase: .completed, progress: 1, title: "Örnek video",
                                                                       destinationPath: "/Users/test/Downloads/Örnek video.mp4", message: "İndirme tamamlandı")
            case "failed": download = VideoDownloaderDetailDownload(phase: .failed, message: "Bağlantı desteklenmiyor")
            default: break
            }
            return surface(Self.entry, VideoDownloaderDetailView(download: download, onReveal: {}, onDownloadFromClipboard: { true }, onCancel: {}, onClose: {}))
        case "app.macmaxxing.sony-headphones":
            var connected = SonyHeadphonesSnapshot()
            connected.connection = .connected
            connected.ambient = SonyAmbientSoundState(mode: .ambientSound, level: 12, focusOnVoice: true)
            connected.battery = SonyBatteryStatus(level: 76, isCharging: false)
            connected.equalizer = SonyEqualizerState(presetCode: SonyEqualizerPreset.clear.rawValue)
            connected.speakToChat = true
            connected.speakToChatConfig = SonySpeakToChatConfig()
            connected.pauseWhenTakenOff = true
            connected.automaticPowerOff = .whenTakenOff
            connected.devices = [
                SonyMultipointDevice(macAddress: "AA", name: "MacBook Pro", connectedStatus: 1, isPlayback: true),
                SonyMultipointDevice(macAddress: "BB", name: "iPhone", connectedStatus: 1, isPlayback: false)
            ]
            return surface(OfficialDetailEntry(contentInset: 0, accent: .blue, make: { _ in AnyView(EmptyView()) }),
                           SonyHeadphonesDetailView(snapshot: connected, volumePercent: 40, actions: SonyHeadphonesDetailActions(), onClose: {}))
        case "app.macmaxxing.camera":
            return surface(Self.entry, CameraDetailView(state: .available, onOpenCamera: {}, onClose: {}))
        case "app.macmaxxing.teleprompter":
            let status = TeleprompterStatus(wordCount: 128, preview: "Merhaba, bugün size yeni sürümü tanıtacağım…", running: false, finished: false, speed: 40, fontSize: 28)
            return surface(Self.entry, TeleprompterDetailView(status: status, onOpen: {}, onClose: {}))
        default:
            return nil
        }
    }
}

// MARK: - Support

/// Resolves every `h_…` handle to a generated, screenshot-looking image so thumbnail views can be judged.
@MainActor
private final class AuditContentResolver: WidgetContentResolving {
    private var cache: [String: NSImage] = [:]

    func image(for handle: String) -> NSImage? {
        guard handle.hasPrefix("h_") else { return nil }
        if let cached = cache[handle] { return cached }
        let seed = handle.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        let image = Self.mockImage(seed: seed, side: 160)
        cache[handle] = image
        return image
    }

    func fileURL(for handle: String) -> URL? { nil }
    func text(for handle: String) -> String? { nil }

    static func mockImage(seed: Int, side: CGFloat) -> NSImage {
        let palettes: [(NSColor, NSColor)] = [
            (NSColor(calibratedRed: 0.20, green: 0.35, blue: 0.85, alpha: 1), NSColor(calibratedRed: 0.55, green: 0.30, blue: 0.85, alpha: 1)),
            (NSColor(calibratedRed: 0.95, green: 0.55, blue: 0.25, alpha: 1), NSColor(calibratedRed: 0.90, green: 0.25, blue: 0.45, alpha: 1)),
            (NSColor(calibratedRed: 0.10, green: 0.60, blue: 0.55, alpha: 1), NSColor(calibratedRed: 0.20, green: 0.40, blue: 0.80, alpha: 1)),
            (NSColor(calibratedRed: 0.25, green: 0.25, blue: 0.30, alpha: 1), NSColor(calibratedRed: 0.10, green: 0.12, blue: 0.18, alpha: 1)),
            (NSColor(calibratedRed: 0.85, green: 0.80, blue: 0.30, alpha: 1), NSColor(calibratedRed: 0.35, green: 0.70, blue: 0.40, alpha: 1))
        ]
        let palette = palettes[abs(seed) % palettes.count]
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSGradient(starting: palette.0, ending: palette.1)?.draw(in: rect, angle: 315)
            // A fake window with a title bar and text lines.
            let window = rect.insetBy(dx: rect.width * 0.12, dy: rect.height * 0.16)
            NSColor.white.withAlphaComponent(0.92).setFill()
            NSBezierPath(roundedRect: window, xRadius: 6, yRadius: 6).fill()
            NSColor.black.withAlphaComponent(0.10).setFill()
            NSBezierPath(rect: NSRect(x: window.minX, y: window.maxY - rect.height * 0.12, width: window.width, height: rect.height * 0.12)).fill()
            NSColor.black.withAlphaComponent(0.22).setFill()
            for line in 0..<4 {
                let width = window.width * (line % 2 == 0 ? 0.7 : 0.5)
                NSBezierPath(roundedRect: NSRect(x: window.minX + 10, y: window.maxY - rect.height * (0.26 + CGFloat(line) * 0.12), width: width, height: rect.height * 0.045), xRadius: 2, yRadius: 2).fill()
            }
            return true
        }
    }
}

private final class StateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: JSONValue = .object([:])
    func set(_ value: JSONValue) { lock.lock(); stored = value; lock.unlock() }
    var value: JSONValue { lock.lock(); defer { lock.unlock() }; return stored }
}

/// Answers `host.call` from canned data: `"<cap>.<method>"`, then `"<cap>"`.
private final class AuditBridge: WidgetHostBridge, @unchecked Sendable {
    private let data: [String: JSONValue]
    private let lock = NSLock()
    private var storage: JSONValue = .object([:])

    init(data: [String: JSONValue]) { self.data = data }

    func callCapability(_ name: String, method: String, arguments: JSONValue, userInitiated: Bool) async throws -> JSONValue {
        data["\(name).\(method)"] ?? data[name] ?? .null
    }

    func fetch(_ request: WidgetFetchRequest) async throws -> WidgetFetchResponse {
        WidgetFetchResponse(status: 503, body: "")
    }

    func loadStorage() -> JSONValue { lock.lock(); defer { lock.unlock() }; return storage }
    func saveStorage(_ value: JSONValue) throws { lock.lock(); storage = value; lock.unlock() }
}
