import Foundation
import MacMaxxingCore
import XCTest

final class OfficialWidgetSnapshotsTests: LocalizedTestCase {
    func testBuildsNativeAIUsageFromCodexAndClaudeResponses() throws {
        let codex = Data(#"{"rate_limit":{"primary_window":{"used_percent":72,"reset_at":1786582800},"secondary_window":{"used_percent":41,"reset_at":1787000000}}}"#.utf8)
        let claude = Data(#"{"five_hour":{"utilization":18,"resets_at":"2026-08-12T23:00:00Z"},"seven_day":{"utilization":55,"resets_at":"2026-08-18T20:00:00Z"}}"#.utf8)
        let now = ISO8601DateFormatter().date(from: "2026-08-12T20:00:00Z")!

        let snapshot = try XCTUnwrap(NativeAIUsageSnapshotBuilder.make(codexData: codex, claudeData: claude, now: now))

        XCTAssertEqual(snapshot.primaryText, "En az %28 kaldı")
        XCTAssertEqual(snapshot.secondaryText, "2 AI hesabı")
        XCTAssertEqual(snapshot.rows.count, 4)
        XCTAssertEqual(snapshot.rows.first(where: { $0.title == "Codex · Oturum" })?.value, "%28 kaldı")
        XCTAssertEqual(snapshot.rows.first(where: { $0.title == "Codex · Haftalık" })?.value, "%59 kaldı")
        XCTAssertEqual(snapshot.rows.first(where: { $0.title == "Claude · Oturum" })?.value, "%82 kaldı")
        XCTAssertEqual(snapshot.rows.first(where: { $0.title == "Claude · Haftalık" })?.value, "%45 kaldı")
        XCTAssertTrue(snapshot.rows.first(where: { $0.title == "Claude · Haftalık" })?.detail?.contains("Sıfırlanma:") == true)
    }

    func testClassifiesCodexWindowByDurationInsteadOfSlot() throws {
        let codex = Data(#"{"rate_limit":{"primary_window":{"used_percent":63,"limit_window_seconds":604800,"reset_after_seconds":600}}}"#.utf8)

        let snapshot = try XCTUnwrap(NativeAIUsageSnapshotBuilder.make(codexData: codex, claudeData: nil))

        XCTAssertNil(snapshot.rows.first(where: { $0.title == "Codex · Oturum" }))
        XCTAssertEqual(snapshot.rows.first(where: { $0.title == "Codex · Haftalık" })?.value, "%37 kaldı")
    }

    func testMarksCachedProviderDataAsStale() throws {
        let claude = Data(#"{"five_hour":{"utilization":18}}"#.utf8)

        let snapshot = try XCTUnwrap(NativeAIUsageSnapshotBuilder.make(
            codexData: nil,
            claudeData: claude,
            staleProviders: ["claude"]
        ))

        XCTAssertTrue(snapshot.rows[0].detail?.contains("Eski veri") == true)
    }

    func testClampsRemainingAIUsagePercentToValidRange() throws {
        let codex = Data(#"{"rate_limit":{"primary_window":{"used_percent":145,"limit_window_seconds":18000},"secondary_window":{"used_percent":-12,"limit_window_seconds":604800}}}"#.utf8)

        let snapshot = try XCTUnwrap(NativeAIUsageSnapshotBuilder.make(codexData: codex, claudeData: nil))

        XCTAssertEqual(snapshot.rows.first(where: { $0.title == "Codex · Oturum" })?.value, "%0 kaldı")
        XCTAssertEqual(snapshot.rows.first(where: { $0.title == "Codex · Haftalık" })?.value, "%100 kaldı")
    }

    func testClaudeSignInRequiredAppearsAsProviderRowWithoutQuota() throws {
        let snapshot = try XCTUnwrap(NativeAIUsageSnapshotBuilder.make(
            codexData: nil,
            claudeData: nil,
            additionalProviders: [NativeAIUsageSnapshotBuilder.claudeSignInRequired()]
        ))
        let row = try XCTUnwrap(snapshot.rows.first)
        XCTAssertEqual(snapshot.rows.count, 1)
        XCTAssertEqual(row.id, NativeAIUsageSnapshotBuilder.claudeSignInRequiredRowID)
        XCTAssertEqual(row.aiUsageProviderID, "claude")
        XCTAssertEqual(row.value, "Giriş gerekli")
        XCTAssertEqual(row.detail, "Terminalde claude ile giriş yapın")
        XCTAssertNil(row.remainingPercent)
    }

    func testNativeAIUsageRejectsInvalidProviderResponses() {
        XCTAssertNil(NativeAIUsageSnapshotBuilder.make(codexData: Data("{}".utf8), claudeData: nil))
    }

    func testDetectsCommonMeetingURL() {
        let url = MeetingURLDetector.firstURL(in: ["Katılım: https://meet.google.com/abc-defg-hij", nil])
        XCTAssertEqual(url?.absoluteString, "https://meet.google.com/abc-defg-hij")
    }

    func testParsesBluetoothBatteryFromNestedSystemProfilerJSON() throws {
        let json = #"{"SPBluetoothDataType":[{"device_connected":[{"AirPods Pro":{"device_name":"AirPods Pro","device_isconnected":"Yes","device_batteryLevelMain":"64%"}},{"Magic Keyboard":{"device_name":"Magic Keyboard","device_isconnected":"Yes","device_batteryLevel":"18%"}}]}]}"#

        let snapshot = try XCTUnwrap(BluetoothBatterySnapshotParser.parse(Data(json.utf8)))

        XCTAssertEqual(snapshot.rows.count, 2)
        XCTAssertEqual(snapshot.rows.first(where: { $0.title == "Magic Keyboard" })?.value, "%18")
        XCTAssertEqual(snapshot.secondaryText, "Magic Keyboard pili düşük")
    }

    func testBuildsTimeMachineAge() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let now = formatter.date(from: "2026-08-12-120000")!
        let snapshot = TimeMachineSnapshotBuilder.make(
            latestBackupPath: "/Volumes/Backup/2026-08-10-120000.backup",
            statusOutput: "Running = 0;",
            now: now
        )
        XCTAssertEqual(snapshot.primaryText, "2 gün önce")
    }
}
