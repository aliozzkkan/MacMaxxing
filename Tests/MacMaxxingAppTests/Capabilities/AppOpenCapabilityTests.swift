import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

private final class OpenedURLs: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [URL] = []
    var all: [URL] { lock.withLock { values } }
    func append(_ url: URL) { lock.withLock { values.append(url) } }
}

final class AppOpenCapabilityTests: LocalizedTestCase {
    private func makeCapability(
        opened: OpenedURLs = OpenedURLs(),
        revealed: OpenedURLs = OpenedURLs(),
        files: [String: URL] = [:]
    ) -> AppOpenCapability {
        AppOpenCapability(
            open: { opened.append($0) },
            resolveFile: { handle, _ in files[handle] },
            reveal: { revealed.append($0) },
            quickLook: { revealed.append($0) }
        )
    }

    func testOpenURLRejectsFileAndJavascriptSchemes() async throws {
        let opened = OpenedURLs()
        let capability = makeCapability(opened: opened)
        for text in ["file:///etc/passwd", "javascript:alert(1)", "x-apple.systempreferences:com.apple.Sound-Settings.extension",
                     "ftp://example.com/a", "tel:112", "no scheme", "https://", ""] {
            do {
                _ = try await capability.invoke(method: "openURL", arguments: .object(["url": .string(text)]))
                XCTFail("\(text) must be rejected")
            } catch let error as AppOpenCapabilityError {
                XCTAssertEqual(error, .disallowedURL, text)
            }
        }
        XCTAssertEqual(opened.all, [])
        for text in ["https://macmaxxing.appnor.io", "http://localhost:3000/a", "mailto:destek@appnor.io"] {
            _ = try await capability.invoke(method: "openURL", arguments: .object(["url": .string(text)]))
        }
        XCTAssertEqual(opened.all.map(\.absoluteString), ["https://macmaxxing.appnor.io", "http://localhost:3000/a", "mailto:destek@appnor.io"])
        do {
            _ = try await capability.invoke(method: "openURL", arguments: .object([:]))
            XCTFail("a missing url is rejected")
        } catch let error as AppOpenCapabilityError {
            XCTAssertEqual(error, .disallowedURL)
        }
    }

    func testOpenSystemSettingsRejectsUnknownPane() async throws {
        let opened = OpenedURLs()
        let capability = makeCapability(opened: opened)
        XCTAssertEqual(AppOpenCapability.allowedPanes, ["sound", "privacy", "timeMachine", "bluetooth", "notifications", "general"])
        for pane in ["../../etc", "file:///", "Sound", "", "x-apple.systempreferences:com.apple.Sound-Settings.extension"] {
            do {
                _ = try await capability.invoke(method: "openSystemSettings", arguments: .object(["pane": .string(pane)]))
                XCTFail("\(pane) must be rejected")
            } catch let error as AppOpenCapabilityError {
                XCTAssertEqual(error, .unknownPane, pane)
            }
        }
        XCTAssertEqual(opened.all, [])
        for pane in AppOpenCapability.allowedPanes.sorted() {
            _ = try await capability.invoke(method: "openSystemSettings", arguments: .object(["pane": .string(pane)]))
        }
        XCTAssertEqual(opened.all.count, AppOpenCapability.allowedPanes.count)
        XCTAssertTrue(opened.all.allSatisfy { $0.scheme == "x-apple.systempreferences" })
    }

    func testRevealAndQuickLookResolveOnlyKnownHandles() async throws {
        let revealed = OpenedURLs()
        let file = URL(fileURLWithPath: "/tmp/ornek.txt")
        let capability = makeCapability(revealed: revealed, files: ["h_known": file])
        let id = WidgetInstanceID(pageID: UUID(), widget: .package(WidgetPackageID(rawValue: "app.macmaxxing.system-controls")))

        _ = try await capability.invoke(method: "reveal", arguments: .object(["handle": .string("h_known")]), from: id)
        _ = try await capability.invoke(method: "quickLook", arguments: .object(["handle": .string("h_known")]), from: id)
        XCTAssertEqual(revealed.all, [file, file])
        do {
            _ = try await capability.invoke(method: "reveal", arguments: .object(["handle": .string("h_other")]), from: id)
            XCTFail("unknown handle")
        } catch let error as AppOpenCapabilityError {
            XCTAssertEqual(error, .unknownHandle)
        }
    }

    func testEveryMethodNeedsAUserAction() async throws {
        let registry = WidgetCapabilityRegistry()
        await registry.register(makeCapability())
        for method in ["openURL", "openSystemSettings", "reveal", "quickLook"] {
            let required = await registry.requiresUserAction(AppOpenCapability.name, method: method)
            XCTAssertTrue(required, method)
        }
        XCTAssertNil(AppOpenCapability.permission)
    }
}
