import XCTest
@testable import MacMaxxingApp

final class UnitConverterTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
    private let tr = Locale(identifier: "tr_TR")

    private func value(_ input: String, file: StaticString = #filePath, line: UInt = #line) -> Double? {
        UnitConverter.convert(input, locale: en)?.value
    }

    private func assertConverts(_ input: String, _ expected: Double, accuracy: Double = 0.0001,
                                file: StaticString = #filePath, line: UInt = #line) {
        guard let result = value(input) else {
            return XCTFail("\(input) did not convert", file: file, line: line)
        }
        XCTAssertEqual(result, expected, accuracy: accuracy, input, file: file, line: line)
    }

    // MARK: Table

    func testConversionTable() {
        let table: [(String, Double)] = [
            // length
            ("12 km mil", 7.456454), ("1 mi km", 1.609344), ("1 ft cm", 30.48), ("30 cm in", 11.811024),
            ("1 in mm", 25.4), ("1 yd m", 0.9144), ("1 m ft", 3.280840), ("5 km m", 5000),
            // mass
            ("5 kg lb", 11.023113), ("1 lb oz", 16), ("1 ton kg", 1000), ("500 g kg", 0.5), ("1 kg g", 1000),
            ("16 oz lb", 1), ("2000 mg g", 2),
            // temperature
            ("72 f c", 22.222222), ("100 c f", 212), ("0 c k", 273.15), ("32 f c", 0), ("-40 c f", -40),
            ("300 k c", 26.85), ("98.6 f c", 37),
            // volume
            ("1 l ml", 1000), ("1 gal l", 3.785412), ("250 ml cup", 1.056688), ("2 l qt", 2.113376),
            // area
            ("1 ha m2", 10000), ("1 donum m2", 1000), ("1 acre m2", 4046.8564), ("1 km2 ha", 100),
            // speed
            ("100 km/h mph", 62.137119), ("10 m/s km/h", 36), ("1 kn km/h", 1.852),
            // time
            ("2 saat dk", 120), ("1 gün saat", 24), ("1 hafta gün", 7), ("90 dk saat", 1.5), ("1 yıl gün", 365),
            ("1500 ms s", 1.5),
            // data
            ("1 gb mb", 1000), ("1 gib mib", 1024), ("8 bit byte", 1), ("2 tb gb", 2000), ("1 mb kb", 1000)
        ]
        XCTAssertGreaterThanOrEqual(table.count, 30)
        for (input, expected) in table { assertConverts(input, expected) }
    }

    // MARK: Names and syntax

    func testTurkishAndEnglishNamesAgree() {
        let pairs = [("2 saat dk", "2 hours minutes"), ("3 kilometre metre", "3 kilometers meters"),
                     ("5 kilo pound", "5 kg lb"), ("1 galon litre", "1 gallon liter"),
                     ("10 santigrat fahrenheit", "10 celsius fahrenheit"), ("1 hafta gun", "1 week days")]
        for (turkish, english) in pairs {
            XCTAssertEqual(value(turkish) ?? .nan, value(english) ?? .infinity, accuracy: 0.0001, turkish)
        }
    }

    func testDiacriticsAndCaseAreIgnored() {
        assertConverts("1 GÜN SAAT", 24)
        assertConverts("1 Yıl Gün", 365)
        assertConverts("1 DÖNÜM M2", 1000)
        assertConverts("10 Km/H M/S", 2.777778)
    }

    func testConnectorsAndArrows() {
        for input in ["5 kg to lb", "5 kg in lb", "5 kg -> lb", "5 kg → lb", "5 kg = lb"] {
            assertConverts(input, 11.023113)
        }
    }

    func testInchBeatsConnectorWhenAmbiguous() {
        assertConverts("30 cm in", 11.811024)
        assertConverts("1 in in cm", 2.54)
    }

    func testAttachedUnitAndSignedNumbers() {
        assertConverts("12km mil", 7.456454)
        assertConverts("-10c f", 14)
        assertConverts("+5 km m", 5000)
    }

    func testDecimalSeparators() {
        assertConverts("1,5 km m", 1500)
        assertConverts("1.5 km m", 1500)
        assertConverts("1.234,5 m km", 1.2345)
        assertConverts("1,234.5 m km", 1.2345)
        assertConverts("1.000.000 m km", 1000)
        assertConverts(",5 km m", 500)
    }

    func testParseNumber() {
        XCTAssertEqual(UnitConverter.parseNumber("12"), 12)
        XCTAssertEqual(UnitConverter.parseNumber("12,5"), 12.5)
        XCTAssertEqual(UnitConverter.parseNumber("-0.25"), -0.25)
        XCTAssertNil(UnitConverter.parseNumber("abc"))
        XCTAssertNil(UnitConverter.parseNumber(""))
    }

    // MARK: Unsupported

    func testUnknownOrMismatchedUnitsReturnNil() {
        let rejected = ["100 usd", "100 usd eur", "100 try usd", "5 kg m", "12 km", "abc", "", "12", "12 km km",
                        "1 foo bar", "5 kg lb extra", "2 + 2", "10 c m", "1 gb sn"]
        for input in rejected {
            XCTAssertNil(UnitConverter.convert(input, locale: en), input)
        }
    }

    func testSameUnitIsNotAnAnswer() {
        XCTAssertNil(UnitConverter.convert("5 kg kilogram", locale: en))
    }

    // MARK: Formatting

    func testOutputFollowsLocale() throws {
        let turkish = try XCTUnwrap(UnitConverter.convert("500 g kg", locale: tr))
        XCTAssertEqual(turkish.copyText, "0,5 kg")
        XCTAssertEqual(turkish.display, "500 g = 0,5 kg")
        let english = try XCTUnwrap(UnitConverter.convert("500 g kg", locale: en))
        XCTAssertEqual(english.copyText, "0.5 kg")
    }

    func testResultUsesSixSignificantDigitsAndNoGrouping() throws {
        let result = try XCTUnwrap(UnitConverter.convert("12 km mil", locale: tr))
        XCTAssertEqual(result.copyText, "7,45645 mi")
        let big = try XCTUnwrap(UnitConverter.convert("1 gb kb", locale: en))
        XCTAssertEqual(big.copyText, "1000000 KB")
        let zero = try XCTUnwrap(UnitConverter.convert("32 f c", locale: en))
        XCTAssertEqual(zero.copyText, "0 °C")
    }

    func testSymbolsOfBothSides() throws {
        let result = try XCTUnwrap(UnitConverter.convert("2 saat dk", locale: tr))
        XCTAssertEqual(result.fromSymbol, "sa")
        XCTAssertEqual(result.toSymbol, "dk")
        XCTAssertEqual(result.display, "2 sa = 120 dk")
    }

    // MARK: Calculator row

    @MainActor
    func testPaletteRowPrefersCalculatorThenUnits() {
        XCTAssertEqual(PaletteInlineAnswer.row(for: "2+3*4", locale: en)?.id, "calculator")
        XCTAssertEqual(PaletteInlineAnswer.row(for: "12 km mil", locale: en)?.id, "unit-convert")
        XCTAssertNil(PaletteInlineAnswer.row(for: "100 usd", locale: en))
    }
}
