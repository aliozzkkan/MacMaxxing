import Foundation
import XCTest

enum ToolingFixture {
    static var validDirectory: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/valid")
    }

    static func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tooling-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A temp copy of the valid fixture; `edit` mutates it.
    static func copy(to parent: URL? = nil, name: String = "package", _ edit: (URL) throws -> Void = { _ in }) throws -> URL {
        let directory = (parent ?? temporaryDirectory()).appendingPathComponent(name, isDirectory: true)
        try FileManager.default.copyItem(at: validDirectory, to: directory)
        try edit(directory)
        return directory
    }

    static func editManifest(_ directory: URL, _ change: (inout [String: Any]) -> Void) throws {
        let url = directory.appendingPathComponent("manifest.json")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        change(&object)
        try JSONSerialization.data(withJSONObject: object).write(to: url)
    }
}
