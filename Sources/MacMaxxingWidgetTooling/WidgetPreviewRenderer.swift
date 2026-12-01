import AppKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

public enum WidgetPreviewError: Error, LocalizedError {
    case renderFailed(String)

    public var errorDescription: String? {
        switch self {
        case .renderFailed(let key): return L10n.tr("Önizleme çizilemedi: \(key)")
        }
    }
}

/// Renders every supported size plus `detail` to PNG with the real Component Kit views at the
/// dashboard grid's real tile size.
public enum WidgetPreviewRenderer {
    /// Takes the directory source (the brief's `WidgetPackageSource` is the v1 data enum in this codebase).
    @MainActor
    public static func render(_ source: WidgetPackageDirectorySource, into directory: URL) throws -> [String: URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let envelope = source.envelope
        let locale = envelope.locales["tr"] ?? envelope.locales["en"] ?? envelope.locales.values.first ?? [:]
        let state: JSONValue = .object(["settings": .object(envelope.manifest.defaultSettings)])

        var jobs: [(key: String, size: CGSize)] = []
        for size in envelope.manifest.presentation.allowedSizes {
            jobs.append((size.rawValue, tileSize(size)))
        }
        if envelope.views["detail"] != nil {
            let width = NotchPanelLayout.dashboardCanvasWidth(for: .default)
            jobs.append(("detail", CGSize(width: width, height: NotchPanelLayout.dashboardPopupHeight)))
        }

        var written: [String: URL] = [:]
        for job in jobs {
            guard let node = envelope.views[job.key] else { throw WidgetPreviewError.renderFailed(job.key) }
            let view = WidgetRecipeView(node: node, state: state, locale: locale, accent: .blue, fontScale: 1, onAction: { _, _ in })
                .padding(12)
                .frame(width: job.size.width, height: job.size.height, alignment: .topLeading)
                .background(Color.black)
                .environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let image = renderer.nsImage,
                  let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]),
                  !png.isEmpty else {
                throw WidgetPreviewError.renderFailed(job.key)
            }
            let url = directory.appendingPathComponent("\(job.key).png")
            try png.write(to: url)
            written[job.key] = url
        }
        return written
    }

    /// "CxR" raw value -> grid tile size in points.
    static func tileSize(_ size: AppWidgetSize) -> CGSize {
        let parts = size.rawValue.split(separator: "x").compactMap { Double($0) }
        let columns = parts.first ?? 1
        let rows = parts.count > 1 ? parts[1] : 1
        return CGSize(
            width: columns * NotchPanelLayout.dashboardGridRowHeight + (columns - 1) * NotchPanelLayout.dashboardGridColumnSpacing,
            height: rows * NotchPanelLayout.dashboardGridRowHeight + (rows - 1) * NotchPanelLayout.dashboardGridRowSpacing
        )
    }
}
