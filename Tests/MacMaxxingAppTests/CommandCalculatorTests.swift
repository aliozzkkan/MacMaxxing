import XCTest
@testable import MacMaxxingApp

final class CommandCalculatorTests: XCTestCase {
    func testArithmeticPrecedenceAndParentheses() {
        XCTAssertEqual(CommandCalculator.calculate("2 + 3 * 4"), "14")
        XCTAssertEqual(CommandCalculator.calculate("(2 + 3) * 4"), "20")
        XCTAssertEqual(CommandCalculator.calculate("-12 / 3"), "-4")
    }

    func testRejectsInvalidOrExecutableExpressions() {
        XCTAssertNil(CommandCalculator.calculate("1 / 0"))
        XCTAssertNil(CommandCalculator.calculate("2 +"))
        XCTAssertNil(CommandCalculator.calculate("open('file')"))
    }
}
