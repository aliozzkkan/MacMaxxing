import AppKit
import MacMaxxingCore
@testable import MacMaxxingWidgetFoundation
import SwiftUI
import XCTest

final class ComponentKitRenderingTests: LocalizedTestCase {
    private struct RecipeFixture: Decodable {
        let views: [String: WidgetViewNode]
        let locale: [String: String]
        let sampleState: JSONValue
    }

    /// Every size the built-in System Health allowed, so no user's size changes on migration.
    private static let pilotSizes: [AppWidgetSize] = WidgetCatalog.allWidgetSizes

    func testFixtureHasARecipeForEveryPilotSizeAndTheDetail() throws {
        let fixture = try loadFixture()
        for size in Self.pilotSizes {
            XCTAssertNotNil(fixture.views[size.rawValue], size.rawValue)
        }
        XCTAssertNotNil(fixture.views["detail"])
    }

    @MainActor
    func testSystemHealthRecipeFitsEverySupportedSizeWithoutOverflow() throws {
        let fixture = try loadFixture()
        for size in Self.pilotSizes {
            let node = try XCTUnwrap(fixture.views[size.rawValue], size.rawValue)
            for fontScale in [1.0, 1.4] {
                let frame = renderTestDashboardFrameSize(for: size)
                let image = try renderTestBitmap(
                    tile(node, state: fixture.sampleState, locale: fixture.locale, size: size, fontScale: fontScale),
                    size: frame
                )
                XCTAssertEqual(image.pixelsWide, Int(frame.width * 2), size.rawValue)
                XCTAssertLessThan(image.colorAt(x: 0, y: 0)?.alphaComponent ?? 1, 0.1, size.rawValue)
                XCTAssertEqual(
                    renderTestForegroundPixelsOutsideSafeInset(image, size: size), 0,
                    "\(size.rawValue) @\(fontScale): recipe content crosses the safe inset"
                )
                // 1x1 only has room for the compact title (the built-in drew the same); the rest draw content.
                XCTAssertGreaterThan(
                    renderTestForegroundPixelCount(image), size == .oneByOne ? 200 : 400,
                    "\(size.rawValue): recipe drew nothing"
                )
                try writePreview(image, name: "system-health-\(size.rawValue)-\(Int(fontScale * 100))")
            }
        }
    }

    @MainActor
    func testLongTextTruncatesInsteadOfOverflowing() throws {
        let fixture = try loadFixture()
        let long = String(repeating: "Çok uzun metin ", count: 8).prefix(120)
        XCTAssertEqual(long.count, 120)
        guard case .object(var state) = fixture.sampleState else { return XCTFail("state is not an object") }
        state["summary"] = .string(String(long))
        state["secondary"] = .string(String(long))
        state["footer"] = .string(String(long))
        state["thermal"] = .object(["label": .string(String(long)), "title": .string(String(long))])
        state["cpu"] = .object(["value": .number(38), "label": .string(String(long))])
        state["memory"] = .object(["value": .number(67), "label": .string(String(long))])
        state["network"] = .object([
            "downText": .string(String(long)), "upText": .string(String(long)), "upLabel": .string(String(long))
        ])

        for size in Self.pilotSizes {
            let node = try XCTUnwrap(fixture.views[size.rawValue])
            let image = try renderTestBitmap(
                tile(node, state: .object(state), locale: fixture.locale, size: size),
                size: renderTestDashboardFrameSize(for: size)
            )
            XCTAssertEqual(
                renderTestForegroundPixelsOutsideSafeInset(image, size: size), 0,
                "\(size.rawValue): long text overflows the safe inset"
            )
            try writePreview(image, name: "system-health-long-\(size.rawValue)")
        }
    }

    func testLocaleStringsResolveStatePlaceholders() {
        let state: JSONValue = .object(["peak": .object(["label": .string("Disk")])])
        let locale = ComponentKitBinding.resolvedLocale(
            ["ok": "En yüksek kullanım {{state.peak.label}} üzerinde.", "plain": "%0–100", "nested": "{{t.ok}}"],
            state: state
        )
        XCTAssertEqual(locale["ok"], "En yüksek kullanım Disk üzerinde.")
        XCTAssertEqual(locale["plain"], "%0–100")
        XCTAssertEqual(locale["nested"], "", "a locale string cannot pull in another locale string")
        XCTAssertEqual(
            WidgetBindingResolver.string("{{t.ok}}", state: state, locale: locale),
            "En yüksek kullanım Disk üzerinde."
        )
    }

    func testRowsCarryAnOptionalDetailLine() {
        let rows = ComponentKitRows.rows(
            [
                .object(["title": .string("CPU"), "value": .string("%38"), "detail": .string("Yük ortalaması 1.8")]),
                .object(["title": .string("GPU"), "value": .string("%18"), "detail": .string("  ")]),
                .object(["title": .string("Disk"), "value": .string("%72")])
            ],
            titleField: "title", valueField: "value", locale: [:]
        )
        XCTAssertEqual(rows.map(\.detail), ["Yük ortalaması 1.8", nil, nil])
        XCTAssertEqual(rows.map(\.value), ["%38", "%18", "%72"])
    }

    func testOnlyBodyTextWrapsToTwoLines() {
        XCTAssertEqual(ComponentKitText.lineLimit(for: .body), 2)
        for style in [WidgetTextStyle.title, .value, .caption] {
            XCTAssertEqual(ComponentKitText.lineLimit(for: style), 1, style.rawValue)
        }
    }

    @MainActor
    func testSystemHealthDetailRecipeFitsThePopupInEveryState() throws {
        let fixture = try loadFixture()
        let node = try XCTUnwrap(fixture.views["detail"])
        guard case .object(let filled) = fixture.sampleState else { return XCTFail("state is not an object") }
        let long = String(repeating: "Çok uzun ölçüm metni ", count: 8)
        var longState = filled
        longState["peak"] = .object(["label": .string(long), "text": .string("%72")])
        longState["rows"] = .array((0..<12).map { index in
            .object(["title": .string("\(long) \(index)"), "value": .string(long), "detail": .string(long)])
        })
        var measuring = filled
        for key in ["isOk", "isWarning", "isCritical"] { measuring[key] = .bool(false) }
        measuring["isMeasuring"] = .bool(true)
        measuring["history"] = .array([])
        measuring["peak"] = .null
        var critical = filled
        critical["isOk"] = .bool(false)
        critical["isCritical"] = .bool(true)
        critical["pressure"] = .object(["label": .string("CPU")])

        // The popup content area (600 × 420 popup minus padding and header) with room below it:
        // anything drawn in that extra band overflowed the popup.
        let content = NSSize(width: 600 - 36, height: 420 - 36 - 44)
        let overflowBand: CGFloat = 120
        for (name, state) in [("filled", filled), ("long", longState), ("measuring", measuring), ("critical", critical)] {
            let image = try renderTestBitmap(
                AnyView(VStack(spacing: 0) {
                    WidgetRecipeView(
                        node: node, state: .object(state), locale: fixture.locale, accent: .green, fontScale: 1, onAction: { _, _ in }
                    )
                    .frame(width: content.width, height: content.height)
                    Spacer(minLength: overflowBand)
                }.background(Color.black)),
                size: NSSize(width: content.width, height: content.height + overflowBand)
            )
            let split = Double(content.height / (content.height + overflowBand))
            XCTAssertGreaterThan(renderTestForegroundPixelCount(image, yRange: 0...split), 400, "\(name): detail drew nothing")
            XCTAssertEqual(renderTestForegroundPixelCount(image, yRange: split...1), 0, "\(name): detail overflows the popup")
            try writePreview(image, name: "system-health-detail-\(name)")
        }
    }

    @MainActor
    func testChartWithLiveFlagShowsLiveLabel() throws {
        XCTAssertEqual(ComponentKitChart.liveLabel, "Anlık")

        let state: JSONValue = .object(["items": .array([
            .object(["label": .string("CPU"), "value": .number(38)]),
            .object(["label": .string("Bellek"), "value": .number(67)])
        ])])
        let live = try renderChart(.chart(kind: .bar, series: "state.items", isLive: true), state: state)
        let still = try renderChart(.chart(kind: .bar, series: "state.items", isLive: false), state: state)
        // The live label sits in the top trailing corner of the chart.
        XCTAssertGreaterThan(renderTestForegroundPixelCount(live, xRange: 0.7...1, yRange: 0...0.15), 0)
        XCTAssertEqual(renderTestForegroundPixelCount(still, xRange: 0.7...1, yRange: 0...0.15), 0)
    }

    @MainActor
    func testLineChartWithLiveFlagShowsLiveLabel() throws {
        let state: JSONValue = .object(["history": .array([
            .object(["t": .number(0), "cpu": .number(20)]),
            .object(["t": .number(1), "cpu": .number(45)]),
            .object(["t": .number(2), "cpu": .number(30)])
        ])])
        let live = try renderChart(.chart(kind: .line, series: "state.history", isLive: true), state: state)
        let still = try renderChart(.chart(kind: .line, series: "state.history", isLive: false), state: state)
        XCTAssertGreaterThan(renderTestForegroundPixelCount(live, xRange: 0.7...1, yRange: 0...0.15), 0)
        XCTAssertEqual(renderTestForegroundPixelCount(still, xRange: 0.7...1, yRange: 0...0.15), 0)
    }

    @MainActor
    func testLineChartWithoutHistoryFallsBackToLiveSnapshot() throws {
        // AGENTS.md: no history → no empty/fake series; show the live label instead.
        for history: JSONValue in [
            .array([]),
            .array([.object(["t": .number(5), "cpu": .number(38), "memory": .number(67)])])
        ] {
            let image = try renderChart(
                .chart(kind: .line, series: "state.history", isLive: false),
                state: .object(["history": history])
            )
            XCTAssertGreaterThan(
                renderTestForegroundPixelCount(image, xRange: 0.7...1, yRange: 0...0.15), 0,
                "\(history): live label missing"
            )
        }
        let single = ComponentKitChart.linePoints(.array([
            .object(["t": .number(5), "cpu": .number(38), "memory": .number(67)])
        ]))
        XCTAssertFalse(ComponentKitChart.hasHistory(single))
        XCTAssertFalse(ComponentKitChart.hasHistory([]))
        let snapshot = ComponentKitChart.snapshotBars(single, locale: ["memory": "Bellek"])
        XCTAssertEqual(snapshot.map(\.label), ["cpu", "Bellek"])
        XCTAssertEqual(snapshot.map(\.value), [38, 67])
    }

    @MainActor
    func testButtonInvokesOnActionWithName() throws {
        var received: [(String, JSONValue)] = []
        let window = hostWindow(WidgetRecipeView(
            node: .vstack(spacing: nil, children: [
                .button(title: "Yenile", symbol: "arrow.clockwise", action: "refresh")
            ]),
            state: .object([:]), locale: [:], accent: .action, fontScale: 1,
            onAction: { received.append(($0, $1)) }
        ))
        // The recipe fills top-leading, so the button sits in the window's top-left corner.
        let point = NSPoint(x: 30, y: window.contentLayoutRect.height - 12)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )))
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(received.map(\.0), ["refresh"])
        XCTAssertEqual(received.map(\.1), [.null])
    }

    @MainActor
    func testToggleReadsMirroredSettingAndEmitsSettingAction() throws {
        for isOn in [true, false] {
            var received: [(String, JSONValue)] = []
            let window = hostWindow(WidgetRecipeView(
                node: .toggle(title: "Ağı göster", key: "showNetwork"),
                state: .object(["settings": .object(["showNetwork": .bool(isOn)])]),
                locale: [:], accent: .action, fontScale: 1,
                onAction: { received.append(($0, $1)) }
            ))
            // Only the switch is clickable; find it on the row.
            for x in stride(from: 4.0, to: 200, by: 8) where received.isEmpty {
                try click(window, at: NSPoint(x: x, y: window.contentLayoutRect.height - 10))
            }
            XCTAssertEqual(received.map(\.0), ["setting:showNetwork"])
            XCTAssertEqual(received.map(\.1), [.bool(!isOn)], "toggle must read state.settings.<key>")
        }
    }

    /// Hosted AppKit switches made the tiles with several toggles the most expensive ones to open and animate.
    @MainActor
    func testToggleHostsNoAppKitControl() throws {
        let window = hostWindow(WidgetRecipeView(
            node: .toggle(title: "Ağı göster", key: "showNetwork"),
            state: .object([:]), locale: [:], accent: .action, fontScale: 1, onAction: { _, _ in }
        ))
        let controls = allSubviews(of: try XCTUnwrap(window.contentView)).filter { $0 is NSControl }
        XCTAssertTrue(controls.isEmpty, "\(controls)")
    }

    /// A stepped system slider draws one tick layer per step (61 for the password length).
    @MainActor
    func testSliderLayersDoNotGrowWithItsSteps() throws {
        func layerCount(_ layer: CALayer?) -> Int {
            guard let layer else { return 0 }
            return 1 + (layer.sublayers ?? []).reduce(0) { $0 + layerCount($1) }
        }
        func layers(max: Double) throws -> Int {
            let window = hostWindow(WidgetRecipeView(
                node: .slider(key: "length", range: 4...max, step: 1, action: nil),
                state: .object(["settings": .object(["length": .number(6)])]),
                locale: [:], accent: .action, fontScale: 1, onAction: { _, _ in }
            ))
            window.contentView?.layoutSubtreeIfNeeded()
            return layerCount(try XCTUnwrap(window.contentView).layer)
        }
        XCTAssertEqual(try layers(max: 64), try layers(max: 8))
    }

    func testToneMapsToHostAccentRoles() {
        XCTAssertEqual(WidgetTone.neutral.accentRole(widgetAccent: .purple), .white)
        XCTAssertEqual(WidgetTone.positive.accentRole(widgetAccent: .purple), .green)
        XCTAssertEqual(WidgetTone.warning.accentRole(widgetAccent: .purple), .orange)
        XCTAssertEqual(WidgetTone.critical.accentRole(widgetAccent: .purple), .red)
        XCTAssertEqual(WidgetTone.accent.accentRole(widgetAccent: .purple), .purple)
    }

    func testPercentBindingsAcceptNumbersStringsAndClamp() {
        let state: JSONValue = .object([
            "a": .number(42), "b": .string("12,5"), "c": .number(180), "d": .string("yok")
        ])
        XCTAssertEqual(ComponentKitBinding.number("{{state.a}}", state: state, locale: [:]), 42)
        XCTAssertEqual(ComponentKitBinding.number("state.b", state: state, locale: [:]), 12.5)
        XCTAssertEqual(ComponentKitBinding.number("55", state: state, locale: [:]), 55)
        XCTAssertNil(ComponentKitBinding.number("{{state.d}}", state: state, locale: [:]))
        XCTAssertEqual(ComponentKitBinding.fraction("{{state.c}}", state: state, locale: [:]), 1)
        XCTAssertEqual(ComponentKitBinding.fraction("{{state.d}}", state: state, locale: [:]), 0)
    }

    func testLineChartUsesEveryKeyExceptTimeAsASeries() {
        let history: JSONValue = .array([
            .object(["t": .number(0), "cpu": .number(10), "memory": .number(50)]),
            .object(["t": .number(1), "cpu": .number(20), "memory": .number(55), "label": .string("x")])
        ])
        let points = ComponentKitChart.linePoints(history)
        XCTAssertEqual(Set(points.map(\.series)), ["cpu", "memory"])
        XCTAssertEqual(points.filter { $0.series == "cpu" }.map(\.y), [10, 20])
        XCTAssertEqual(points.filter { $0.series == "cpu" }.map(\.x), [0, 1])
    }

    // MARK: - Helpers

    @MainActor
    private func click(_ window: NSWindow, at point: NSPoint) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )))
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
    }

    private func loadFixture() throws -> RecipeFixture {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: "system-health-recipes", withExtension: "json", subdirectory: "Fixtures")
        )
        return try JSONDecoder().decode(RecipeFixture.self, from: Data(contentsOf: url))
    }

    /// The real tile shell (Task 8) — used here only so the inset checks see a real card.
    @MainActor
    func testHeroPanelStatAndScalingRingRenderInsideTheirFrame() throws {
        let json = #"""
        {"type":"vstack","spacing":8,"children":[
          {"type":"text","text":"38","style":"hero"},
          {"type":"panel","title":"CPU","children":[
            {"type":"stat","label":"Yük","value":"12,4","unit":"GB","tone":"warning","style":"hero"},
            {"type":"ring","label":"CPU","percent":"state.p"}]},
          {"type":"spacer"}]}
        """#
        let node = try JSONDecoder().decode(WidgetViewNode.self, from: Data(json.utf8))
        for size in [AppWidgetSize.twoByTwo, .fourByFour] {
            let frame = renderTestDashboardFrameSize(for: size)
            let image = try renderTestBitmap(
                tile(node, state: .object(["p": .number(62)]), locale: [:], size: size), size: frame
            )
            XCTAssertGreaterThan(renderTestForegroundPixelCount(image), 600, size.rawValue)
            try writePreview(image, name: "wave-c-\(size.rawValue)")
            // The 2x2 sample is deliberately overfull; only the roomy tile must keep everything inside the inset.
            if size == .fourByFour {
                XCTAssertEqual(renderTestForegroundPixelsOutsideSafeInset(image, size: size), 0, size.rawValue)
            }
        }
    }

    @MainActor
    private func tile(
        _ node: WidgetViewNode, state: JSONValue, locale: [String: String],
        size: AppWidgetSize, fontScale: Double = 1
    ) -> AnyView {
        let recipe = WidgetRecipeView(node: node, state: state, locale: locale, accent: .green, fontScale: fontScale, onAction: { _, _ in })
        return AnyView(
            Group {
                // Same shell split as PackageWidgetTile: one-row cards put a compact title beside the content.
                if WidgetGridLayout.span(for: size).rows == 1, WidgetGridLayout.span(for: size).columns == 1 {
                    // Host chrome for 1x1: a small icon badge above the centred recipe, no title.
                    VStack(alignment: .leading, spacing: 2) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.green)
                            .frame(width: 20, height: 20)
                        recipe
                    }
                } else if WidgetGridLayout.span(for: size).rows == 1 {
                    HStack(alignment: .center, spacing: WidgetSurfaceMetrics.contentSpacing) {
                        WidgetCompactHeader(title: "Sistem Sağlığı", systemImage: "waveform.path.ecg", accent: .green, onOpenDetails: {})
                            .layoutPriority(1)
                        recipe
                    }
                } else {
                    VStack(alignment: .leading, spacing: 9) {
                        WidgetCardHeader(title: "Sistem Sağlığı", systemImage: "waveform.path.ecg", accent: .green, onOpenDetails: {})
                        recipe
                    }
                }
            }
            .padding(WidgetSurfaceMetrics.safeContentInset(for: size))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .widgetCardSurface(accent: .green, intensity: 0.055)
        )
    }

    // MARK: Kit version 2 charts

    @MainActor
    func testMultiSeriesLineChartShowsLegendUnitAndAccessibilityLabel() throws {
        var elements: [JSONValue] = []
        for index in 0..<6 {
            let fields: [String: JSONValue] = [
                "t": .number(Double(index)), "cpu": .number(Double(20 + index * 5)), "mem": .number(Double(60 - index))
            ]
            elements.append(.object(fields))
        }
        let history = JSONValue.array(elements)
        let info = [
            WidgetChartSeries(key: "cpu", label: "CPU", unit: "%"),
            WidgetChartSeries(key: "mem", label: "Bellek", unit: "GB")
        ]
        let node = WidgetViewNode.chart(
            kind: .line, series: "state.history", isLive: false,
            seriesInfo: info, legend: true, accessibilityLabel: "Kaynak geçmişi"
        )
        let state: JSONValue = .object(["history": history])
        let image = try renderChart(node, state: state)
        // The legend row sits above the plot, on the leading edge.
        XCTAssertGreaterThan(renderTestForegroundPixelCount(image, xRange: 0...0.5, yRange: 0...0.2), 0)
        let plain = try renderChart(.chart(kind: .line, series: "state.history", isLive: false), state: state)
        XCTAssertGreaterThan(
            renderTestForegroundPixelCount(image, xRange: 0...1, yRange: 0...0.2),
            renderTestForegroundPixelCount(plain, xRange: 0...1, yRange: 0...0.2) / 2
        )
        XCTAssertEqual(WidgetViewNode.requiredComponentKitVersion(node), 2)
        // Ordered, named series only.
        let points = ComponentKitChart.linePoints(history, keys: ["mem"])
        XCTAssertEqual(Set(points.map(\.series)), ["mem"])
        let bars = ComponentKitChart.snapshotBars(ComponentKitChart.linePoints(history), locale: [:], info: info)
        XCTAssertEqual(bars.map(\.unit).sorted(), ["%", "GB"])
        XCTAssertEqual(bars.map(\.label).sorted(), ["Bellek", "CPU"])
    }

    @MainActor
    func testLineChartWithNegativeValuesIsNotClipped() throws {
        let points = ComponentKitChart.linePoints(.array([
            .object(["t": .number(0), "delta": .number(-40)]),
            .object(["t": .number(1), "delta": .number(25)])
        ]))
        let domain = ComponentKitChart.yDomain(points)
        XCTAssertLessThan(domain.lowerBound, -40)
        XCTAssertGreaterThan(domain.upperBound, 25)
        XCTAssertEqual(ComponentKitChart.yDomain(ComponentKitChart.linePoints(.array([
            .object(["t": .number(0), "cpu": .number(10)]), .object(["t": .number(1), "cpu": .number(30)])
        ]))), 0...100)
        let image = try renderChart(
            .chart(kind: .line, series: "state.h", isLive: false),
            state: .object(["h": .array([
                .object(["t": .number(0), "delta": .number(-40)]),
                .object(["t": .number(1), "delta": .number(25)]),
                .object(["t": .number(2), "delta": .number(-10)])
            ])])
        )
        XCTAssertGreaterThan(renderTestForegroundPixelCount(image), 100)
    }

    @MainActor
    func testDonutFitsEverySizeWithoutOverflow() throws {
        let state: JSONValue = .object(["parts": .array([
            .object(["label": .string("Uygulamalar"), "value": .number(40)]),
            .object(["label": .string("Belgeler"), "value": .number(25)]),
            .object(["label": .string("Sistem"), "value": .number(10)])
        ])])
        let node = WidgetViewNode.donut(items: "state.parts", label: "label", value: "value", unit: "GB")
        for size in Self.pilotSizes {
            let frame = renderTestDashboardFrameSize(for: size)
            let image = try renderTestBitmap(
                AnyView(WidgetRecipeView(
                    node: node, state: state, locale: [:], accent: .green, fontScale: 1, onAction: { _, _ in }
                ).padding(WidgetSurfaceMetrics.safeContentInset(for: size))),
                size: frame
            )
            XCTAssertGreaterThan(renderTestForegroundPixelCount(image), 40, size.rawValue)
            XCTAssertEqual(renderTestForegroundPixelsOutsideSafeInset(image, size: size), 0, "\(size.rawValue): donut overflows")
        }
        XCTAssertEqual(ComponentKitDonut.slices(
            [.object(["label": .string("a"), "value": .number(0)]), .object(["label": .string("b"), "value": .number(.nan)])],
            labelField: "label", valueField: "value", locale: [:]
        ), [])
    }

    /// Regression: a colour scale over three or more slices trapped inside Charts.
    @MainActor
    func testDonutRendersSixSlicesWithoutTrapping() throws {
        let parts = (1...6).map { JSONValue.object(["label": .string("Dilim \($0)"), "value": .number(Double($0))]) }
        let node = WidgetViewNode.donut(items: "state.parts", label: "label", value: "value", unit: "W")
        let image = try renderTestBitmap(
            AnyView(WidgetRecipeView(
                node: node, state: .object(["parts": .array(parts)]), locale: [:], accent: .green, fontScale: 1, onAction: { _, _ in }
            )),
            size: NSSize(width: 400, height: 200)
        )
        XCTAssertGreaterThan(renderTestForegroundPixelCount(image), 100)
    }

    @MainActor
    private func renderChart(_ node: WidgetViewNode, state: JSONValue) throws -> NSBitmapImageRep {
        try renderTestBitmap(
            AnyView(WidgetRecipeView(
                node: node, state: state, locale: [:], accent: .green, fontScale: 1, onAction: { _, _ in }
            ).background(Color.black)),
            size: NSSize(width: 240, height: 120)
        )
    }

    @MainActor
    private func hostWindow(_ view: WidgetRecipeView) -> NSWindow {
        let host = NSHostingView(rootView: view.frame(width: 200, height: 80))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 80),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        window.orderFrontRegardless()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        addTeardownBlock { @MainActor in window.close() }
        return window
    }

    private func allSubviews(of view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(allSubviews)
    }

    private func writePreview(_ image: NSBitmapImageRep, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["MACMAXXING_COMPONENT_KIT_PREVIEW_DIR"] else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try XCTUnwrap(image.representation(using: .png, properties: [:]))
            .write(to: directory.appendingPathComponent("\(name).png"), options: .atomic)
    }
}
