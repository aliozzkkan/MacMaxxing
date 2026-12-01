import AppKit
import Foundation
@testable import MacMaxxingApp
import XCTest

@MainActor
final class ScreenshotHistoryActionServiceTests: XCTestCase {
    func testOnlyConfirmedTrashMoveSucceeds() async throws {
        let path = "/tmp/screenshots/../Screenshot space ü.png"
        var requestedURL: URL?
        try await ScreenshotHistoryActionService.moveToTrash(path: path, recycle: { url in
            requestedURL = url
            return [url: URL(fileURLWithPath: "/tmp/Trash/Screenshot space ü.png")]
        })
        XCTAssertEqual(requestedURL?.path, "/tmp/Screenshot space ü.png")
    }

    func testEmptyResultDoesNotReportSuccess() async {
        do {
            try await ScreenshotHistoryActionService.moveToTrash(path: "/tmp/Screenshot.png", recycle: { _ in [:] })
            XCTFail("An unconfirmed move must not remove the screenshot from history")
        } catch {
            XCTAssertEqual((error as NSError).code, NSFileWriteUnknownError)
        }
    }

    func testPermissionFailureRetainsActualErrorAndFolder() async {
        let underlying = NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
        let expected = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError,
                               userInfo: [NSFilePathErrorKey: "/Volumes/External/Screenshot.png",
                                          NSUnderlyingErrorKey: underlying])
        do {
            try await ScreenshotHistoryActionService.moveToTrash(path: "/Volumes/External/Screenshot.png", trash: { _ in
                throw expected
            }, finderRecycle: { _ in false }, recycle: { _ in
                throw expected
            })
            XCTFail("Denied recycling must fail")
        } catch {
            XCTAssertEqual(error as NSError, expected)
        }
    }

    func testFinderPermissionFailureRetriesWithFileManager() async throws {
        let file = URL(fileURLWithPath: "/tmp/Screenshot space ü.png")
        var attempts: [String] = []
        try await ScreenshotHistoryActionService.moveToTrash(path: file.path, trash: { url in
            attempts.append("trash")
            XCTAssertEqual(url, file)
            return URL(fileURLWithPath: "/tmp/Trash/Screenshot space ü.png")
        }, recycle: { url in
            attempts.append("recycle")
            XCTAssertEqual(url, file)
            throw CocoaError(.fileWriteNoPermission)
        })
        XCTAssertEqual(attempts, ["recycle", "trash"])
    }

    func testConfirmedFinderMoveDoesNotRetry() async throws {
        try await ScreenshotHistoryActionService.moveToTrash(path: "/tmp/Screenshot.png", trash: { _ in
            XCTFail("A successful move must not be retried")
            return nil
        }, recycle: { url in [url: URL(fileURLWithPath: "/tmp/Trash/Screenshot.png")] })
    }

    func testTwoPermissionFailuresRetryThroughFinder() async throws {
        var requested: URL?
        try await ScreenshotHistoryActionService.moveToTrash(path: "/tmp/Screenshot ü.png", trash: { _ in
            throw CocoaError(.fileWriteNoPermission)
        }, finderRecycle: { url in
            requested = url
            return true
        }, recycle: { _ in throw CocoaError(.fileWriteNoPermission) })
        XCTAssertEqual(requested?.path, "/tmp/Screenshot ü.png")
    }

    func testFailedFinderOperationPreservesPermissionFailure() async {
        do {
            try await ScreenshotHistoryActionService.moveToTrash(path: "/tmp/Screenshot.png", trash: { _ in
                throw CocoaError(.fileWriteNoPermission)
            }, finderRecycle: { _ in false }, recycle: { _ in throw CocoaError(.fileWriteNoPermission) })
            XCTFail("A failed Finder operation must not remove the screenshot from history")
        } catch {
            XCTAssertTrue(ScreenshotFolderAccess.isPermissionError(error))
        }
    }

    func testNonPermissionFailureDoesNotRetry() async {
        do {
            try await ScreenshotHistoryActionService.moveToTrash(path: "/tmp/Screenshot.png", trash: { _ in
                XCTFail("Only permission failures should use the alternate service")
                return nil
            }, recycle: { _ in throw CocoaError(.fileNoSuchFile) })
            XCTFail("A missing screenshot cannot be recycled")
        } catch {
            XCTAssertEqual((error as NSError).code, NSFileNoSuchFileError)
        }
    }

    func testUnconfirmedFallbackDoesNotReportSuccess() async {
        do {
            try await ScreenshotHistoryActionService.moveToTrash(path: "/tmp/Screenshot.png", trash: { _ in nil },
                recycle: { _ in throw CocoaError(.fileWriteNoPermission) })
            XCTFail("An unconfirmed fallback must retain the screenshot in history")
        } catch {
            XCTAssertEqual((error as NSError).code, NSFileWriteUnknownError)
        }
    }

    func testPermissionFallbackMovesRealTemporaryFixtureToTrash() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("MacMaxxingTrashFallback-\(UUID().uuidString).png")
        let data = Data("trash fallback fixture".utf8)
        try data.write(to: file)
        var destination: URL?
        defer {
            try? FileManager.default.removeItem(at: file)
            if let destination { try? FileManager.default.removeItem(at: destination) }
        }
        try await ScreenshotHistoryActionService.moveToTrash(path: file.path, trash: { url in
            var result: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &result)
            destination = result as URL?
            return destination
        }, recycle: { _ in throw CocoaError(.fileWriteNoPermission) })
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(destination)), data)
    }

    func testDeniedUnicodeFinderOperationLeavesOriginalUntouched() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("Screenshot 9.53\u{202F}PM.png")
        let data = Data("preserve on permission failure".utf8)
        try data.write(to: file)
        XCTAssertFalse(try ScreenshotHistoryActionService.recycleThroughFinder(file, operation: { item in
            XCTAssertEqual(item, file)
            return false
        }))
        XCTAssertEqual(try Data(contentsOf: file), data)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [file.lastPathComponent])
    }

    func testMissingFileErrorIsProvidedByRecycleService() async {
        do {
            try await ScreenshotHistoryActionService.moveToTrash(path: "/tmp/missing.png", recycle: { _ in
                throw CocoaError(.fileNoSuchFile)
            })
            XCTFail("A missing screenshot cannot be recycled")
        } catch {
            XCTAssertEqual((error as NSError).code, NSFileNoSuchFileError)
        }
    }

    func testSystemRecycleMovesOnlyTemporaryFixtureToTrash() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacMaxxingTrashTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Screenshot test ü.png")
        try Data("test fixture".utf8).write(to: file)
        var destination: URL?
        defer {
            if let destination { try? FileManager.default.removeItem(at: destination) }
        }
        try await ScreenshotHistoryActionService.moveToTrash(path: file.path, recycle: { url in
            let result = try await NSWorkspace.shared.recycle([url])
            destination = result[url]
            return result
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let trashed = try XCTUnwrap(destination)
        XCTAssertEqual(try Data(contentsOf: trashed), Data("test fixture".utf8))
    }
}
