import CryptoKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

public struct ValidationOptions: Sendable {
    public var registry: [String: WidgetRegistryEntry]?
    public var submitter: String?
    public var published: (version: String, sha256: String)?
    public var screenshotsDirectory: URL?
    public var skipDryRun: Bool

    public init(
        registry: [String: WidgetRegistryEntry]? = nil,
        submitter: String? = nil,
        published: (version: String, sha256: String)? = nil,
        screenshotsDirectory: URL? = nil,
        skipDryRun: Bool = false
    ) {
        self.registry = registry
        self.submitter = submitter
        self.published = published
        self.screenshotsDirectory = screenshotsDirectory
        self.skipDryRun = skipDryRun
    }
}

/// The single validation pipeline shared by the CLI, CI and the app's developer mode:
/// read, static checks, registry rules, script dry run, optional previews.
public enum WidgetValidationPipeline {
    public static func run(
        directory: URL,
        options: ValidationOptions,
        systemImageExists: ((String) -> Bool)?
    ) async -> WidgetCheckReport {
        let source: WidgetPackageDirectorySource
        do {
            source = try WidgetPackageDirectoryReader.read(directory: directory)
        } catch {
            return WidgetCheckReport(findings: [
                WidgetCheckFinding(code: "package.unreadable", message: error.localizedDescription, path: nil)
            ])
        }

        var findings = await checks(
            source,
            options: options,
            requireReleaseNotes: true,
            fixtures: loadFixtures(directory: directory),
            systemImageExists: systemImageExists
        )

        if let screenshots = options.screenshotsDirectory {
            findings += await renderPreviews(directory: directory, into: screenshots)
        }
        return WidgetCheckReport(findings: findings)
    }

    /// The same checks for a packed `.mxwidget` file (an envelope without a source folder): schema and
    /// registry rules plus the script static analysis. Release notes live in the catalog, not in the file,
    /// so they are not required, and there is no dry run: it needs `test/fixtures.json`, which a packed file
    /// does not carry, and without fixtures it reports false failures for scripts that read host answers.
    public static func run(
        package envelope: WidgetPackageEnvelope,
        options: ValidationOptions = ValidationOptions(),
        systemImageExists: ((String) -> Bool)?
    ) async -> WidgetCheckReport {
        var options = options
        options.skipDryRun = true
        let source = WidgetPackageDirectorySource(
            envelope: envelope,
            script: envelope.script,
            releaseNotes: [:],
            directory: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        )
        return WidgetCheckReport(findings: await checks(
            source,
            options: options,
            requireReleaseNotes: false,
            fixtures: .success(nil),
            systemImageExists: systemImageExists
        ))
    }

    /// Static checks, registry rules and the script dry run: shared by the folder and the file entry points.
    private static func checks(
        _ source: WidgetPackageDirectorySource,
        options: ValidationOptions,
        requireReleaseNotes: Bool,
        fixtures: FixtureResult,
        systemImageExists: ((String) -> Bool)?
    ) async -> [WidgetCheckFinding] {
        var findings = WidgetCatalogChecks.run(
            source,
            systemImageExists: systemImageExists,
            requireReleaseNotes: requireReleaseNotes
        ).findings

        if let registry = options.registry, let submitter = options.submitter,
           let bytes = try? WidgetPackageDirectoryReader.pack(source) {
            findings += WidgetRegistryRules.check(
                id: source.envelope.manifest.id,
                version: source.envelope.manifest.version,
                submitter: submitter,
                registry: registry,
                published: options.published,
                candidateSHA256: sha256Hex(bytes)
            )
        }

        if !options.skipDryRun {
            switch fixtures {
            case .success(let fixtures):
                findings += await WidgetScriptDryRun.run(source, fixtures: fixtures).findings
            case .failure(let finding):
                findings.append(finding)
            }
        }
        return findings
    }

    /// Stable machine readable output: `{"findings":[...],"passed":bool}` with sorted keys.
    public static func jsonOutput(_ report: WidgetCheckReport) -> String {
        struct Output: Encodable {
            let passed: Bool
            let findings: [WidgetCheckFinding]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        let data = (try? encoder.encode(Output(passed: report.passed, findings: report.findings))) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Helpers

    private enum FixtureResult {
        case success(DryRunFixtures?)
        case failure(WidgetCheckFinding)
    }

    private static func loadFixtures(directory: URL) -> FixtureResult {
        let url = directory.appendingPathComponent("test/fixtures.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return .success(nil) }
        guard let data = try? Data(contentsOf: url), let fixtures = try? JSONDecoder().decode(DryRunFixtures.self, from: data) else {
            return .failure(WidgetCheckFinding(
                code: "fixtures.invalid",
                message: L10n.tr("test/fixtures.json okunamadı veya geçersiz."),
                path: "test/fixtures.json"
            ))
        }
        return .success(fixtures)
    }

    /// Re-reads the folder on the main actor so no non-Sendable package value crosses isolation.
    @MainActor
    private static func renderPreviews(directory: URL, into screenshots: URL) -> [WidgetCheckFinding] {
        do {
            let source = try WidgetPackageDirectoryReader.read(directory: directory)
            _ = try WidgetPreviewRenderer.render(source, into: screenshots)
            return []
        } catch {
            return [WidgetCheckFinding(code: "preview.failed", message: error.localizedDescription, path: nil)]
        }
    }
}
