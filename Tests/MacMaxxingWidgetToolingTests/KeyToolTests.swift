import XCTest
@testable import MacMaxxingWidgetTooling

final class KeyToolTests: LocalizedTestCase {
    private func localDirectory() -> URL {
        ToolingFixture.temporaryDirectory().appendingPathComponent(".local/catalog-signing", isDirectory: true)
    }

    func testKeygenRefusesPathOutsideLocalDirectory() {
        let outside = ToolingFixture.temporaryDirectory().appendingPathComponent("keys")
        XCTAssertThrowsError(try KeyTool.generate(into: outside)) { error in
            XCTAssertEqual(error as? KeyToolError, .outsideLocalDirectory)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.path))
    }

    func testKeygenPrivateKeyFileIs0600() throws {
        let directory = localDirectory()
        _ = try KeyTool.generate(into: directory)
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent(KeyTool.privateKeyFileName).path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testKeygenResultNeverContainsPrivateKey() throws {
        let directory = localDirectory()
        let result = try KeyTool.generate(into: directory)
        let privateText = try String(contentsOf: directory.appendingPathComponent(KeyTool.privateKeyFileName), encoding: .utf8)
        XCTAssertFalse(privateText.isEmpty)
        XCTAssertFalse(result.keyID.contains(privateText))
        XCTAssertFalse(result.publicKeyBase64.contains(privateText))
        XCTAssertNotEqual(result.publicKeyBase64, privateText)
        XCTAssertEqual(result.keyID.count, 8)
        XCTAssertEqual(Data(base64Encoded: result.publicKeyBase64)?.count, 32)
    }

    func testKeygenDoesNotOverwriteExistingKey() throws {
        let directory = localDirectory()
        _ = try KeyTool.generate(into: directory)
        XCTAssertThrowsError(try KeyTool.generate(into: directory)) { error in
            XCTAssertEqual(error as? KeyToolError, .keyAlreadyExists)
        }
    }
}
