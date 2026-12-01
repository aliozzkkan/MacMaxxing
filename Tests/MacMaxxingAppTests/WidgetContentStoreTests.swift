import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetFoundation
import XCTest

@MainActor
final class WidgetContentStoreTests: XCTestCase {
    private let instance = WidgetInstanceID(
        pageID: UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!,
        widget: .package(WidgetPackageID(rawValue: "app.macmaxxing.file-shelf"))
    )

    func testRevokeOwnerInvalidatesItsHandles() throws {
        let store = WidgetContentStore()
        let file = URL(fileURLWithPath: "/tmp/report.pdf")
        let image = store.register(.image(NSImage(size: NSSize(width: 4, height: 4))), owner: .instance(instance))
        let path = store.register(.file(file), owner: .instance(instance))
        let note = store.register(.text("kasa notu"), owner: .capability("vault"))

        for handle in [image, path, note] {
            XCTAssertTrue(handle.hasPrefix("h_"), handle)
            XCTAssertNotNil(UUID(uuidString: String(handle.dropFirst(2))), handle)
        }
        XCTAssertEqual(Set([image, path, note]).count, 3)
        XCTAssertNotNil(store.image(for: image))
        XCTAssertEqual(store.fileURL(for: path), file)
        XCTAssertEqual(store.text(for: note), "kasa notu")
        // A handle resolves only to its own kind.
        XCTAssertNil(store.text(for: image))
        XCTAssertNil(store.fileURL(for: note))

        store.revoke(owner: .instance(instance))
        XCTAssertNil(store.image(for: image))
        XCTAssertNil(store.fileURL(for: path))
        XCTAssertEqual(store.text(for: note), "kasa notu", "other owners keep their handles")

        store.revoke(owner: .capability("vault"))
        XCTAssertNil(store.text(for: note))
        XCTAssertNil(store.image(for: "h_not-a-handle"))
    }

    func testImagesOverBudgetEvictLeastRecentlyUsed() throws {
        XCTAssertEqual(WidgetContentStore.imageBudgetBytes, 64 * 1_024 * 1_024)
        let store = WidgetContentStore()
        // 2048 × 2048 points at 4 bytes per pixel = 16 MiB each: four fill the budget exactly.
        func picture() -> WidgetContent { .image(NSImage(size: NSSize(width: 2_048, height: 2_048))) }
        let a = store.register(picture(), owner: .instance(instance))
        let b = store.register(picture(), owner: .instance(instance))
        let c = store.register(picture(), owner: .capability("clipboard"))
        let d = store.register(picture(), owner: .capability("clipboard"))
        XCTAssertNotNil(store.image(for: a), "within budget nothing is evicted")
        XCTAssertNotNil(store.image(for: b))

        // `a` and `b` were just used; `c` is now the least recently used image.
        _ = store.image(for: d)
        let e = store.register(picture(), owner: .capability("clipboard"))
        XCTAssertNil(store.image(for: c), "least recently used image is evicted")
        for handle in [a, b, d, e] { XCTAssertNotNil(store.image(for: handle), handle) }

        // Files and text never count against the image budget.
        let file = store.register(.file(URL(fileURLWithPath: "/tmp/a")), owner: .instance(instance))
        XCTAssertNotNil(store.fileURL(for: file))
        for handle in [a, b, d, e] { XCTAssertNotNil(store.image(for: handle), handle) }
    }

    func testViewsResolveOnlyTheirOwnAndTheirCapabilitiesHandles() {
        let store = WidgetContentStore()
        let other = WidgetInstanceID(pageID: instance.pageID, widget: .package(WidgetPackageID(rawValue: "com.example.spy")))
        let own = store.register(.text("benim"), owner: .instance(instance))
        let vault = store.register(.text("kasa"), owner: .capability("vault"))
        let foreign = store.register(.text("başkası"), owner: .instance(other))

        let mine = store.resolver(for: instance, capabilities: ["vault"])
        XCTAssertEqual(mine.text(for: own), "benim")
        XCTAssertEqual(mine.text(for: vault), "kasa")
        XCTAssertNil(mine.text(for: foreign), "another package's handle")

        let spy = store.resolver(for: other, capabilities: ["clipboard"])
        XCTAssertNil(spy.text(for: own))
        XCTAssertNil(spy.text(for: vault), "a capability the instance does not declare")
        XCTAssertEqual(spy.text(for: foreign), "başkası")
    }

    func testEntryCountIsCappedLeastRecentlyUsedFirst() {
        XCTAssertEqual(WidgetContentStore.maximumEntries, 2_000)
        let store = WidgetContentStore()
        let first = store.register(.text("0"), owner: .capability("clipboard"))
        let second = store.register(.file(URL(fileURLWithPath: "/tmp/1")), owner: .capability("clipboard"))
        for n in 2..<2_000 { _ = store.register(.text("\(n)"), owner: .capability("clipboard")) }
        _ = store.text(for: first)
        let newest = store.register(.text("new"), owner: .capability("clipboard"))
        XCTAssertNil(store.fileURL(for: second), "least recently used entry goes first")
        XCTAssertEqual(store.text(for: first), "0")
        XCTAssertEqual(store.text(for: newest), "new")
    }

    func testStoreResolvesThroughTheEnvironmentProtocol() {
        let store = WidgetContentStore()
        let handle = store.register(.text("x"), owner: .capability("c"))
        let resolver: any WidgetContentResolving = store
        XCTAssertEqual(resolver.text(for: handle), "x")
        var environment = EnvironmentValuesBox()
        environment.values.widgetContentResolver = store
        XCTAssertTrue(environment.values.widgetContentResolver === store)
    }
}

import SwiftUI

private struct EnvironmentValuesBox {
    var values = EnvironmentValues()
}
