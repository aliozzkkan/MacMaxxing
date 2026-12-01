import AppKit
import MacMaxxingCore
@testable import MacMaxxingWidgetFoundation
import SwiftUI
import XCTest

/// Opt-in Markdown on the `text` node, plus the textField `submit`/`value` and textEditor `autosave` attributes.
final class ComponentKitMarkdownRenderingTests: LocalizedTestCase {
    func testRecipeDecodesMarkdownAndRequiresKitTwo() throws {
        let json = Data(#"{"type":"text","text":"**x**","style":"body","markdown":true}"#.utf8)
        let node = try JSONDecoder().decode(WidgetViewNode.self, from: json)
        XCTAssertEqual(node, .text("**x**", style: .body, markdown: true))
        XCTAssertEqual(WidgetViewNode.requiredComponentKitVersion(node), 2)
        XCTAssertEqual(WidgetViewNode.requiredComponentKitVersion(.text("x", style: .body)), 1)
        let round = try JSONDecoder().decode(WidgetViewNode.self, from: JSONEncoder().encode(node))
        XCTAssertEqual(round, node)

        let field = try JSONDecoder().decode(WidgetViewNode.self, from: Data(#"{"type":"textField","key":"k","action":"a","submit":"go","value":"state.v"}"#.utf8))
        XCTAssertEqual(field, .textField(key: "k", placeholder: "", action: "a", submit: "go", value: "state.v"))
        let editor = try JSONDecoder().decode(WidgetViewNode.self, from: Data(#"{"type":"textEditor","handle":"h","action":"s","autosave":true}"#.utf8))
        XCTAssertEqual(editor, .textEditor(handle: "h", action: "s", autosave: true))
    }

    func testMarkdownSubsetStripsLinksImagesAndHTML() {
        let source = "# Başlık\n- **kalın** ve *eğik*\n1. bir\n> alıntı\n[site](https://example.com) ![alt](https://example.com/x.png) <b>html</b>\n```\ncode *kalın değil*\n```\n---"
        let attributed = ComponentKitMarkdown.attributed(source)
        let plain = String(attributed.characters)
        XCTAssertTrue(plain.contains("Başlık"))
        XCTAssertTrue(plain.contains("• kalın ve eğik"))
        XCTAssertTrue(plain.contains("1. bir"))
        XCTAssertTrue(plain.contains("▎ alıntı"))
        XCTAssertTrue(plain.contains("code *kalın değil*"), "fenced code is literal")
        XCTAssertTrue(plain.contains("site"))
        XCTAssertFalse(plain.contains("https://"), "link and image destinations are dropped")
        XCTAssertFalse(attributed.runs.contains { $0.link != nil || $0.imageURL != nil })
        XCTAssertFalse(plain.contains("```"))
        let heading = attributed.runs.first { String(attributed[$0.range].characters).contains("Başlık") }
        XCTAssertTrue(heading?.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
    }

    func testMarkdownIsBounded() {
        let long = String(repeating: "satır\n", count: 5_000)
        let plain = String(ComponentKitMarkdown.attributed(long).characters)
        XCTAssertLessThanOrEqual(plain.split(separator: "\n").count, ComponentKitMarkdown.maximumLines)
    }

    @MainActor
    func testMarkdownTextNodeRenders() throws {
        let node = WidgetViewNode.text("{{state.note}}", style: .body, markdown: true)
        let state = JSONValue.object(["note": .string("# Başlık\n- bir\n- **iki**\n\n`kod`")])
        let image = try renderTestBitmap(
            AnyView(WidgetRecipeView(node: node, state: state, locale: [:], accent: .green, fontScale: 1, onAction: { _, _ in })
                .background(Color.black)),
            size: NSSize(width: 240, height: 120)
        )
        XCTAssertGreaterThan(renderTestForegroundPixelCount(image), 100)
    }
}
