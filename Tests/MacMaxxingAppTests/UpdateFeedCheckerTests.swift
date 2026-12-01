import Foundation
@testable import MacMaxxingApp
import XCTest

final class UpdateFeedCheckerTests: LocalizedTestCase {
    func testAcceptsRSSFeed() {
        let data = Data("<?xml version=\"1.0\"?><rss version=\"2.0\"><channel /></rss>".utf8)

        XCTAssertEqual(
            UpdateFeedChecker.validate(data: data, statusCode: 200),
            .available
        )
    }

    func testExplainsMissingFeedWithoutOpeningSparkle() {
        XCTAssertEqual(
            UpdateFeedChecker.validate(data: Data(), statusCode: 404),
            .unavailable("Güncelleme kanalı henüz yayınlanmamış")
        )
    }

    func testRejectsNonRSSResponse() {
        let data = Data("<html><body>GitHub Pages</body></html>".utf8)

        XCTAssertEqual(
            UpdateFeedChecker.validate(data: data, statusCode: 200),
            .unavailable("Güncelleme sunucusu geçersiz yanıt verdi")
        )
    }
}
