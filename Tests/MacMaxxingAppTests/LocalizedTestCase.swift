import Foundation
import XCTest

/// Keeps source-language expectations independent of the developer/CI locale.
/// Explicit language-negotiation tests still pass their own language lists.
class LocalizedTestCase: XCTestCase {
    private var previousArguments: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        previousArguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        var arguments = previousArguments
        arguments["AppleLanguages"] = ["tr"]
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }

    override func tearDown() {
        UserDefaults.standard.setVolatileDomain(previousArguments, forName: UserDefaults.argumentDomain)
        super.tearDown()
    }
}
