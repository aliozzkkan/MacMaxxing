import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

/// `ai.usage`: whitelisted numbers only, no credentials, provider selection and its migration.
final class AIUsageCapabilityTests: LocalizedTestCase {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static let accessToken = "sk-live-ACCESS-TOKEN-0123456789"
    private static let refreshToken = "rt_REFRESH_TOKEN_abcdef"

    /// What the reader returns. Free text fields deliberately carry fixture tokens: the capability
    /// must never forward them.
    private static func snapshot() -> OfficialWidgetSnapshot {
        OfficialWidgetSnapshot(
            primaryText: "Bearer \(accessToken)",
            secondaryText: "refresh \(refreshToken)",
            rows: [
                OfficialWidgetRow(
                    id: "codex-weekly", title: "Codex Haftalık", value: "token=\(accessToken)", detail: refreshToken,
                    remainingPercent: 28, utilizationPercent: 72, resetAfterSeconds: 3_600,
                    aiUsageProviderID: "codex", metricTitle: "Haftalık"
                ),
                OfficialWidgetRow(
                    id: "claude-session", title: "Claude Oturum", value: "%59 kaldı", detail: nil,
                    remainingPercent: 59, utilizationPercent: nil, resetAfterSeconds: nil,
                    aiUsageProviderID: "claude", metricTitle: "5 saat"
                ),
                OfficialWidgetRow(
                    id: "claude-weekly", title: "Claude Haftalık", value: "x", detail: nil,
                    remainingPercent: 90, utilizationPercent: 10, resetAfterSeconds: 90_000,
                    aiUsageProviderID: "claude", metricTitle: "Haftalık"
                ),
                OfficialWidgetRow(id: "unknown", title: "Bilinmeyen araç", value: "?", remainingPercent: 5, utilizationPercent: 95)
            ]
        )
    }

    func testAIUsageSnapshotNeverContainsTokens() async throws {
        let capability = AIUsageCapability(read: { Self.snapshot() }, clock: { Self.now })

        let result = try await capability.invoke(method: "snapshot", arguments: .object(["providers": .array([.string("codex"), .string("claude"), .string("cursor")])]))

        let encoded = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        XCTAssertFalse(encoded.contains(Self.accessToken), "the access token never reaches the script")
        XCTAssertFalse(encoded.contains(Self.refreshToken), "the refresh token never reaches the script")
        XCTAssertFalse(encoded.contains("Bearer"))
        XCTAssertFalse(encoded.contains("token"))

        guard case .array(let providers)? = result["providers"] else { return XCTFail("providers") }
        XCTAssertEqual(providers.compactMap { $0["id"]?.stringValue }, ["codex", "claude", "cursor"], "requested order")
        let codex = try XCTUnwrap(providers.first)
        XCTAssertEqual(codex["name"], .string("Codex"))
        guard case .array(let codexMetrics)? = codex["metrics"] else { return XCTFail("metrics") }
        XCTAssertEqual(codexMetrics.first?["utilization"], .number(72))
        XCTAssertEqual(codexMetrics.first?["remaining"], .number(28))
        XCTAssertEqual(codexMetrics.first?["resetAt"], .number(Self.now.timeIntervalSince1970 + 3_600))
        XCTAssertEqual(codexMetrics.first?["title"], .string("Haftalık"))
        guard case .array(let claudeMetrics)? = providers[1]["metrics"] else { return XCTFail("claude metrics") }
        XCTAssertEqual(claudeMetrics.compactMap { $0["utilization"]?.doubleValue }, [41, 10], "utilization falls back to 100 - remaining")
        XCTAssertEqual(providers[2]["metrics"], .array([]), "a provider without a session has no metrics")
        XCTAssertNotNil(providers[2]["error"]?.stringValue)
    }

    func testRefreshForgetsTheCacheAndSnapshotsAreCached() async throws {
        let reads = StatusTestLockedBox(0)
        let clock = StatusTestLockedBox(Self.now)
        let capability = AIUsageCapability(
            read: { reads.value += 1; return Self.snapshot() },
            clock: { clock.value }
        )

        _ = try await capability.invoke(method: "snapshot", arguments: .object([:]))
        _ = try await capability.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(reads.value, 1, "snapshots within a minute share one read")

        let refreshed = try await capability.invoke(method: "refresh", arguments: .object([:]))
        XCTAssertEqual(refreshed, .null)
        XCTAssertEqual(reads.value, 2, "refresh reads again")

        clock.value = Self.now.addingTimeInterval(AIUsageCapability.cacheLifetime + 1)
        _ = try await capability.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(reads.value, 3, "the cache expires")
    }

    func testProviderSelectionIsValidatedAndDeclaresNoNetworkHost() throws {
        XCTAssertEqual(
            try AIUsageCapability.requestedProviders(.object([:])),
            AIUsageWidgetPreferences.defaultSelectedProviders
        )
        XCTAssertEqual(
            try AIUsageCapability.requestedProviders(.object(["providers": .array([.string("claude"), .string("claude"), .string("future-ai"), .string("codex")])])),
            [.claude, .codex],
            "repeats and ids of a newer app are skipped"
        )
        XCTAssertThrowsError(try AIUsageCapability.requestedProviders(.object(["providers": .string("codex")])))
        XCTAssertThrowsError(try AIUsageCapability.requestedProviders(.object(["providers": .array([.number(1)])])))

        let manifest = try PackageTestSupport.envelope("app.macmaxxing.ai-usage").manifest
        XCTAssertTrue(manifest.allowedNetworkHosts.isEmpty, "every HTTPS call stays inside the capability")
        XCTAssertEqual(manifest.capabilities.map(\.name), ["ai.usage"])
        XCTAssertEqual(manifest.defaultSettings["providers"], .array(AIUsageWidgetPreferences.defaultSelectedProviders.map { .string($0.rawValue) }))
    }

    func testAIUsageProvidersMigrateFromSelectedProviders() throws {
        let entry = try XCTUnwrap(PackageMigrationTable.entry(forLegacy: "aiUsage"))
        XCTAssertEqual(entry.target, .package(WidgetPackageID(rawValue: "app.macmaxxing.ai-usage"), bundled: false))
        let preference = WidgetPreferences(textOptions: [
            AIUsageWidgetPreferences.selectedProvidersKey: AIUsageWidgetPreferences.encoded([.claude, .cursor, .codex])
        ])

        let settings = entry.packageSettings(from: preference)

        XCTAssertEqual(settings["providers"], .array([.string("claude"), .string("cursor"), .string("codex")]), "the user's order is kept")
        // Never chosen: the package default applies.
        XCTAssertNil(entry.packageSettings(from: WidgetPreferences())["providers"])

        // The package edits the array; the old key follows (dual write for downgrades).
        let written = entry.preference(preference, writingBack: ["providers": .array([.string("github-copilot"), .string("claude")])])
        XCTAssertEqual(written.textOptions[AIUsageWidgetPreferences.selectedProvidersKey], "github-copilot,claude")
        XCTAssertEqual(
            AIUsageWidgetPreferences.selectedProviders(in: written),
            [.githubCopilot, .claude]
        )
    }

    // MARK: Card selection follows the widget size

    func testProviderLimitFollowsWidgetSize() {
        XCTAssertEqual(AIUsageWidgetPreferences.providerLimit(for: .oneByOne), 1)
        XCTAssertEqual(AIUsageWidgetPreferences.providerLimit(for: .twoByTwo), 2)
        XCTAssertEqual(AIUsageWidgetPreferences.providerLimit(for: .threeByThree), 3)
        XCTAssertEqual(AIUsageWidgetPreferences.providerLimit(for: .fourByFour), 4)
        XCTAssertEqual(AIUsageWidgetPreferences.providerLimit(for: .twoByThree), 2)
        for size in AppWidgetSize.allCases {
            XCTAssertLessThanOrEqual(AIUsageWidgetPreferences.providerLimit(for: size),
                                     AIUsageWidgetPreferences.maximumSelectedProviders, size.rawValue)
        }
    }

    func testSelectionRespectsSizeLimitAndKeepsAtLeastOneProvider() throws {
        let defaults: [String: JSONValue] = [:]
        XCTAssertEqual(AIUsageWidgetPreferences.selectedProviders(in: defaults, size: .twoByTwo), [.codex, .githubCopilot])

        // 2x2 is full: another provider cannot be added until one is removed.
        XCTAssertNil(AIUsageWidgetPreferences.updating(defaults, provider: .claude, isSelected: true, size: .twoByTwo))
        XCTAssertTrue(AIUsageWidgetPreferences.toggleIsDisabled(.claude, in: defaults, size: .twoByTwo))

        func stored(_ providers: [AIUsageProviderID]) -> [String: JSONValue] {
            [AIUsageWidgetPreferences.packageSettingKey: .array(providers.map { .string($0.rawValue) })]
        }
        let withoutCopilot = try XCTUnwrap(AIUsageWidgetPreferences.updating(
            defaults, provider: .githubCopilot, isSelected: false, size: .twoByTwo))
        XCTAssertEqual(withoutCopilot, [.codex])
        let withClaude = try XCTUnwrap(AIUsageWidgetPreferences.updating(
            stored(withoutCopilot), provider: .claude, isSelected: true, size: .twoByTwo))
        XCTAssertEqual(withClaude, [.codex, .claude])
        XCTAssertEqual(AIUsageWidgetPreferences.selectedProviders(in: stored(withClaude), size: .fourByFour), [.codex, .claude])

        let single = try XCTUnwrap(AIUsageWidgetPreferences.updating(
            stored(withClaude), provider: .codex, isSelected: false, size: .twoByTwo))
        XCTAssertEqual(single, [.claude])
        XCTAssertNil(AIUsageWidgetPreferences.updating(stored(single), provider: .claude, isSelected: false, size: .twoByTwo))
        XCTAssertTrue(AIUsageWidgetPreferences.toggleIsDisabled(.claude, in: stored(single), size: .twoByTwo))
    }

    func testShrinkingKeepsTheSavedSelectionAndShowsTheFirstOnes() {
        let saved: [String: JSONValue] = [AIUsageWidgetPreferences.packageSettingKey:
            .array([.string("cursor"), .string("claude"), .string("codex"), .string("github-copilot")])]
        XCTAssertEqual(AIUsageWidgetPreferences.storedProviders(in: saved), [.cursor, .claude, .codex, .githubCopilot])
        XCTAssertEqual(AIUsageWidgetPreferences.selectedProviders(in: saved, size: .twoByTwo), [.cursor, .claude])
        XCTAssertEqual(AIUsageWidgetPreferences.selectedProviders(in: saved, size: .threeByThree), [.cursor, .claude, .codex])
        XCTAssertEqual(AIUsageWidgetPreferences.selectedProviders(in: saved, size: .fourByFour).count, 4)
    }

    func testClaudeWithAnInvalidLoginIsReportedAsSignInRequiredNotHidden() throws {
        let signIn = NativeAIUsageSnapshotBuilder.claudeSignInRequired().rows
        let snapshot = OfficialWidgetSnapshot(primaryText: "", secondaryText: "", rows: signIn)
        let required = AIUsageCapability.signInRequired(in: snapshot)
        XCTAssertEqual(required, [.claude])
        let value = AIUsageCapability.value(requested: [.claude, .codex], metrics: [:], signInRequired: required)
        guard case .array(let list)? = value["providers"], let claude = list.first, let codex = list.last else {
            return XCTFail("providers missing")
        }
        XCTAssertEqual(claude["signInRequired"], .bool(true))
        XCTAssertEqual(claude["error"]?.stringValue, "Giriş gerekli")
        XCTAssertNil(codex["signInRequired"], "a provider without any session stays plain")
        XCTAssertTrue(AIUsageCapability.metrics(from: snapshot, now: Self.now).isEmpty, "no quota is invented")
    }
}
