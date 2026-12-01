import Foundation

/// One problem a static or dynamic package check found. `code` is stable and machine readable.
public struct WidgetCheckFinding: Equatable, Codable, Sendable {
    public let code: String
    public let message: String
    public let path: String?

    public init(code: String, message: String, path: String? = nil) {
        self.code = code
        self.message = message
        self.path = path
    }
}

public struct WidgetCheckReport: Equatable, Codable, Sendable {
    public var findings: [WidgetCheckFinding]
    public var passed: Bool { findings.isEmpty }

    public init(findings: [WidgetCheckFinding] = []) {
        self.findings = findings
    }
}
