import AppKit
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class FinderServiceTests: LocalizedTestCase {
    @MainActor private func makePasteboard() -> NSPasteboard {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("MacMaxxingTests.\(UUID().uuidString)"))
        nonisolated(unsafe) let owned = pasteboard
        addTeardownBlock { owned.releaseGlobally() }
        pasteboard.clearContents()
        return pasteboard
    }

    private final class Sink {
        var urls: [URL] = []
        var texts: [String] = []
        var added = 0
    }

    @MainActor private func makeProvider(_ sink: Sink) -> FinderServicesProvider {
        FinderServicesProvider(addFiles: { sink.urls += $0 }, addText: { sink.texts.append($0) }, didAdd: { sink.added += 1 })
    }

    @MainActor func testProviderAddsFileURLsFromServicePasteboard() {
        let sink = Sink()
        let pasteboard = makePasteboard()
        let files = [URL(fileURLWithPath: "/tmp/a.txt"), URL(fileURLWithPath: "/tmp/b b.png")]
        pasteboard.writeObjects(files as [NSURL])
        XCTAssertEqual(makeProvider(sink).handleFiles(from: pasteboard), 2)
        XCTAssertEqual(sink.urls.map(\.path), ["/tmp/a.txt", "/tmp/b b.png"])
        XCTAssertEqual(sink.added, 1)
    }

    @MainActor func testProviderReadsLegacyFilenameList() {
        let sink = Sink()
        let pasteboard = makePasteboard()
        let legacy = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        pasteboard.declareTypes([legacy], owner: nil)
        pasteboard.setPropertyList(["/tmp/legacy.txt"], forType: legacy)
        XCTAssertEqual(makeProvider(sink).handleFiles(from: pasteboard), 1)
        XCTAssertEqual(sink.urls.map(\.path), ["/tmp/legacy.txt"])
    }

    @MainActor func testProviderAddsTextAndIgnoresEmpty() {
        let sink = Sink()
        let provider = makeProvider(sink)
        let pasteboard = makePasteboard()
        pasteboard.setString("  Bir not  ", forType: .string)
        XCTAssertTrue(provider.handleText(from: pasteboard))
        XCTAssertEqual(sink.texts, ["Bir not"])

        let empty = makePasteboard()
        empty.setString("   ", forType: .string)
        XCTAssertFalse(provider.handleText(from: empty))
        XCTAssertEqual(provider.handleFiles(from: makePasteboard()), 0)
        XCTAssertEqual(sink.added, 1)
    }

    @MainActor func testFeatureSetsAndClearsServicesProvider() {
        let defaults = InMemoryTestDefaults(suiteName: "FinderServiceTests-\(UUID().uuidString)")!
        let feature = FinderServiceFeature()
        let previous = NSApplication.shared.servicesProvider
        feature.start(context: .testing(defaults: defaults))
        XCTAssertTrue(NSApplication.shared.servicesProvider is FinderServicesProvider)
        feature.stop()
        XCTAssertNil(NSApplication.shared.servicesProvider)
        NSApplication.shared.servicesProvider = previous
        XCTAssertEqual(feature.id, "finder-service")
        XCTAssertTrue(feature.defaultEnabled)
    }

    // MARK: Info.plist

    private func infoPlist() throws -> [String: Any] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
        return try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    @MainActor func testInfoPlistDeclaresBothServicesWithImplementedSelectors() throws {
        let services = try XCTUnwrap(infoPlist()["NSServices"] as? [[String: Any]])
        XCTAssertEqual(services.count, 2)
        let provider = makeProvider(Sink())

        let files = try XCTUnwrap(services.first { ($0["NSMessage"] as? String) == FinderServicesProvider.filesMessage })
        XCTAssertEqual((files["NSMenuItem"] as? [String: String])?["default"], "MacMaxxing rafına ekle")
        XCTAssertEqual(files["NSPortName"] as? String, "MacMaxxing")
        XCTAssertEqual(files["NSSendFileTypes"] as? [String], ["public.item"])
        XCTAssertEqual(files["NSSendTypes"] as? [String], ["NSFilenamesPboardType"])

        let text = try XCTUnwrap(services.first { ($0["NSMessage"] as? String) == FinderServicesProvider.textMessage })
        XCTAssertEqual((text["NSMenuItem"] as? [String: String])?["default"], "MacMaxxing rafına metin ekle")
        XCTAssertEqual(text["NSPortName"] as? String, "MacMaxxing")
        XCTAssertTrue((text["NSSendTypes"] as? [String] ?? []).contains("public.plain-text"))

        for service in services {
            let message = try XCTUnwrap(service["NSMessage"] as? String)
            XCTAssertTrue(provider.responds(to: Selector("\(message):userData:error:")), message)
        }
    }

    func testServiceTitlesAreLocalizedInEveryLanguage() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let localizations = root.appendingPathComponent("Resources/Localizations")
        let languages = try FileManager.default.contentsOfDirectory(atPath: localizations.path).filter { $0.hasSuffix(".lproj") }
        XCTAssertEqual(languages.count, 16)
        for language in languages {
            let url = localizations.appendingPathComponent(language).appendingPathComponent("ServicesMenu.strings")
            let table = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], language)
            XCTAssertNotNil(table["MacMaxxing rafına ekle"], language)
            XCTAssertNotNil(table["MacMaxxing rafına metin ekle"], language)
        }
    }
}
