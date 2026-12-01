import AppKit
import MacMaxxingCore
@testable import MacMaxxingWidgetFoundation
import SwiftUI
import XCTest

/// Component Kit wave A: inputs, lists and live time.
final class ComponentKitInputRenderingTests: LocalizedTestCase {
    @MainActor
    func testListRowTapEmitsActionWithRowID() throws {
        let items: [JSONValue] = [
            .object(["id": .string("a"), "name": .string("Alfa"), "note": .string("ilk")]),
            .object(["id": .number(7), "name": .string("Bravo")]),
            .object(["id": .string("a"), "name": .string("Yinelenen")])
        ]
        let rows = ComponentKitList.rows(
            items,
            spec: .init(id: "id", title: "name", detail: "note", symbol: nil, image: nil),
            state: .object(["feedback": .object(["a": .string("Kopyalandı")])]),
            locale: [:]
        )
        XCTAssertEqual(rows.map(\.id), ["a", "7", "a#2"], "ids are stable and unique")
        XCTAssertEqual(rows.map(\.title), ["Alfa", "Bravo", "Yinelenen"])
        XCTAssertEqual(rows[0].detail, "ilk")
        XCTAssertEqual(rows[0].feedback, "Kopyalandı")
        XCTAssertNil(rows[1].feedback)
        XCTAssertEqual(ComponentKitList.payload(for: rows[0].id), .object(["id": .string("a")]))

        // Rendering the list never fires an action by itself.
        var emitted: [(String, JSONValue)] = []
        let node = WidgetViewNode.list(
            items: "state.rows", id: "id", title: "name", detail: nil, symbol: nil, image: nil,
            action: "open", menu: [], selection: nil, emptyText: "Boş"
        )
        let image = try renderNode(node, state: .object(["rows": .array(items)])) { emitted.append(($0, $1)) }
        XCTAssertGreaterThan(renderTestForegroundPixelCount(image), 100)
        XCTAssertTrue(emitted.isEmpty)
        let empty = try renderNode(node, state: .object(["rows": .array([])]) ) { _, _ in }
        XCTAssertGreaterThan(renderTestForegroundPixelCount(empty), 20, "empty text is drawn")
    }

    @MainActor
    func testMenuItemWithConfirmFiresOnlyAfterConfirm() {
        let confirm = WidgetConfirm(title: "Silinsin mi?", message: "Geri alınamaz.", destructiveTitle: "Sil")
        var fired = 0
        var pending: (@MainActor () -> Void)?
        var shown: WidgetConfirm?
        let presenter: WidgetConfirmPresenter = { shownConfirm, proceed in
            shown = shownConfirm
            pending = proceed
        }

        ComponentKitConfirmGate.run(confirm: confirm, presenter: presenter) { fired += 1 }
        XCTAssertEqual(shown, confirm)
        XCTAssertEqual(fired, 0, "nothing fires before the user confirms")
        pending?()
        XCTAssertEqual(fired, 1)

        // Cancelling simply drops the continuation.
        ComponentKitConfirmGate.run(confirm: confirm, presenter: presenter) { fired += 1 }
        pending = nil
        XCTAssertEqual(fired, 1)

        // Without a host presenter a gated action never fires; ungated ones always do.
        ComponentKitConfirmGate.run(confirm: confirm, presenter: nil) { fired += 1 }
        XCTAssertEqual(fired, 1)
        ComponentKitConfirmGate.run(confirm: nil, presenter: nil) { fired += 1 }
        XCTAssertEqual(fired, 2)
    }

    @MainActor
    func testDebouncerFlushPublishesPendingValueOnce() async throws {
        let debouncer = ComponentKitDebouncer()
        var emitted: [String] = []
        debouncer.submit("typed", delay: .milliseconds(60)) { emitted.append($0) }
        XCTAssertTrue(debouncer.hasPending)
        debouncer.flush()
        XCTAssertEqual(emitted, ["typed"])
        XCTAssertFalse(debouncer.hasPending)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(emitted, ["typed"], "the cancelled timer does not emit again")
        debouncer.flush()
        XCTAssertEqual(emitted, ["typed"])
    }

    @MainActor
    func testTextFieldDebouncesAndEmitsString() async throws {
        let debouncer = ComponentKitDebouncer()
        var emitted: [String] = []
        // Keystrokes are interleaved with yields, not wall-clock sleeps: on a loaded CI runner a
        // 10 ms sleep can overrun the debounce window and let an intermediate value through.
        for text in ["a", "ab", "abc"] {
            debouncer.submit(text, delay: .milliseconds(60)) { emitted.append($0) }
            await Task.yield()
        }
        XCTAssertTrue(emitted.isEmpty, "nothing is emitted while typing")
        let deadline = ContinuousClock.now + .seconds(5)
        while emitted.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(emitted, ["abc"])
        XCTAssertEqual(ComponentKitDebouncer.defaultDelay, .milliseconds(300))

        debouncer.submit("x", delay: .milliseconds(30)) { emitted.append($0) }
        debouncer.cancel()
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(emitted, ["abc"])
    }

    @MainActor
    func testStepperClampsToRangeAndEmitsSetting() {
        XCTAssertEqual(ComponentKitInput.clamped(50, range: 1...10, step: 1), 10)
        XCTAssertEqual(ComponentKitInput.clamped(-5, range: 1...10, step: 1), 1)
        XCTAssertEqual(ComponentKitInput.clamped(6, range: 1...10, step: 3), 7, "snaps to the step grid from the lower bound")
        XCTAssertEqual(ComponentKitInput.clamped(0.7, range: 0...1, step: 0.25), 0.75)
        XCTAssertEqual(ComponentKitInput.clamped(.nan, range: 0...1, step: 0.1), 0)

        var emitted: [(String, JSONValue)] = []
        let node = WidgetViewNode.stepper(key: "minutes", range: 1...10, step: 1, unit: "dk")
        XCTAssertNoThrow(try renderNode(node, state: .object(["settings": .object(["minutes": .number(99)])])) {
            emitted.append(($0, $1))
        })
        XCTAssertTrue(emitted.isEmpty)
        // The picker keeps numeric settings numeric.
        let options = ComponentKitInput.options("5,10,30", state: .null, locale: [:])
        XCTAssertEqual(options.map(\.value), ["5", "10", "30"])
        XCTAssertEqual(ComponentKitInput.value(for: "10", in: options), .number(10))
        XCTAssertEqual(
            ComponentKitInput.value(for: "b", in: ComponentKitInput.options("a,b", state: .null, locale: [:])),
            .string("b")
        )
    }

    func testChecklistEnforcesMinimumAndMaximum() {
        let all = ["a", "b", "c", "d"]
        XCTAssertEqual(ComponentKitInput.toggled(["a"], option: "a", options: all, minimum: 1, maximum: 3), ["a"], "minimum holds")
        XCTAssertEqual(ComponentKitInput.toggled(["a", "b"], option: "a", options: all, minimum: 1, maximum: 3), ["b"])
        XCTAssertEqual(ComponentKitInput.toggled(["a", "b"], option: "d", options: all, minimum: 1, maximum: 3), ["a", "b", "d"])
        XCTAssertEqual(
            ComponentKitInput.toggled(["a", "b", "c"], option: "d", options: all, minimum: 1, maximum: 3),
            ["a", "b", "c"], "maximum holds"
        )
        XCTAssertEqual(ComponentKitInput.toggled(["c"], option: "a", options: all, minimum: 0, maximum: 3), ["a", "c"])
        let fromState = ComponentKitInput.options(
            "state.opts", state: .object(["opts": .array([
                .string("x"), .object(["value": .string("y"), "label": .string("Why")]), .number(3)
            ])]), locale: [:]
        )
        XCTAssertEqual(fromState.map(\.value), ["x", "y", "3"])
        XCTAssertEqual(fromState.map(\.label), ["x", "Why", "3"])
    }

    @MainActor
    func testCountdownAdvancesWithoutScriptCalls() async throws {
        XCTAssertEqual(ComponentKitLiveTime.tickInterval, 1)
        XCTAssertEqual(ComponentKitLiveTime.remaining(until: 100, now: 40), 60)
        XCTAssertEqual(ComponentKitLiveTime.remaining(until: 100, now: 45), 55, "five seconds later, no new state")
        XCTAssertEqual(ComponentKitLiveTime.remaining(until: 100, now: 130), 0)
        XCTAssertEqual(ComponentKitLiveTime.position(base: 10, rate: 1, at: 100, now: 130, duration: 200), 40)
        XCTAssertEqual(ComponentKitLiveTime.position(base: 10, rate: 0, at: 100, now: 130, duration: 200), 10, "paused")
        XCTAssertEqual(ComponentKitLiveTime.position(base: 190, rate: 1, at: 100, now: 130, duration: 200), 200, "clamped to duration")
        XCTAssertEqual(ComponentKitLiveTime.clock(65), "1:05")
        XCTAssertEqual(ComponentKitLiveTime.clock(3_725), "1:02:05")
        XCTAssertEqual(ComponentKitLiveTime.clock(.nan), "0:00")

        var emitted = 0
        let node = WidgetViewNode.countdown(until: "state.end", style: .value)
        let end = Date().timeIntervalSince1970 + 600
        let image = try renderNode(node, state: .object(["end": .number(end)])) { _, _ in emitted += 1 }
        XCTAssertGreaterThan(renderTestForegroundPixelCount(image), 40, "countdown draws its remaining time")
        XCTAssertEqual(emitted, 0)
    }

    func testSystemHealthSettingsOffersRefreshIntervalPicker() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Catalog/packages/app.macmaxxing.system-health", isDirectory: true)
        let settings = try JSONDecoder().decode(
            WidgetViewNode.self, from: Data(contentsOf: root.appendingPathComponent("views/settings.json"))
        )
        func hasPicker(_ node: WidgetViewNode) -> Bool {
            if case .picker(let key, _, _) = node, key == "refreshIntervalSeconds" { return true }
            return node.childNodes.contains(where: hasPicker)
        }
        XCTAssertTrue(hasPicker(settings))
        let manifest = try JSONSerialization.jsonObject(
            with: Data(contentsOf: root.appendingPathComponent("manifest.json"))
        ) as? [String: Any]
        XCTAssertEqual(manifest?["componentKitVersion"] as? Int, ComponentKit.currentVersion)
    }

    /// A list never draws a row that does not fully fit: in a tall-narrow frame the area under the last whole row stays empty.
    @MainActor
    func testListShowsOnlyRowsThatFullyFit() throws {
        let items: [JSONValue] = (1...10).map { .object(["id": .number(Double($0)), "name": .string("Satır \($0)")]) }
        let node = WidgetViewNode.list(
            items: "state.rows", id: "id", title: "name", detail: nil, symbol: nil, image: nil,
            action: "open", menu: [], selection: nil, emptyText: "Boş"
        )
        for style in [WidgetCardSurfaceStyle.glass, .solid] {
            // Three 26 pt rows plus 2 pt gaps are 82 pt; a half-visible fourth row would start at 84 pt.
            let image = try renderTestBitmap(
                AnyView(WidgetRecipeView(node: node, state: .object(["rows": .array(items)]), locale: [:], accent: .green, fontScale: 1, onAction: { _, _ in })
                    .environment(\.widgetCardSurfaceStyle, style)
                    .background(Color.black)),
                size: NSSize(width: 150, height: 95)
            )
            XCTAssertGreaterThan(renderTestForegroundPixelCount(image, yRange: 0...0.8), 60, "\(style): rows drawn")
            XCTAssertEqual(renderTestForegroundPixelCount(image, yRange: (84.0 / 95.0)...1), 0, "\(style): a partial row is cut at the bottom")
        }
    }

    /// Liquid Glass input components stay quiet: a selected state shows in stroke and text colour (white), never accent fill.
    @MainActor
    func testGlassInputsDrawWithoutAccentColour() throws {
        let rows: JSONValue = .array([
            .object(["id": .string("a"), "name": .string("Alfa")]),
            .object(["id": .string("b"), "name": .string("Bravo")])
        ])
        let state: JSONValue = .object(["rows": rows, "settings": .object(["n": .number(3), "pick": .string("x"), "sel": .array([.string("x")])])])
        let nodes: [(String, WidgetViewNode)] = [
            ("list", .list(items: "state.rows", id: "id", title: "name", detail: nil, symbol: nil, image: nil,
                           action: "open", menu: [], selection: "settings.pick", emptyText: "Boş")),
            ("stepper", .stepper(key: "n", range: 0...10, step: 1, unit: "dk")),
            ("picker", .picker(key: "pick", options: "x, y", style: .segmented)),
            ("checklist", .checklist(key: "sel", options: "x, y", minimum: 0, maximum: 2))
        ]
        for (name, node) in nodes {
            for style in [WidgetCardSurfaceStyle.glass, .solid] {
                let image = try renderTestBitmap(
                    AnyView(WidgetRecipeView(node: node, state: state, locale: [:], accent: .green, fontScale: 1, onAction: { _, _ in })
                        .environment(\.widgetCardSurfaceStyle, style)
                        .background(Color.black)),
                    size: NSSize(width: 240, height: 120)
                )
                XCTAssertGreaterThan(renderTestForegroundPixelCount(image), 20, "\(name) \(style) drew nothing")
                if style == .glass {
                    var accented = 0
                    for y in 0..<image.pixelsHigh {
                        for x in 0..<image.pixelsWide {
                            guard let c = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), c.alphaComponent > 0.5 else { continue }
                            if c.greenComponent > c.redComponent + 0.2 && c.greenComponent > c.blueComponent + 0.2 { accented += 1 }
                        }
                    }
                    XCTAssertEqual(accented, 0, "\(name): glass must not use the accent colour")
                }
            }
        }
    }

    @MainActor
    private func renderNode(
        _ node: WidgetViewNode, state: JSONValue, onAction: @escaping (String, JSONValue) -> Void
    ) throws -> NSBitmapImageRep {
        try renderTestBitmap(
            AnyView(WidgetRecipeView(
                node: node, state: state, locale: [:], accent: .green, fontScale: 1, onAction: onAction
            ).background(Color.black)),
            size: NSSize(width: 240, height: 120)
        )
    }
}
