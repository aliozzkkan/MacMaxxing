import AppKit
import MacMaxxingWidgetFoundation
import MacMaxxingCore
import SwiftUI

struct LocalServersDetailView: View {
    let rows: [OfficialWidgetRow]
    var initialSelection: String?
    let onClose: () -> Void
    /// Shows the server's working directory (or executable) in Finder.
    var onReveal: (LocalServerMetadata) -> Void = { _ in }
    /// Stops the server's process; the live detail asks for confirmation and reports failures.
    var onStop: (LocalServerMetadata) -> Void = { _ in }

    @State private var selectedRowID: String?
    private let accent = Color.green

    private var selectedRow: OfficialWidgetRow? {
        rows.first { $0.id == selectedRowID } ?? rows.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            header

            HStack(alignment: .top, spacing: 14) {
                serverList
                    .frame(width: 245)
                inspector
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .onAppear {
            selectedRowID = initialSelection ?? rows.first?.id
        }
    }

    private var header: some View {
        WidgetDetailHeader(
            icon: "server.rack",
            title: L10n.tr("Yerel Sunucular"),
            subtitle: L10n.tr("Bir porta basarak hangi uygulamaya ait olduğunu inceleyin"),
            statusTitle: L10n.tr("\(count: rows.count) port"),
            statusIcon: "network",
            tint: accent,
            onClose: onClose
        )
    }

    private var serverList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: L10n.tr("AÇIK PORTLAR"))
                Spacer()
                Text("\(rows.count)")
                    .monospacedDigit()
            }
            .detailFont(size: 10, weight: .bold)
            .foregroundStyle(WidgetInk.fg(0.42))

            ScrollView(showsIndicators: false) {
                VStack(spacing: 7) {
                    ForEach(rows) { row in
                        serverButton(row)
                    }
                }
            }
            .appScrollStyle()
        }
    }

    private func serverButton(_ row: OfficialWidgetRow) -> some View {
        let isSelected = selectedRow?.id == row.id
        return Button {
            selectedRowID = row.id
        } label: {
            HStack(spacing: 9) {
                Circle()
                    .fill(accent.opacity(isSelected ? 1 : 0.55))
                    .frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(row.title)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(row.value)
                            .monospacedDigit()
                            .foregroundStyle(accent.opacity(0.95))
                    }
                    Text(row.localServer?.purpose ?? row.detail ?? L10n.tr("Yerel TCP servisi"))
                        .detailFont(size: 9, weight: .semibold)
                        .lineLimit(2)
                        .foregroundStyle(WidgetInk.fg(0.38))
                }
                .detailFont(size: 11, weight: .bold)
                .foregroundStyle(WidgetInk.fg(isSelected ? 0.94 : 0.72))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? AnyShapeStyle(accent.opacity(0.13)) : AnyShapeStyle(WidgetInk.fg(0.04)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isSelected ? accent.opacity(0.55) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .appInteractiveHover(cornerRadius: 12)
    }

    @ViewBuilder
    private var inspector: some View {
        if let row = selectedRow, let metadata = row.localServer {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 11) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title)
                                .detailFont(size: 19, weight: .bold)
                                .foregroundStyle(WidgetInk.fg(0.94))
                            Text(verbatim: L10n.tr("Port \(metadata.port) · \(metadata.protocolHint)"))
                                .detailFont(size: 11, weight: .bold)
                                .foregroundStyle(accent.opacity(0.86))
                        }
                        Spacer()
                        Text(scopeText(metadata.address))
                            .detailFont(size: 9, weight: .bold)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(scopeColor(metadata.address).opacity(0.14)))
                            .foregroundStyle(scopeColor(metadata.address))
                    }

                    detailSection(title: L10n.tr("BU NE İŞE YARIYOR?"), value: metadata.purpose)

                    HStack(spacing: 8) {
                        infoTile(title: L10n.tr("İŞLEM"), value: "PID \(metadata.pid)")
                        infoTile(title: L10n.tr("ADRES"), value: metadata.address)
                        infoTile(title: L10n.tr("PROTOKOL"), value: metadata.protocolHint)
                    }

                    if let directory = metadata.workingDirectory, directory != "/" {
                        detailSection(title: L10n.tr("PROJE / ÇALIŞMA KLASÖRÜ"), value: directory, monospaced: true)
                    }
                    if let command = metadata.commandLine {
                        detailSection(title: L10n.tr("ÇALIŞTIRMA KOMUTU"), value: command, monospaced: true)
                    }

                    if revealPath(for: metadata) != nil {
                        Button {
                            onReveal(metadata)
                        } label: {
                            Label(L10n.tr("Finder’da Göster"), systemImage: "folder")
                                .detailFont(size: 11, weight: .bold)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(Capsule().fill(accent.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(accent.opacity(0.92))
                        .appInteractiveHover()
                    }
                    Button(role: .destructive) {
                        onStop(metadata)
                    } label: {
                        Label(L10n.tr("İşlemi durdur"), systemImage: "stop.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .appScrollStyle()
        } else {
            VStack(spacing: 9) {
                Image(systemName: "network.slash")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(accent.opacity(0.7))
                Text(verbatim: L10n.tr("İncelenecek açık port yok"))
                    .detailFont(size: 13, weight: .bold)
                    .foregroundStyle(WidgetInk.fg(0.72))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func detailSection(title: String, value: String, monospaced: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .detailFont(size: 9, weight: .bold)
                .foregroundStyle(WidgetInk.fg(0.36))
            Text(value)
                .font(.system(size: monospaced ? 10 : 11, weight: .semibold, design: monospaced ? .monospaced : .rounded))
                .foregroundStyle(WidgetInk.fg(0.76))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(WidgetInk.fg(0.04)))
    }

    private func infoTile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .detailFont(size: 8, weight: .bold)
                .foregroundStyle(WidgetInk.fg(0.32))
            Text(value)
                .detailFont(size: 10, weight: .bold)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(WidgetInk.fg(0.72))
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(WidgetInk.fg(0.04)))
    }

    private func scopeText(_ address: String) -> String {
        if address == "127.0.0.1" || address == "::1" || address == "localhost" { return L10n.tr("Yalnızca bu Mac") }
        if address == "*" || address == "0.0.0.0" || address == "::" { return L10n.tr("Yerel ağa açık") }
        return address
    }

    private func scopeColor(_ address: String) -> Color {
        ["127.0.0.1", "::1", "localhost"].contains(address) ? .green : .orange
    }

    private func revealPath(for metadata: LocalServerMetadata) -> String? {
        if let directory = metadata.workingDirectory, directory != "/" { return directory }
        return metadata.executablePath
    }
}
