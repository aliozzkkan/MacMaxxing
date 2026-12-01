import MacMaxxingCore
import SwiftUI

/// The single consent sheet of "Tümünü güncelle": one section per package with its release notes, new
/// permissions and new domains. Approving updates every listed package; cancelling changes nothing.
struct PackageUpdateAllView: View {
    let offers: [WidgetUpdateOffer]
    let requests: [PackageConsentRequest]
    let onApprove: () -> Void
    let onCancel: () -> Void

    private func request(for offer: WidgetUpdateOffer) -> PackageConsentRequest? {
        requests.first { $0.manifest.id == offer.id }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: L10n.tr("Tümünü güncelle"))
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.94))
                Text(verbatim: L10n.tr("\(offers.count) widget güncellenecek. Yeni yetkiler aşağıda paket paket listelenir."))
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.white.opacity(0.5))
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(offers) { offer in
                        if let request = request(for: offer) {
                            section(offer, request)
                        }
                    }
                }
            }
            .appScrollStyle()
            .frame(maxHeight: 300)

            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button(action: onCancel) {
                    Text(verbatim: L10n.tr("Vazgeç"))
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .appInteractiveHover()
                .foregroundStyle(.white.opacity(0.78))
                .keyboardShortcut(.cancelAction)

                Button(action: onApprove) {
                    Label(L10n.tr("Tümünü güncelle"), systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(Capsule().fill(Color.cyan.opacity(0.92)))
                }
                .buttonStyle(.plain)
                .appInteractiveHover()
                .foregroundStyle(Color.black.opacity(0.88))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 440, alignment: .topLeading)
        .background(appSurfaceBackground(role: .widgetLibrary, cornerRadius: 22, opacity: 0))
        .environment(\.colorScheme, .dark)
        .onExitCommand(perform: onCancel)
    }

    private func section(_ offer: WidgetUpdateOffer, _ request: PackageConsentRequest) -> some View {
        let accent: Color = request.isCommunity ? .purple : .cyan
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: request.manifest.presentation.systemImageName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(accent.opacity(0.18)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: request.manifest.presentation.title)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .foregroundStyle(.white.opacity(0.92))
                    Text(verbatim: "v\(offer.installedVersion) → v\(request.manifest.version)")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                        .foregroundStyle(.white.opacity(0.46))
                }
                Spacer(minLength: 0)
                if !request.isCommunity {
                    WidgetLibraryBadge(text: L10n.tr("Resmi"), color: .cyan, emphasized: true)
                } else {
                    WidgetLibraryBadge(text: L10n.tr("Topluluk"), color: .purple, emphasized: true)
                }
            }
            if !request.releaseNotes.isEmpty {
                Text(verbatim: request.releaseNotes)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.white.opacity(0.7))
            }
            if request.newCapabilities.isEmpty && request.newHosts.isEmpty {
                Text(verbatim: L10n.tr("Yeni yetki ya da alan adı istemiyor"))
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.42))
            }
            ForEach(request.newCapabilities, id: \.self) { capability in
                Label {
                    Text(verbatim: capability.title)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } icon: {
                    Image(systemName: capability.isSensitive ? "exclamationmark.shield.fill" : "checkmark.shield")
                }
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle((capability.isSensitive ? Color.orange : Color.white).opacity(0.82))
            }
            ForEach(request.newHosts, id: \.self) { host in
                Label {
                    Text(verbatim: host)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } icon: {
                    Image(systemName: "globe")
                }
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.82))
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
    }
}

/// Dims the window and shows the update-all sheet on top of it.
struct PackageUpdateAllOverlay: View {
    let offers: [WidgetUpdateOffer]
    let requests: [PackageConsentRequest]
    let onApprove: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.5)
                .contentShape(Rectangle())
                .onTapGesture(perform: onCancel)
            PackageUpdateAllView(offers: offers, requests: requests, onApprove: onApprove, onCancel: onCancel)
                .shadow(color: .black.opacity(0.45), radius: 20, y: 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
