import Foundation
@testable import MacMaxxingApp
import XCTest

final class NativeAIUsageReadSafetyTests: LocalizedTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func validData(_ provider: NativeAIUsageDataReader.ProviderKind) -> Data {
        let text: String
        switch provider {
        case .codex: text = #"{"rate_limit":{"primary_window":{"used_percent":20,"reset_after_seconds":3600}}}"#
        case .codexResetCredits: text = #"{"available_count":0,"credits":[]}"#
        case .claude: text = #"{"five_hour":{"utilization":25,"resets_at":"2027-01-15T00:00:00Z"}}"#
        case .cursor: text = #"{"enabled":true,"planUsage":{"totalPercentUsed":44}}"#
        case .cursorPlan: text = #"{"planInfo":{"planName":"Pro"}}"#
        case .copilot: text = #"{"copilot_plan":"pro","quota_snapshots":{"premium_interactions":{"percent_remaining":41}}}"#
        case .gemini: text = #"{"buckets":[{"modelId":"fixture-model","remainingFraction":0.72}]}"#
        }
        return Data(text.utf8)
    }

    func testMalformedAndError200ResponsesPreserveEveryProviderPreviousCache() {
        for provider in NativeAIUsageDataReader.ProviderKind.allCases {
            let good = validData(provider)
            let previous = NativeAIUsageDataReader.ProviderCache(fetchedAt: now.addingTimeInterval(-301), data: good)
            for invalid in ["<html>server error</html>", "{", "{}", #"{"error":{"message":"temporary failure"}}"#] {
                let result = NativeAIUsageDataReader.providerData(provider: provider, cached: previous,
                    now: now, fetch: { Data(invalid.utf8) })
                XCTAssertEqual(result.data, good, "Provider \(provider) must retain its last usable response")
                XCTAssertTrue(result.isStale)
                XCTAssertNil(result.freshCache)
            }
        }
    }

    func testValidProviderResponsesReplaceExpiredCache() {
        for provider in NativeAIUsageDataReader.ProviderKind.allCases {
            let good = validData(provider)
            let result = NativeAIUsageDataReader.providerData(provider: provider, cached: nil,
                now: now, fetch: { good })
            XCTAssertEqual(result.data, good)
            XCTAssertEqual(result.freshCache?.data, good)
            XCTAssertEqual(result.freshCache?.fetchedAt, now)
            XCTAssertFalse(result.isStale)
        }
    }

    func testRecentValidCacheDoesNotFetchAgain() {
        let good = validData(.codex)
        let recent = NativeAIUsageDataReader.ProviderCache(fetchedAt: now.addingTimeInterval(-60), data: good)
        var fetched = false
        let result = NativeAIUsageDataReader.providerData(provider: .codex, cached: recent, now: now, fetch: {
            fetched = true; return nil
        })
        XCTAssertFalse(fetched)
        XCTAssertEqual(result.data, good)
        XCTAssertFalse(result.isStale)
        XCTAssertNil(result.freshCache)
    }

    func testPreviouslyPoisonedRecentCacheIsNotTrusted() {
        let bad = NativeAIUsageDataReader.ProviderCache(fetchedAt: now, data: Data("<html>error</html>".utf8))
        let good = validData(.codex)
        let recovered = NativeAIUsageDataReader.providerData(provider: .codex, cached: bad, now: now, fetch: { good })
        XCTAssertEqual(recovered.freshCache?.data, good)
        let failed = NativeAIUsageDataReader.providerData(provider: .codex, cached: bad, now: now, fetch: { nil })
        XCTAssertNil(failed.data)
        XCTAssertNil(failed.freshCache)
    }

    func testLegitimateEmptyAndUnlimitedResponsesAreAccepted() {
        for (provider, text) in [
            (NativeAIUsageDataReader.ProviderKind.cursor, #"{"enabled":false}"#),
            (.gemini, #"{"buckets":[]}"#),
            (.copilot, #"{"quota_snapshots":{"chat":{"unlimited":true}}}"#)
        ] {
            let result = NativeAIUsageDataReader.providerData(provider: provider, cached: nil,
                now: now, fetch: { Data(text.utf8) })
            XCTAssertNotNil(result.freshCache)
            XCTAssertFalse(result.isStale)
        }
    }

    func testUnsafeNumbersAndOversizedResponsesCannotReachCountFormattersOrCache() {
        for text in [
            #"{"available_count":1e100}"#,
            #"{"available_count":"NaN"}"#,
            #"{"available_count":"Infinity"}"#,
            #"{"available_count":-1}"#
        ] {
            XCTAssertFalse(NativeAIUsageDataReader.isValidResponse(Data(text.utf8), provider: .codexResetCredits, now: now))
        }
        let giant = Data(repeating: 32, count: NativeAIUsageDataReader.maximumResponseBytes + 1)
        XCTAssertFalse(NativeAIUsageDataReader.isValidResponse(giant, provider: .codex, now: now))
    }

    func testCancellationAfterFetchDoesNotPublishOrCacheLateResponse() async {
        let good = validData(.codex)
        let now = now
        let previous = NativeAIUsageDataReader.ProviderCache(fetchedAt: now.addingTimeInterval(-301), data: good)
        let result = await Task.detached {
            NativeAIUsageDataReader.providerData(provider: .codex, cached: previous, now: now, fetch: {
                withUnsafeCurrentTask { $0?.cancel() }
                return good
            })
        }.value
        XCTAssertEqual(result.data, good)
        XCTAssertTrue(result.isStale)
        XCTAssertNil(result.freshCache)
    }

    func testCredentialAndCacheFilesAreRejectedBeforeReadingLargeSparseBodies() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ai-read-safety-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("synthetic-no-credentials.json")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data()))
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 128 * 1_024 * 1_024)
        try handle.close()
        let start = ContinuousClock.now
        XCTAssertNil(NativeAIUsageDataReader.readCredentialData(at: file))
        XCTAssertNil(NativeAIUsageDataReader.readCacheData(at: file))
        XCTAssertLessThan(start.duration(to: .now), .seconds(1))
        XCTAssertNil(NativeAIUsageDataReader.readCredentialData(at: folder))
    }

    func testExactCredentialLimitAndLargerCacheRemainReadableWithinTheirOwnBudgets() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ai-read-exact-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("synthetic-no-credentials.json")
        let exact = Data(repeating: 32, count: NativeAIUsageDataReader.maximumCredentialBytes)
        try exact.write(to: file)
        XCTAssertEqual(NativeAIUsageDataReader.readCredentialData(at: file), exact)
        var larger = exact; larger.append(32)
        try larger.write(to: file)
        XCTAssertNil(NativeAIUsageDataReader.readCredentialData(at: file))
        XCTAssertEqual(NativeAIUsageDataReader.readCacheData(at: file), larger)
    }

    func testCredentialSymlinkKeepsNormalDotfileCompatibilityAndTargetBudget() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ai-credential-link-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appendingPathComponent("synthetic-not-real-auth.json")
        let link = folder.appendingPathComponent("auth-link.json")
        let fixture = Data(#"{"tokens":{"access_token":"fixture-only"}}"#.utf8)
        try fixture.write(to: target)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertEqual(NativeAIUsageDataReader.readCredentialData(at: link), fixture)
        let handle = try FileHandle(forWritingTo: target)
        try handle.truncate(atOffset: UInt64(NativeAIUsageDataReader.maximumCredentialBytes + 1))
        try handle.close()
        XCTAssertNil(NativeAIUsageDataReader.readCredentialData(at: link))
        try FileManager.default.removeItem(at: target)
        XCTAssertNil(NativeAIUsageDataReader.readCredentialData(at: link))
    }
}
