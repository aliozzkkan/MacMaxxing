import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

@MainActor
final class WidgetLogStoreTests: XCTestCase {
    private let first = WidgetPackageID(rawValue: "community.example.a")
    private let second = WidgetPackageID(rawValue: "community.example.b")

    func testLogStoreKeepsLast500Lines() {
        let store = WidgetLogStore()
        for index in 0..<(WidgetLogStore.capacity + 25) {
            store.append(.log, packageID: first, "line \(index)")
        }
        XCTAssertEqual(store.all.count, 500)
        XCTAssertEqual(store.all.first?.text, "line 25")
        XCTAssertEqual(store.all.last?.text, "line 524")
    }

    func testLogStoreFiltersByPackage() {
        let store = WidgetLogStore()
        store.append(.log, packageID: first, "a1")
        store.append(.log, packageID: second, "b1")
        store.append(.warn, packageID: first, "a2")

        XCTAssertEqual(store.lines(for: first).map(\.text), ["a1", "a2"])
        XCTAssertEqual(store.lines(for: second).map(\.text), ["b1"])
        XCTAssertEqual(store.lines(for: nil).count, 3)
        store.clear()
        XCTAssertTrue(store.lines(for: nil).isEmpty)
    }

    func testScriptConsoleErrorsAppearAsErrorLines() {
        let store = WidgetLogStore()
        store.recordScript(packageID: first, line: "merhaba")
        store.recordScript(packageID: first, line: "[community.example.a] script failed: ReferenceError: x is not defined")
        store.recordScript(packageID: first, line: "[community.example.a] host.call rejected: capability missing")

        XCTAssertEqual(store.all.map(\.level), [.log, .error, .error])
    }

    func testCheckFindingsAppearAsCheckLines() {
        let store = WidgetLogStore()
        store.append(.check, packageID: first, "manifest.id: Geçersiz kimlik")
        XCTAssertEqual(store.lines(for: first).first?.level, .check)
    }
}
