import Foundation

/// The static half of the validation pipeline: schema rules, declared-versus-used capabilities and
/// hosts, no dynamic host access, release notes and the size limit. Script dry runs and previews
/// are separate steps.
public enum WidgetCatalogChecks {
    static let maximumReleaseNoteCharacters = 500

    public static func run(
        _ source: WidgetPackageDirectorySource,
        systemImageExists: ((String) -> Bool)?,
        requireReleaseNotes: Bool = true
    ) -> WidgetCheckReport {
        var findings: [WidgetCheckFinding] = []
        let envelope = source.envelope
        let byteCount = (try? WidgetPackageDirectoryReader.pack(source))?.count ?? 0

        do {
            try WidgetPackageV2Validator.validate(envelope, byteCount: byteCount, systemImageExists: systemImageExists)
        } catch {
            findings.append(WidgetCheckFinding(
                code: "package.invalid",
                message: error.localizedDescription,
                path: "manifest.json"
            ))
        }
        if envelope.locales.isEmpty {
            findings.append(WidgetCheckFinding(
                code: "locale.missing",
                message: L10n.tr("Widget dil dosyaları (locales/) eksik."),
                path: "locales"
            ))
        }

        let usage = WidgetScriptStaticAnalyzer.analyze(source.script ?? envelope.script ?? "")
        let declaredCapabilities = Set(envelope.manifest.capabilities.map(\.name))
        let declaredHosts = Set(envelope.manifest.allowedNetworkHosts)

        for name in usage.capabilities.subtracting(declaredCapabilities).sorted() {
            findings.append(WidgetCheckFinding(
                code: "capability.undeclared",
                message: L10n.tr("Betik bildirilmemiş bir yetenek kullanıyor: \(name)"),
                path: "script.js"
            ))
        }
        for name in declaredCapabilities.subtracting(usage.capabilities).sorted() {
            findings.append(WidgetCheckFinding(
                code: "capability.unused",
                message: L10n.tr("Bildirilen yetenek betikte kullanılmıyor: \(name)"),
                path: "manifest.json"
            ))
        }
        for host in usage.hosts.subtracting(declaredHosts).sorted() {
            findings.append(WidgetCheckFinding(
                code: "host.undeclared",
                message: L10n.tr("Betik bildirilmemiş bir alan adına bağlanıyor: \(host)"),
                path: "script.js"
            ))
        }
        for host in declaredHosts.subtracting(usage.hosts).sorted() {
            findings.append(WidgetCheckFinding(
                code: "host.unused",
                message: L10n.tr("Bildirilen alan adına betikte hiç bağlanılmıyor: \(host)"),
                path: "manifest.json"
            ))
        }
        if usage.usesDynamicHostAccess {
            findings.append(WidgetCheckFinding(
                code: "script.dynamicHostAccess",
                message: L10n.tr("Betik yetenek adını sabit bir metin olarak vermeli; dinamik host erişimi yasak."),
                path: "script.js"
            ))
        }
        if usage.usesDynamicFetchURL {
            findings.append(WidgetCheckFinding(
                code: "script.dynamicFetchURL",
                message: L10n.tr("fetch adresi https:// ile başlayan sabit bir metin olmalı."),
                path: "script.js"
            ))
        }

        // A packed `.mxwidget` file carries no release notes (the catalog index does), so file checks skip them.
        for code in ["tr", "en"] where requireReleaseNotes {
            let note = source.releaseNotes[code]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if note.isEmpty || note.count > maximumReleaseNoteCharacters {
                findings.append(WidgetCheckFinding(
                    code: "releaseNotes.invalid",
                    message: L10n.tr("Sürüm notu eksik veya çok uzun: \(code)"),
                    path: "release-notes.json"
                ))
            }
        }
        return WidgetCheckReport(findings: findings)
    }
}
