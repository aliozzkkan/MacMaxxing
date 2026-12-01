import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class NativeAIUsageProviderParserTests: LocalizedTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testCursorUsageAndPlanAreMapped() throws {
        let usage = json([
            "enabled": true,
            "billingCycleEnd": 1_800_259_200_000,
            "planUsage": ["totalPercentUsed": 44, "autoPercentUsed": 20, "apiPercentUsed": 24]
        ])
        let plan = json(["planInfo": ["planName": "Pro"]])

        let snapshot = try XCTUnwrap(NativeAIUsageProviderParser.cursor(
            usageData: usage,
            planData: plan,
            now: now,
            isStale: false
        ))

        XCTAssertEqual(snapshot.displayName, "Cursor")
        XCTAssertEqual(snapshot.plan, "Pro")
        XCTAssertEqual(snapshot.rows.first?.value, "%56 kaldı")
    }

    func testWindsurfCachedPlanMapsQuotaAndCredits() throws {
        let snapshot = try XCTUnwrap(NativeAIUsageProviderParser.windsurf(
            planData: json([
                "planName": "Pro",
                "quotaUsage": ["dailyRemainingPercent": 84, "weeklyRemainingPercent": 70],
                "usage": ["messages": 100, "remainingMessages": 35]
            ]),
            now: now
        ))

        XCTAssertEqual(snapshot.displayName, "Windsurf")
        XCTAssertTrue(snapshot.rows.contains { $0.id == "windsurf-daily" && $0.value == "%84 kaldı" })
        XCTAssertTrue(snapshot.rows.contains { $0.id == "windsurf-messages" && $0.value == "%35 kaldı" })
    }

    func testCopilotPremiumQuotaMapsRemainingPercentage() throws {
        let snapshot = try XCTUnwrap(NativeAIUsageProviderParser.copilot(
            data: json([
                "copilot_plan": "pro",
                "quota_reset_date": "2027-01-15T00:00:00Z",
                "quota_snapshots": [
                    "premium_interactions": ["entitlement": 300, "remaining": 123, "percent_remaining": 41]
                ]
            ]),
            now: now,
            isStale: false
        ))

        XCTAssertEqual(snapshot.displayName, "GitHub Copilot")
        XCTAssertEqual(snapshot.plan, "Pro")
        XCTAssertEqual(snapshot.rows.first?.value, "%41 kaldı")
    }

    func testGeminiBucketsMapPerModel() throws {
        let snapshot = try XCTUnwrap(NativeAIUsageProviderParser.gemini(
            data: json([
                "buckets": [[
                    "modelId": "gemini-2.5-pro",
                    "remainingFraction": 0.72,
                    "resetTime": "2027-01-15T00:00:00Z"
                ]]
            ]),
            now: now,
            isStale: false
        ))

        XCTAssertEqual(snapshot.displayName, "Gemini Code Assist")
        XCTAssertEqual(snapshot.rows.first?.value, "%72 kaldı")
    }

    private func json(_ object: Any) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }
}
