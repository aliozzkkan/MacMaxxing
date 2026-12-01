import AppKit
import MacMaxxingCore
import SwiftUI

/// The developer panel: pick a package folder, see the last check result and the script log.
@MainActor
final class WidgetDeveloperWindowController {
    private var panel: NSPanel?
    private var session: WidgetDeveloperSession?
    private let logs: WidgetLogStore

    static let sizing = AppWindowSizing(
        defaultSize: NSSize(width: 760, height: 600),
        minimumSize: NSSize(width: 560, height: 420)
    )

    private let sizeGuard = AppWindowSizeGuard(sizing: WidgetDeveloperWindowController.sizing)

    init(logs: WidgetLogStore = .shared) {
        self.logs = logs
    }

    /// Wires the app's store and host. Call once at launch; `show()` is inert until then.
    func configure(store: WidgetPackageStore, host: PackageWidgetHost) {
        session?.detach()
        session = WidgetDeveloperSession(store: store, host: host, logs: logs)
    }

    func show() {
        let isFirstShow = self.panel == nil
        let panel = panel ?? makePanel()
        self.panel = panel
        if let session {
            panel.setSwiftUIContent(AppWindowShell(
                title: L10n.tr("Widget Geliştirici"),
                symbol: "hammer",
                onClose: { [weak panel] in panel?.close() }
            ) { WidgetDeveloperView(session: session, logs: logs) })
        }
        if isFirstShow {
            panel.place(Self.sizing, on: NSScreen.main)
        } else {
            panel.center()
        }
        panel.orderFrontRegardless()
        panel.makeKey()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.sizing.defaultSize),
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = L10n.tr("Widget Geliştirici")
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.delegate = sizeGuard
        panel.backgroundColor = NSColor(red: 0.022, green: 0.014, blue: 0.040, alpha: 1)
        panel.isReleasedWhenClosed = false
        AppWindowChrome.configure(panel)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }
}

private struct WidgetDeveloperView: View {
    @ObservedObject var session: WidgetDeveloperSession
    @ObservedObject var logs: WidgetLogStore
    @State private var filterID: String = ""
    @State private var developerMode = WidgetMarketplacePreferences().developerModeEnabled

    private var packageIDs: [String] {
        Array(Set(logs.all.map(\.packageID.rawValue))).sorted()
    }

    private var visibleLines: [WidgetLogLine] {
        logs.lines(for: filterID.isEmpty ? nil : WidgetPackageID(rawValue: filterID))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(L10n.tr("Geliştirici modu"), isOn: Binding(
                get: { developerMode },
                set: {
                    developerMode = $0
                    WidgetMarketplacePreferences().developerModeEnabled = $0
                    if !$0 { session.detach() }
                }
            ))
            HStack(spacing: 10) {
                Button(L10n.tr("Klasör Seç…")) { chooseFolder() }.disabled(!developerMode)
                if session.attachedFolder != nil {
                    Button(L10n.tr("Bırak")) { session.detach() }
                }
                Text(session.attachedFolder?.path ?? L10n.tr("Klasör seçilmedi"))
                    .foregroundStyle(.white.opacity(0.6)).lineLimit(1).truncationMode(.middle)
            }
            reportView
            HStack {
                Text(L10n.tr("Günlük")).font(.system(size: 15, weight: .semibold, design: .rounded))
                Spacer()
                Picker(L10n.tr("Paket"), selection: $filterID) {
                    Text(L10n.tr("Tümü")).tag("")
                    ForEach(packageIDs, id: \.self) { Text($0).tag($0) }
                }
                .frame(maxWidth: 260)
                Button(L10n.tr("Temizle")) { logs.clear() }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(visibleLines.enumerated()), id: \.offset) { _, line in
                        Text("\(Self.time.string(from: line.date)) [\(line.packageID.rawValue)] \(line.text)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(color(for: line.level))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.05)))
        }
        .padding(22)
    }

    @ViewBuilder private var reportView: some View {
        if let report = session.lastReport {
            if report.passed {
                Label(L10n.tr("Kontrol geçti"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Label(L10n.tr("Kontrol başarısız: önceki sürüm çalışmaya devam ediyor"), systemImage: "xmark.octagon.fill")
                        .foregroundStyle(.orange)
                    ForEach(Array(report.findings.enumerated()), id: \.offset) { _, finding in
                        Text("\(finding.code): \(finding.message)").font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
                    }
                }
            }
        }
    }

    private func chooseFolder() {
        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.allowsMultipleSelection = false
        guard AppWindowChrome.runModal(for: open, operation: { open.runModal() }) == .OK, let url = open.url else { return }
        Task { await session.attach(folder: url) }
    }

    private func color(for level: WidgetLogLine.Level) -> Color {
        switch level {
        case .log: return .white.opacity(0.85)
        case .warn: return .yellow
        case .error: return .red
        case .check: return .orange
        }
    }

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}
