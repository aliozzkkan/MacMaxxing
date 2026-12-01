import Foundation
import MacMaxxingCore

/// The "Şikâyet et" link of a library card (plan decision 12): opens the catalog repository's report form.
/// It carries only the package id and version, nothing personal.
enum WidgetReportURL {
    static let issuesBase = "https://github.com/aliozzkkan/macmaxxing-widgets/issues/new"

    static func make(id: WidgetPackageID, version: String) -> URL {
        var components = URLComponents(string: issuesBase)!
        components.queryItems = [
            URLQueryItem(name: "template", value: "report.yml"),
            URLQueryItem(name: "package", value: id.rawValue),
            URLQueryItem(name: "version", value: version)
        ]
        return components.url!
    }
}
