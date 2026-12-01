import Foundation
import MacMaxxingCore

/// Packs a package folder into a single `.mxwidget` file after the shared validation pipeline passed.
/// A folder that fails validation is never packed.
public enum WidgetPackaging {
    public struct Result {
        public let report: WidgetCheckReport
        /// Where the package was written; nil when validation failed.
        public let file: URL?
    }

    /// `<id>-<version>.mxwidget`
    public static func defaultFileName(for manifest: WidgetPackageV2Manifest) -> String {
        "\(manifest.id.rawValue)-\(manifest.version).mxwidget"
    }

    /// `output` may be a file path (written as given), an existing directory (the default file name is
    /// used inside it) or nil (default file name in `workingDirectory`).
    public static func destination(
        for manifest: WidgetPackageV2Manifest,
        output: URL?,
        workingDirectory: URL
    ) -> URL {
        let name = defaultFileName(for: manifest)
        guard let output else { return workingDirectory.appendingPathComponent(name) }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: output.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return output.appendingPathComponent(name)
        }
        return output
    }

    public static func pack(
        directory: URL,
        output: URL?,
        workingDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true),
        options: ValidationOptions = ValidationOptions(),
        systemImageExists: ((String) -> Bool)?
    ) async throws -> Result {
        let report = await WidgetValidationPipeline.run(
            directory: directory,
            options: options,
            systemImageExists: systemImageExists
        )
        guard report.passed else { return Result(report: report, file: nil) }
        let source = try WidgetPackageDirectoryReader.read(directory: directory)
        let file = destination(for: source.envelope.manifest, output: output, workingDirectory: workingDirectory)
        try WidgetPackageDirectoryReader.pack(source).write(to: file, options: .atomic)
        return Result(report: report, file: file)
    }
}
