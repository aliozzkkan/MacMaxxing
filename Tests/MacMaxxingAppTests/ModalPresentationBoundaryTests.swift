import XCTest

/// The dashboard and its panels float above normal windows, so a file panel run with a bare
/// `runModal()` opens behind them. Panels go through `AppWindowChrome.runModal(for:operation:)` and
/// alerts are `AppThemedAlert`s, which both lift the dialog above every visible app window.
final class ModalPresentationBoundaryTests: XCTestCase {
    func testEveryModalIsLiftedAboveTheDashboard() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("Sources/MacMaxxingApp")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != "AppWindowChrome.swift" }
        XCTAssertFalse(files.isEmpty)
        // `alert` and `confirm` are AppThemedAlert values, which present themselves above the dashboard.
        let barePanel = try NSRegularExpression(pattern: #"\b(?!alert\b|confirm\b)\w+\.runModal\(\)"#)
        let systemAlert = try NSRegularExpression(pattern: #"\bNSAlert\("#)
        var offenders: [String] = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                let range = NSRange(line.startIndex..., in: line)
                let unlifted = barePanel.firstMatch(in: line, range: range) != nil
                    && !line.contains("AppWindowChrome.runModal")
                if unlifted || systemAlert.firstMatch(in: line, range: range) != nil {
                    offenders.append("\(file.lastPathComponent):\(index + 1)")
                }
            }
        }
        XCTAssertEqual(offenders, [], "Run panels with AppWindowChrome.runModal(for:operation:) and use AppThemedAlert.")
    }
}
