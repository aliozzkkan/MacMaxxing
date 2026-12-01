import Foundation
import XCTest
@testable import MacMaxxingCore

final class PercentLocalizationTests: LocalizedTestCase {
    override func tearDown() {
        L10n.setLanguageOverride(nil)
        super.tearDown()
    }

    func testPercentFollowsEachLanguagesNaturalForm() {
        let expected: [String: String] = [
            "tr": "%67", "en": "67%", "de": "67 %", "fr": "67 %", "es": "67%",
            "ja": "67%", "ko": "67%", "zh-Hans": "67%", "zh-Hant": "67%", "ar": "67%"
        ]
        for (language, text) in expected {
            L10n.setLanguageOverride(language)
            let value = 67
            XCTAssertEqual(L10n.tr("%\(value)"), text, language)
        }
    }

    func testPercentSentencesPutTheSignAfterTheNumberInEnglish() {
        L10n.setLanguageOverride("en")
        let value = 67
        XCTAssertEqual(L10n.tr("%\(value) kaldı"), "67% remaining")
        XCTAssertEqual(L10n.tr("En az %\(value) kaldı"), "At least 67% remaining")
        L10n.setLanguageOverride("de")
        XCTAssertEqual(L10n.tr("%\(value) kaldı"), "67 % verbleibend")
        L10n.setLanguageOverride("tr")
        XCTAssertEqual(L10n.tr("%\(value) kaldı"), "%67 kaldı")
    }

    func testBluetoothBatteryRowsCarryStructuredLevelsAndLocalizedText() throws {
        let json = #"{"SPBluetoothDataType":[{"device_connected":[{"Magic Keyboard":{"device_name":"Magic Keyboard","device_isconnected":"Yes","device_batteryLevel":"18%"}}]}]}"#
        for (language, text) in [("en", "18%"), ("tr", "%18")] {
            L10n.setLanguageOverride(language)
            let snapshot = try XCTUnwrap(BluetoothBatterySnapshotParser.parse(Data(json.utf8)))
            XCTAssertEqual(snapshot.rows.first?.value, text)
            XCTAssertEqual(snapshot.rows.first?.remainingPercent, 18)
            XCTAssertNotNil(snapshot.secondaryText, language)
        }
    }

    func testUtilizationPercentSurvivesRowCopies() {
        let row = OfficialWidgetRow(id: "cpu", title: "CPU", value: "67%", utilizationPercent: 67)
        XCTAssertEqual(row.utilizationPercent, 67)
    }
}
