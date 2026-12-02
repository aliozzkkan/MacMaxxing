import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

extension SettingsPanelView {
    var permissionsSection: some View {
        settingsCard(title: L10n.tr("İzinler"), systemImage: "lock.shield") {
            VStack(spacing: 10) {
                Text(L10n.tr("Yalnızca kullanacağınız özelliklere izin verin. Düğmeler ilgili macOS penceresini açar; son onayı siz verirsiniz."))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)

                let askable = PermissionCenter.requestable(in: refreshedPermissions ?? permissions)
                if !askable.isEmpty {
                    Button {
                        requestAllPermissions(askable)
                    } label: {
                        Label(L10n.tr("Sorulmamış izinlerin hepsini iste (\(askable.count))"), systemImage: "checkmark.shield")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(permissionInProgress != nil)
                    .appInteractiveHover()
                    .accessibilityIdentifier("permission-request-all")
                }

                ForEach(refreshedPermissions ?? permissions) { item in
                    permissionRow(item).id(item.kind)
                }

                Button {
                    refreshPermissionStates()
                } label: {
                    Label(L10n.tr("İzinleri tekrar kontrol et"), systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .appInteractiveHover()
                .id("permission-refresh")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissionStates()
        }
        .onChange(of: permissions) { _, _ in refreshedPermissions = nil }
    }

    func refreshPermissionStates() {
        guard !permissionsRefreshInProgress else { return }
        permissionsRefreshInProgress = true
        Task { @MainActor in
            defer { permissionsRefreshInProgress = false }
            let scan = await Task.detached(priority: .utility) { ScreenshotHistoryReader.read() }.value
            guard !Task.isCancelled else { return }
            refreshedPermissions = PermissionCenter.snapshot(screenshotStatus: scan.scanStatus)
        }
    }

    /// Asks every not-yet-requested permission one after another; each shows its own macOS prompt.
    func requestAllPermissions(_ kinds: [PermissionKind]) {
        guard permissionInProgress == nil, let first = kinds.first else { return }
        permissionInProgress = first
        Task { @MainActor in
            defer { permissionInProgress = nil; refreshPermissionStates() }
            for kind in kinds {
                permissionInProgress = kind
                permissionFeedback[kind] = nil
                let granted = (try? await PermissionCenter.perform(.request, for: kind)) ?? false
                if !granted {
                    permissionFeedback[kind] = L10n.tr("İzin verilmedi. Yeniden izin vermek için Ayarları aç düğmesini kullanın.")
                }
            }
        }
    }

    func runPermissionAction(_ action: PermissionCenter.Action, item: PermissionItem) {
        guard permissionInProgress == nil else { return }
        permissionInProgress = item.kind
        permissionFeedback[item.kind] = nil
        Task { @MainActor in
            defer { permissionInProgress = nil; refreshPermissionStates() }
            do {
                let completed = try await PermissionCenter.perform(action, for: item.kind)
                if completed, action == .chooseFolder {
                    permissionFeedback[item.kind] = L10n.tr("Klasör erişimi kaydedildi.")
                } else if completed, action == .openSettings {
                    permissionFeedback[item.kind] = L10n.tr("Sistem Ayarları’nda MacMaxxing anahtarını açın; geri döndüğünüzde durum güncellenir.")
                } else if !completed, action == .request {
                    permissionFeedback[item.kind] = L10n.tr("İzin verilmedi. Yeniden izin vermek için Ayarları aç düğmesini kullanın.")
                }
            } catch {
                let alert = AppThemedAlert()
                alert.messageText = item.kind.title
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    func permissionRow(_ item: PermissionItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.kind.systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color(for: item.level))
                .frame(width: 30, height: 30)
                .background(Circle().fill(color(for: item.level).opacity(0.12)))

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    Text(item.kind.title)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(primaryTextColor)
                    Spacer(minLength: 0)
                    Text(item.kind == .screenshotFolder && item.level == .allowed
                         ? L10n.tr("Okunabiliyor") : item.level.label)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(color(for: item.level))
                        .multilineTextAlignment(.trailing)
                }
                Text(item.detail)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)

                if item.kind == .screenshotFolder {
                    Text(ScreenshotHistoryReader.screenshotDirectory().path)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(secondaryTextColor)
                        .lineLimit(2).truncationMode(.middle)
                        .textSelection(.enabled)
                }
                if let action = PermissionCenter.action(for: item) {
                    Button(action == .chooseFolder ? L10n.tr("Erişim Ver")
                           : action == .request ? L10n.tr("İzin iste") : L10n.tr("Ayarları aç")) {
                        runPermissionAction(action, item: item)
                    }
                    .buttonStyle(AppWindowButtonStyle())
                    .disabled(permissionInProgress != nil)
                    .accessibilityIdentifier("permission-action-\(item.kind)")
                }
                if let message = permissionFeedback[item.kind] {
                    Text(message)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(secondaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(rowSurfaceColor))
    }

    func color(for level: PermissionLevel) -> Color {
        switch level {
        case .onUse, .notRequested: return .secondary
        case .allowed:
            return .green
        case .needsAction:
            return .orange
        case .unavailable:
            return .red
        }
    }
}
