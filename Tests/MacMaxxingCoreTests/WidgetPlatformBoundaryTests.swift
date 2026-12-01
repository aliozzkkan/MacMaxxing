import XCTest
import MacMaxxingCore

/// Keeps every widget-specific identifier out of the host (spec §5.1): no source file under
/// `Sources/` may name an official package id, the removed built-in `AppWidget` enum, or the 30 legacy
/// raw values it had. The migration table and the legacy mapping are the only files that hold those.
///
/// Several raw values are ordinary words that other code uses legitimately (a permission kind
/// `.calendar`, the JSON key `"screenshots"`, the System Settings pane `"timeMachine"`). One such
/// coincidence is not a widget table; a `case` list or a literal list naming `tableThreshold` or more
/// different legacy widgets in one file is, and so is any construction of the removed enum.
///
/// The one exempt folder is `OfficialDetails`: the host-side registry that maps an official package
/// id to its native SwiftUI detail view has to name those ids (and only for records that are trusted
/// official; see `OfficialPackageDetails`). It is exempt by folder name, never by file, and the check
/// below fails when the folder is gone or empty.
final class WidgetPlatformBoundaryTests: XCTestCase {
    /// The two files that may name packages and legacy raw values.
    private static let allowedFiles: Set<String> = [
        "Sources/MacMaxxingCore/WidgetPlatform/PackageMigrationTable.swift",
        "Sources/MacMaxxingCore/LegacyPackageMapping.swift"
    ]
    /// Folder names (any path segment under `Sources/`) whose files may name official package ids.
    private static let allowedFolders: Set<String> = ["OfficialDetails"]
    private static let tableThreshold = 3

    private static func isInAllowedFolder(_ path: String) -> Bool {
        path.split(separator: "/").dropLast().contains { allowedFolders.contains(String($0)) }
    }

    private var packageRoot: URL {
        // Tests/MacMaxxingCoreTests/<this file> -> package root
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func word(_ text: String) -> String {
        "\\b" + NSRegularExpression.escapedPattern(for: text) + "\\b"
    }

    /// Forbidden tokens found in `text`.
    private func violations(in text: String) -> [String] {
        var found: [String] = []
        if text.contains("app.macmaxxing.") { found.append("app.macmaxxing.") }
        if text.range(of: word("AppWidget"), options: .regularExpression) != nil { found.append("AppWidget") }
        var cases: [String] = []
        var literals: [String] = []
        for raw in LegacyWidgetRawValue.all {
            let name = NSRegularExpression.escapedPattern(for: raw)
            // A widget id built from the removed enum: `.legacy(.raw)`, `.builtIn(.raw)`.
            if text.range(of: "\\.(legacy|builtIn)\\(\\.\(name)\\)", options: .regularExpression) != nil {
                found.append("widget case .\(raw)")
            }
            // `.<raw>` as a switch case and `"<raw>"` as a whole literal, on word boundaries
            // (`.calendarEvent` and `"calendars"` stay clean).
            if text.range(of: "case \\.\(name)\\b", options: .regularExpression) != nil { cases.append(raw) }
            if text.range(of: "\"\(name)\"", options: .regularExpression) != nil { literals.append(raw) }
        }
        if cases.count >= Self.tableThreshold { found.append("case list \(cases)") }
        if literals.count >= Self.tableThreshold { found.append("literal list \(literals)") }
        return found
    }

    private func swiftSources() throws -> [(path: String, url: URL)] {
        let sources = packageRoot.appendingPathComponent("Sources")
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var result: [(String, URL)] = []
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            let relative = String(file.path.dropFirst(packageRoot.path.count + 1))
            result.append((relative, file))
        }
        return result
    }

    func testCoreContainsNoWidgetIdentifiers() throws {
        let sources = try swiftSources()
        XCTAssertGreaterThan(sources.count, 100, "The scan must cover every target under Sources/")
        for allowed in Self.allowedFiles {
            XCTAssertTrue(sources.contains { $0.path == allowed }, "Stale exemption: \(allowed) not found")
        }

        for folder in Self.allowedFolders {
            XCTAssertTrue(
                sources.contains { $0.path.split(separator: "/").dropLast().contains(Substring(folder)) },
                "Stale exemption: no source file under a \(folder) folder"
            )
        }

        var violationsFound: [String] = []
        for (path, url) in sources where !Self.allowedFiles.contains(path) && !Self.isInAllowedFolder(path) {
            let text = try String(contentsOf: url, encoding: .utf8)
            violationsFound += violations(in: text).map { "\(path): \($0)" }
        }
        XCTAssertEqual(violationsFound, [], "Widget-specific identifiers outside the migration table")
    }

    func testFolderExemptionMatchesOnlyTheNamedFolder() {
        XCTAssertTrue(Self.isInAllowedFolder("Sources/MacMaxxingApp/WidgetPlatform/OfficialDetails/X.swift"))
        XCTAssertFalse(Self.isInAllowedFolder("Sources/MacMaxxingApp/WidgetPlatform/OfficialDetailsX/X.swift"))
        XCTAssertFalse(Self.isInAllowedFolder("Sources/MacMaxxingApp/OfficialDetails.swift"), "a file is not a folder")
        XCTAssertFalse(Self.isInAllowedFolder("Sources/MacMaxxingCore/Other/X.swift"))
    }

    func testLegacyRawValuesAreTheThirtyFormerAppWidgetCases() {
        XCTAssertEqual(LegacyWidgetRawValue.all.count, 30)
        XCTAssertEqual(Set(LegacyWidgetRawValue.all).count, 30)
    }

    func testNegativeControlsStillFire() {
        XCTAssertEqual(violations(in: "let id = \"app.macmaxxing.x\""), ["app.macmaxxing."])
        XCTAssertEqual(violations(in: "let w: AppWidget = value"), ["AppWidget"])
        XCTAssertEqual(violations(in: "x = DashboardWidgetID.legacy(.calendar)"), ["widget case .calendar"])
        XCTAssertEqual(violations(in: "x = .builtIn(.systemHealth)"), ["widget case .systemHealth"])
        XCTAssertEqual(
            violations(in: "switch w { case .calendar: a; case .reminders: b; case .mirror: c }"),
            ["case list [\"calendar\", \"reminders\", \"mirror\"]"]
        )
        XCTAssertEqual(
            violations(in: "let ids = [\"systemHealth\", \"nowPlaying\", \"calendar\"]"),
            ["literal list [\"nowPlaying\", \"calendar\", \"systemHealth\"]"]
        )
    }

    func testOrdinaryWordsAndWordBoundariesStayClean() {
        XCTAssertEqual(violations(in: "case .calendarEvent: break"), [])
        XCTAssertEqual(violations(in: "let key = \"calendars\""), [])
        XCTAssertEqual(violations(in: "let size: AppWidgetSize = .twoByTwo"), [])
        XCTAssertEqual(violations(in: "let pane = \"timeMachine\""), [], "one coincidence is not a widget table")
        XCTAssertEqual(violations(in: "switch kind { case .calendar: a; case .reminders: b }"), [])
    }

    func testCapabilitiesDoNotImportSwiftUI() throws {
        let folder = packageRoot.appendingPathComponent("Sources/MacMaxxingApp/WidgetPlatform/Capabilities")
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
        var scanned = 0
        var offenders: [String] = []
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            scanned += 1
            let text = try String(contentsOf: file, encoding: .utf8)
            if text.contains("import SwiftUI") || text.contains("View {") {
                offenders.append(file.lastPathComponent)
            }
        }
        XCTAssertGreaterThan(scanned, 20)
        XCTAssertEqual(offenders, [], "Capabilities serve data; the host draws every view")
    }
}
