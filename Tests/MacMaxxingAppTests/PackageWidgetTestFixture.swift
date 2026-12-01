import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime

/// A small community package with every pilot size, a detail and a settings recipe.
/// Not System Health: that package belongs to the pilot task.
enum PackageWidgetTestFixture {
    static let packageID = WidgetPackageID(rawValue: "com.example.tile-fixture")
    static let sizes: [AppWidgetSize] = [.twoByTwo, .threeByTwo, .fourByTwo, .twoByThree, .twoByFour]

    static let script = """
    function render() {
      widget.setState({
        summary: "Her şey yolunda",
        status: "Normal",
        mode: widget.settings.mode,
        cpu: { label: "CPU", value: 38 },
        memory: { label: "Bellek", value: 67 },
        rows: [{ title: "İndirme", value: "12 Mb/sn" }, { title: "Yükleme", value: "3 Mb/sn" }],
        items: [{ label: "CPU", value: 38 }, { label: "Bellek", value: 67 }, { label: "Disk", value: 54 }]
      });
    }
    widget.onSettings(function () { render(); });
    widget.onAction(function (name) { if (name === "ping") { widget.setState({ pinged: true }); } });
    render();
    """

    static func envelope(
        id: WidgetPackageID = packageID,
        version: String = "1.0.0",
        script: String? = PackageWidgetTestFixture.script,
        capabilities: [WidgetCapabilityRequirement] = [],
        legacySource: WidgetPackageSource? = nil,
        allowedNetworkHosts: [String] = [],
        defaultSettings: [String: JSONValue] = ["mode": .string("a"), "compact": .bool(false)]
    ) -> WidgetPackageEnvelope {
        let manifest = WidgetPackageV2Manifest(
            id: id,
            version: version,
            author: WidgetPackageAuthor(name: "Örnek"),
            presentation: WidgetPackagePresentation(
                title: "Test Paketi",
                summary: "Render ve yaşam döngüsü testleri için örnek paket.",
                category: "Araçlar",
                systemImageName: "gauge.with.dots.needle.33percent",
                defaultSize: .threeByTwo,
                allowedSizes: sizes
            ),
            capabilities: capabilities,
            allowedNetworkHosts: allowedNetworkHosts,
            refreshIntervalSeconds: 60,
            defaultSettings: defaultSettings
        )
        let header: WidgetViewNode = .hstack(spacing: 8, children: [
            .vstack(spacing: 2, children: [
                .text("{{state.summary}}", style: .value),
                .text("{{state.status}}", style: .caption)
            ]),
            .spacer,
            .ring(label: "{{state.cpu.label}}", percent: "{{state.cpu.value}}")
        ])
        let compact: WidgetViewNode = .vstack(spacing: 8, children: [
            header,
            .bar(label: "{{state.memory.label}}", percent: "{{state.memory.value}}")
        ])
        let tall: WidgetViewNode = .vstack(spacing: 10, children: [
            .text("{{state.summary}}", style: .value),
            .ring(label: "{{state.cpu.label}}", percent: "{{state.cpu.value}}"),
            .bar(label: "{{state.memory.label}}", percent: "{{state.memory.value}}"),
            .rows(items: "state.rows", title: "title", value: "value")
        ])
        let views: [String: WidgetViewNode] = [
            "2x2": compact,
            "3x2": compact,
            "4x2": .vstack(spacing: 8, children: [
                .hstack(spacing: 10, children: [
                    .vstack(spacing: 2, children: [
                        .text("{{state.summary}}", style: .value),
                        .text("{{state.status}}", style: .caption)
                    ]),
                    .spacer,
                    .ring(label: "{{state.cpu.label}}", percent: "{{state.cpu.value}}"),
                    .ring(label: "{{state.memory.label}}", percent: "{{state.memory.value}}")
                ]),
                .bar(label: "{{state.memory.label}}", percent: "{{state.memory.value}}")
            ]),
            "2x3": tall,
            "2x4": .vstack(spacing: 10, children: [tall, .chart(kind: .bar, series: "state.items", isLive: true)]),
            "detail": .vstack(spacing: 12, children: [
                .hstack(spacing: 8, children: [
                    .text("{{state.summary}}", style: .title),
                    .spacer,
                    .badge(text: "{{state.status}}", tone: .positive)
                ]),
                .text("{{t.commentary}}", style: .body),
                .hstack(spacing: 14, children: [
                    .ring(label: "{{state.cpu.label}}", percent: "{{state.cpu.value}}"),
                    .ring(label: "{{state.memory.label}}", percent: "{{state.memory.value}}")
                ]),
                .chart(kind: .bar, series: "state.items", isLive: true),
                .rows(items: "state.rows", title: "title", value: "value")
            ]),
            "settings": .vstack(spacing: 8, children: [
                .toggle(title: "{{t.compact}}", key: "compact")
            ])
        ]
        return WidgetPackageEnvelope(
            manifest: manifest,
            views: views,
            script: script,
            locales: [
                "tr": ["commentary": "Kaynak kullanımı dengeli.", "compact": "Sade görünüm", "widget.title": "Deneme", "widget.summary": "Deneme paketi."],
                "en": ["commentary": "Resource use is balanced.", "compact": "Compact view", "widget.title": "Test", "widget.summary": "Test package."]
            ],
            legacySource: legacySource
        )
    }

    static func record(
        _ envelope: WidgetPackageEnvelope = PackageWidgetTestFixture.envelope(),
        origin: WidgetInstallationOrigin = .community,
        installedAt: Date = Date(timeIntervalSince1970: 1_000)
    ) -> InstalledPackageRecord {
        InstalledPackageRecord(envelope: envelope, origin: origin, installedAt: installedAt, previousVersion: nil)
    }

    static func page(id: UUID = UUID(), widgets: [DashboardWidgetID]) -> DashboardPage {
        DashboardPage(
            id: id,
            name: "Test",
            nameKind: .custom,
            visibleWidgets: widgets,
            widgetSizes: [:],
            widgetPlacements: [:],
            canvasSize: .default,
            dashboardTemplateID: nil
        )
    }

    /// The running-state model a host would publish for the fixture.
    static func runningModel(state: JSONValue = sampleState, status: WidgetRuntimeStatus = .running) -> PackageTileModel {
        let envelope = envelope()
        return PackageTileModel(
            title: envelope.manifest.presentation.title,
            symbol: envelope.manifest.presentation.systemImageName,
            accent: .action,
            envelope: envelope,
            state: state,
            status: status,
            locale: envelope.locales["tr"] ?? [:]
        )
    }

    static let sampleState: JSONValue = .object([
        "summary": .string("Her şey yolunda"),
        "status": .string("Normal"),
        "cpu": .object(["label": .string("CPU"), "value": .number(38)]),
        "memory": .object(["label": .string("Bellek"), "value": .number(67)]),
        "rows": .array([
            .object(["title": .string("İndirme"), "value": .string("12 Mb/sn")]),
            .object(["title": .string("Yükleme"), "value": .string("3 Mb/sn")])
        ]),
        "items": .array([
            .object(["label": .string("CPU"), "value": .number(38)]),
            .object(["label": .string("Bellek"), "value": .number(67)]),
            .object(["label": .string("Disk"), "value": .number(54)])
        ]),
        "settings": .object(["mode": .string("a"), "compact": .bool(false)])
    ])
}
