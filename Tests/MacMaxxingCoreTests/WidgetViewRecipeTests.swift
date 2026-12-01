import Foundation
import XCTest
@testable import MacMaxxingCore

final class WidgetViewRecipeTests: LocalizedTestCase {
    override func tearDown() {
        L10n.setLanguageOverride(nil)
        super.tearDown()
    }

    func testDecodesNestedRecipe() throws {
        let json = #"{"type":"vstack","children":[{"type":"ring","label":"CPU","percent":"{{state.cpu}}"}]}"#
        let node = try JSONDecoder().decode(WidgetViewNode.self, from: Data(json.utf8))
        XCTAssertEqual(node, .vstack(spacing: nil, children: [.ring(label: "CPU", percent: "{{state.cpu}}")]))
        // ring/vstack are version-1 nodes; `currentVersion` moved to 2 with the wave A/B parts.
        XCTAssertEqual(WidgetViewNode.requiredComponentKitVersion(node), 1)
    }

    func testUnknownNodeTypeFailsDecoding() {
        XCTAssertThrowsError(try JSONDecoder().decode(WidgetViewNode.self, from: Data(#"{"type":"webview"}"#.utf8))) {
            XCTAssertTrue($0 is DecodingError)
        }
    }

    func testEveryNodeRoundTrips() throws {
        let node = WidgetViewNode.vstack(spacing: 4, children: [
            .hstack(spacing: nil, children: [.symbol("cpu"), .spacer, .text("a", style: .title)]),
            .value(label: "l", value: "v", unit: "%"), .bar(label: "b", percent: "1"),
            .rows(items: "state.p", title: "name", value: "cpu"),
            .chart(kind: .line, series: "state.h", isLive: true),
            .badge(text: "x", tone: .critical), .button(title: "t", symbol: nil, action: "go"),
            .toggle(title: "t", key: "k"), .when(condition: "state.on", then: .spacer)
        ])
        let data = try JSONEncoder().encode(node)
        XCTAssertEqual(try JSONDecoder().decode(WidgetViewNode.self, from: data), node)
    }

    func testResolvesStateAndTranslationPlaceholders() {
        let s = WidgetBindingResolver.string(
            "{{t.cpu}}: {{state.cpu.value}}%",
            state: .object(["cpu": .object(["value": .number(42)])]),
            locale: ["cpu": "İşlemci"]
        )
        XCTAssertEqual(s, "İşlemci: 42%")
    }

    func testMissingPathResolvesToEmptyString() {
        XCTAssertEqual(WidgetBindingResolver.string("a{{state.x.y}}b{{t.nope}}c", state: .object([:]), locale: [:]), "abc")
        XCTAssertNil(WidgetBindingResolver.value("state.x", state: .object([:])))
    }

    func testNumberFormattingDropsTrailingZero() {
        L10n.setLanguageOverride("en")
        let resolve = { (n: Double) in WidgetBindingResolver.string("{{state.n}}", state: .object(["n": .number(n)]), locale: [:]) }
        XCTAssertEqual(resolve(42.0), "42")
        XCTAssertEqual(resolve(42.5), "42.5")
        L10n.setLanguageOverride("tr")
        XCTAssertEqual(resolve(42.5), "42,5")
    }

    func testTruthiness() {
        let state = JSONValue.object(["on": .bool(true), "off": .bool(false), "n": .number(0), "list": .array([.null])])
        XCTAssertTrue(WidgetBindingResolver.truthy("state.on", state: state))
        XCTAssertFalse(WidgetBindingResolver.truthy("state.off", state: state))
        XCTAssertFalse(WidgetBindingResolver.truthy("state.n", state: state))
        XCTAssertTrue(WidgetBindingResolver.truthy("state.list", state: state))
        XCTAssertFalse(WidgetBindingResolver.truthy("state.missing", state: state))
    }

    // MARK: Kit version 2 (waves A and B)

    private func decode(_ json: String) throws -> WidgetViewNode {
        try JSONDecoder().decode(WidgetViewNode.self, from: Data(json.utf8))
    }

    func testNewNodesDecodeAndRequireKitVersionTwo() throws {
        XCTAssertEqual(ComponentKit.currentVersion, 2)
        let nodes = [
            #"{"type":"list","items":"state.rows","menu":[{"title":"Sil","action":"delete","confirm":{"title":"t","message":"m","destructiveTitle":"d"}}]}"#,
            #"{"type":"textField","key":"q","placeholder":"Ara","action":"search"}"#,
            #"{"type":"picker","key":"k","options":"a,b","style":"segmented"}"#,
            #"{"type":"stepper","key":"n","min":1,"max":9,"step":2,"unit":"dk"}"#,
            #"{"type":"slider","key":"v","min":0,"max":1,"step":0.1,"action":"vol"}"#,
            #"{"type":"checklist","key":"c","options":"state.opts","minimum":1,"maximum":3}"#,
            #"{"type":"appPicker","key":"apps"}"#,
            #"{"type":"countdown","until":"state.end"}"#,
            #"{"type":"elapsed","base":"state.b","rate":"state.r","at":"state.t"}"#,
            #"{"type":"progress","value":"state.v","total":"state.t","label":"x"}"#,
            #"{"type":"donut","items":"state.parts","unit":"GB"}"#,
            #"{"type":"image","handle":"{{state.h}}"}"#,
            #"{"type":"grid","items":"state.shots","columns":3}"#,
            #"{"type":"dragSource","handle":"h","child":{"type":"spacer"}}"#,
            #"{"type":"dropTarget","accepts":["file","text"],"action":"drop","child":{"type":"spacer"}}"#,
            #"{"type":"mediaTransport","state":"state.playing","actions":{"playPause":"toggle","next":"next"}}"#,
            #"{"type":"scrubber","elapsed":"a","duration":"b","rate":"c","at":"d","action":"seek"}"#,
            #"{"type":"textEditor","handle":"h","action":"save"}"#,
            #"{"type":"button","title":"t","action":"a","confirm":{"title":"t","message":"m","destructiveTitle":"d"}}"#,
            #"{"type":"chart","kind":"line","series":"state.h","legend":true}"#
        ]
        for json in nodes {
            let node = try decode(json)
            XCTAssertEqual(WidgetViewNode.requiredComponentKitVersion(node), 2, json)
            let again = try JSONDecoder().decode(WidgetViewNode.self, from: JSONEncoder().encode(node))
            XCTAssertEqual(again, node, json)
        }
        // A kit 1 recipe stays kit 1.
        XCTAssertEqual(WidgetViewNode.requiredComponentKitVersion(try decode(#"{"type":"chart","kind":"bar","series":"s"}"#)), 1)
        XCTAssertEqual(WidgetViewNode.requiredComponentKitVersion(try decode(#"{"type":"button","title":"t","action":"a"}"#)), 1)
        // A kit 2 child lifts its container.
        let nested = try decode(#"{"type":"vstack","children":[{"type":"when","condition":"c","then":{"type":"appPicker","key":"a"}}]}"#)
        XCTAssertEqual(WidgetViewNode.requiredComponentKitVersion(nested), 2)
    }

    func testNonFiniteNumbersRenderEmpty() {
        for number in [Double.nan, .infinity, -.infinity] {
            XCTAssertEqual(
                WidgetBindingResolver.string("[{{state.x}}]", state: .object(["x": .number(number)]), locale: [:]),
                "[]"
            )
        }
        XCTAssertEqual(WidgetBindingResolver.string("{{state.x}}", state: .object(["x": .number(3)]), locale: [:]), "3")
    }

    func testDecodeDefaultsAndSpacedPlaceholderForms() throws {
        let list = try decode(#"{"type":"list","items":"state.rows"}"#)
        XCTAssertEqual(list, .list(
            items: "state.rows", id: "id", title: "title", detail: nil, symbol: nil, image: nil,
            action: nil, menu: [], selection: nil, emptyText: ""
        ))
        XCTAssertEqual(
            try decode(#"{"type":"picker","key":"k","options":"a"}"#),
            .picker(key: "k", options: "a", style: .menu)
        )
        XCTAssertEqual(
            try decode(#"{"type":"countdown","until":"u"}"#), .countdown(until: "u", style: .value)
        )
        XCTAssertEqual(
            try decode(#"{"type":"image","handle":"h"}"#),
            .image(handle: "h", fallbackSymbol: "photo", shape: .rounded)
        )
        // Spaces inside the braces, and the bare path form, both resolve.
        let state: JSONValue = .object(["a": .object(["b": .number(7)])])
        XCTAssertEqual(WidgetBindingResolver.string("{{ state.a.b }}", state: state, locale: [:]), "7")
        XCTAssertEqual(WidgetBindingResolver.value("{{ state.a.b }}", state: state), .number(7))
        XCTAssertEqual(WidgetBindingResolver.value("a.b", state: state), .number(7))
        // Reversed ranges are normalised.
        XCTAssertEqual(
            try decode(#"{"type":"stepper","key":"k","min":9,"max":1}"#),
            .stepper(key: "k", range: 1...9, step: 1, unit: nil)
        )
    }

    func testNewContainerNodesAreTraversedByTheViewLimits() throws {
        XCTAssertEqual(WidgetViewNode.dragSource(handle: "h", child: .spacer).childNodes, [.spacer])
        XCTAssertEqual(WidgetViewNode.dropTarget(accepts: [.file], action: "a", child: .spacer).childNodes, [.spacer])
        var deep: WidgetViewNode = .spacer
        for _ in 0..<(WidgetPackageV2Validator.maximumViewDepth + 1) {
            deep = .dropTarget(accepts: [.file], action: "a", child: deep)
        }
        var depth = 1
        var cursor = deep
        while let next = cursor.childNodes.first { depth += 1; cursor = next }
        XCTAssertGreaterThan(depth, WidgetPackageV2Validator.maximumViewDepth)
    }

    // MARK: Wave C: hero, panel, stat

    func testHeroPanelAndStatDecodeEncodeAndRequireKitTwo() throws {
        let hero = try decode(#"{"type":"text","text":"{{state.v}}","style":"hero"}"#)
        XCTAssertEqual(hero, .text("{{state.v}}", style: .hero))
        XCTAssertEqual(WidgetViewNode.requiredComponentKitVersion(hero), 2)

        let panel = try decode(#"{"type":"panel","title":"CPU","spacing":4,"children":[{"type":"spacer"},{"type":"text","text":"a"}]}"#)
        XCTAssertEqual(panel, .panel(title: "CPU", spacing: 4, children: [.spacer, .text("a", style: .body)]))
        XCTAssertEqual(WidgetViewNode.requiredComponentKitVersion(panel), 2)
        XCTAssertEqual(panel.childNodes.count, 2)
        XCTAssertEqual(try decode(#"{"type":"panel"}"#), .panel(title: nil, spacing: nil, children: []))

        let stat = try decode(#"{"type":"stat","label":"CPU","value":"{{state.cpu}}","unit":"%","tone":"warning","style":"hero"}"#)
        XCTAssertEqual(stat, .stat(label: "CPU", value: "{{state.cpu}}", unit: "%", tone: .warning, style: .hero))
        XCTAssertEqual(try decode(#"{"type":"stat","label":"a","value":"b"}"#),
                       .stat(label: "a", value: "b", unit: nil, tone: .neutral, style: .value))
        XCTAssertEqual(WidgetViewNode.requiredComponentKitVersion(stat), 2)

        for node in [hero, panel, stat] {
            XCTAssertEqual(try JSONDecoder().decode(WidgetViewNode.self, from: JSONEncoder().encode(node)), node)
        }
        // A kit 2 node inside a panel, and a panel inside a stack, lift the stack.
        let nested = try decode(#"{"type":"vstack","children":[{"type":"panel","children":[]}]}"#)
        XCTAssertEqual(WidgetViewNode.requiredComponentKitVersion(nested), 2)
        // Existing text styles stay kit 1.
        XCTAssertEqual(WidgetViewNode.requiredComponentKitVersion(try decode(#"{"type":"text","text":"a","style":"value"}"#)), 1)
    }

    func testPanelDepthCountsTowardTheViewLimit() {
        var deep: WidgetViewNode = .spacer
        for _ in 0..<(WidgetPackageV2Validator.maximumViewDepth + 1) { deep = .panel(title: nil, spacing: nil, children: [deep]) }
        var depth = 1
        var cursor = deep
        while let next = cursor.childNodes.first { depth += 1; cursor = next }
        XCTAssertGreaterThan(depth, WidgetPackageV2Validator.maximumViewDepth)
    }

    func testBlankRecipeDetection() throws {
        XCTAssertTrue(WidgetViewNode.spacer.isBlank)
        XCTAssertTrue(WidgetViewNode.vstack(spacing: nil, children: [.spacer, .hstack(spacing: nil, children: [.spacer])]).isBlank)
        XCTAssertFalse(WidgetViewNode.vstack(spacing: nil, children: [.spacer, .text("a", style: .body)]).isBlank)
        XCTAssertFalse(WidgetViewNode.panel(title: nil, spacing: nil, children: []).isBlank)
    }
}
