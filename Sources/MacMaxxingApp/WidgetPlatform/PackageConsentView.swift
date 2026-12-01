import AppKit
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SwiftUI

/// One requested capability as the consent screen lists it.
struct PackageConsentCapability: Hashable {
    let name: String
    let title: String
    /// What the grant allows, in the user's words (nil when the capability has no consent category).
    var detail: String? = nil
    /// Permission-bearing (or, for v1 packages, sensitive) capabilities are highlighted.
    let isSensitive: Bool
}

/// What a package asks for that the user has not granted yet.
struct PackageConsentRequest: Equatable, Identifiable {
    let manifest: WidgetPackageV2Manifest
    let newCapabilities: [PackageConsentCapability]
    let newHosts: [String]
    /// The registry capability names approval grants: exactly the v2 capabilities on screen.
    /// (v1 categories are shown for transparency but are not registry capabilities.)
    var grantedCapabilityNames: Set<String> = []
    /// Where the package comes from. Trust follows the origin, not the id prefix.
    var origin: WidgetInstallationOrigin = .community
    /// Set for an update request: the consent sheet shows the release notes and a "Güncelle" button.
    var isUpdate: Bool = false
    var releaseNotes: String = ""

    var id: String { "\(manifest.id.rawValue)@\(manifest.version)" }
    var isCommunity: Bool { Self.isCommunity(manifest.id, origin: origin) }

    /// Only a package from the app bundle or an official catalog entry with an official id is "Resmi";
    /// everything else is a community package.
    static func isCommunity(_ id: WidgetPackageID, origin: WidgetInstallationOrigin) -> Bool {
        !(id.isOfficial && (origin == .bundled || origin == .official))
    }
}

/// Decides when a package needs the user's consent and records the grant when they approve.
@MainActor
final class PackageConsentGate {
    private let permissions: WidgetPermissionStore
    private let permissionCategories: () -> [String: WidgetPackageCapability]?
    private let onGrantsChanged: () -> Void
    private let now: () -> Date

    /// `permissionCategories` maps registered capability names to their consent category
    /// (`WidgetCapabilityRegistry.permissionCategories()`); capabilities missing from it need no grant.
    /// It returns nil until capability registration finished: the gate is not ready then.
    init(
        permissions: WidgetPermissionStore,
        permissionCategories: @escaping () -> [String: WidgetPackageCapability]?,
        onGrantsChanged: @escaping () -> Void = {},
        now: @escaping () -> Date = Date.init
    ) {
        self.permissions = permissions
        self.permissionCategories = permissionCategories
        self.onGrantsChanged = onGrantsChanged
        self.now = now
    }

    /// False while capability registration is still running. Packages are neither listed nor
    /// added then, so none is placed without the consent its capabilities need.
    var isReady: Bool { permissionCategories() != nil }

    /// Installing or updating always asks; the screen lists what is new since the last grant.
    func requestForInstalling(_ document: WidgetPackageDocument, origin: WidgetInstallationOrigin = .community) -> PackageConsentRequest {
        let manifest = document.upgradedEnvelope().manifest
        let requests = permissions.newRequests(in: manifest)
        let capabilities: [PackageConsentCapability]
        var granted: Set<String> = []
        switch document {
        case .v1(let old):
            // v1 sources run inside the host; their declared categories are shown for transparency.
            capabilities = old.capabilities
                .map {
                    PackageConsentCapability(name: $0.rawValue, title: $0.title, detail: $0.consentDescription, isSensitive: $0.isSensitive)
                }
                .sorted { $0.title < $1.title }
        case .v2:
            capabilities = displayed(manifest.capabilities.filter { requests.capabilities.contains($0.name) })
            granted = Set(capabilities.map(\.name))
        }
        return PackageConsentRequest(
            manifest: manifest,
            newCapabilities: capabilities,
            newHosts: manifest.allowedNetworkHosts.filter(requests.hosts.contains),
            grantedCapabilityNames: granted,
            origin: origin
        )
    }

    /// Updating always needs the user's tap, even without new permissions. Lists only what the earlier
    /// grant does not cover (new capabilities and hosts) and carries the release notes of the new version.
    func requestForUpdating(
        entry: WidgetCatalogEntry,
        manifest: WidgetPackageV2Manifest,
        languages: [String] = PackageWidgetLocale.currentLanguages
    ) -> PackageConsentRequest {
        let requests = permissions.newRequests(in: manifest)
        let shown = displayed(manifest.capabilities.filter { requests.capabilities.contains($0.name) })
        return PackageConsentRequest(
            manifest: manifest,
            newCapabilities: shown,
            newHosts: manifest.allowedNetworkHosts.filter(requests.hosts.contains),
            grantedCapabilityNames: Set(shown.map(\.name)),
            origin: entry.isOfficial ? .official : .community,
            isUpdate: true,
            releaseNotes: WidgetUpdateOffer.releaseNote(from: entry.releaseNotes, languages: languages)
        )
    }

    /// Adding a package to a page asks when it declares permission-bearing capabilities or network
    /// hosts the user has not granted (e.g. a bundled package placed for the first time): a package
    /// never reaches a domain the user did not see.
    func requestForAdding(_ manifest: WidgetPackageV2Manifest, origin: WidgetInstallationOrigin = .community) -> PackageConsentRequest? {
        let categories = permissionCategories() ?? [:]
        let requests = permissions.newRequests(in: manifest)
        let sensitive = manifest.capabilities.filter {
            requests.capabilities.contains($0.name) && categories[$0.name] != nil
        }
        let hosts = manifest.allowedNetworkHosts.filter(requests.hosts.contains)
        guard !sensitive.isEmpty || !hosts.isEmpty else { return nil }
        let shown = displayed(sensitive)
        return PackageConsentRequest(
            manifest: manifest,
            newCapabilities: shown,
            newHosts: hosts,
            grantedCapabilityNames: Set(shown.map(\.name)),
            origin: origin
        )
    }

    /// Grants what the request showed (on top of earlier grants) and rebinds running widgets.
    func approve(_ request: PackageConsentRequest) {
        let manifest = request.manifest
        let previous = permissions.grant(for: manifest.id)
        permissions.save(WidgetPackageGrant(
            packageID: manifest.id,
            version: manifest.version,
            capabilities: (previous?.capabilities ?? []).union(request.grantedCapabilityNames),
            networkHosts: (previous?.networkHosts ?? []).union(request.newHosts),
            grantedAt: now()
        ))
        onGrantsChanged()
    }

    /// Forgets the grant, e.g. when the package is uninstalled; a reinstall asks again.
    func revoke(_ id: WidgetPackageID) {
        permissions.revoke(id)
        onGrantsChanged()
    }

    private func displayed(_ requirements: [WidgetCapabilityRequirement]) -> [PackageConsentCapability] {
        let categories = permissionCategories() ?? [:]
        return requirements.map { requirement in
            let category = categories[requirement.name]
            return PackageConsentCapability(
                name: requirement.name,
                title: category?.title ?? requirement.name,
                detail: category?.consentDescription,
                isSensitive: category != nil
            )
        }
    }
}

/// The install/update/first-use consent sheet: requested capabilities, reachable domains and,
/// for community packages, the own-risk notice with a link to the source.
struct PackageConsentView: View {
    let manifest: WidgetPackageV2Manifest
    let newCapabilities: [PackageConsentCapability]
    let newHosts: [String]
    let isCommunity: Bool
    let isUpdate: Bool
    let releaseNotes: String
    let onApprove: () -> Void
    let onCancel: () -> Void

    static let communityNotice = L10n.tr("Topluluk widget'ı — kendi sorumluluğunuzda kullanın.")

    init(
        manifest: WidgetPackageV2Manifest,
        newCapabilities: [PackageConsentCapability],
        newHosts: [String],
        isCommunity: Bool,
        isUpdate: Bool = false,
        releaseNotes: String = "",
        onApprove: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.isUpdate = isUpdate
        self.releaseNotes = releaseNotes
        self.manifest = manifest
        self.newCapabilities = newCapabilities
        self.newHosts = newHosts
        self.isCommunity = isCommunity
        self.onApprove = onApprove
        self.onCancel = onCancel
    }

    init(request: PackageConsentRequest, onApprove: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.init(
            manifest: request.manifest,
            newCapabilities: request.newCapabilities,
            newHosts: request.newHosts,
            isCommunity: request.isCommunity,
            isUpdate: request.isUpdate,
            releaseNotes: request.releaseNotes,
            onApprove: onApprove,
            onCancel: onCancel
        )
    }

    private var accent: Color { isCommunity ? .purple : .cyan }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            if isCommunity {
                communityNotice
            }

            if isUpdate, !releaseNotes.isEmpty {
                section(title: L10n.tr("Sürüm notları"), icon: "doc.text") {
                    Text(verbatim: releaseNotes)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(.white.opacity(0.78))
                }
            }

            section(title: isUpdate ? L10n.tr("Yeni yetkiler") : L10n.tr("İstediği yetkiler"), icon: "lock.shield") {
                if newCapabilities.isEmpty {
                    emptyLine(isUpdate ? L10n.tr("Yeni yetki istemiyor") : L10n.tr("Ek yetki istemiyor"))
                } else {
                    ForEach(newCapabilities, id: \.self) { capability in
                        line(
                            capability.title,
                            detail: capability.detail,
                            icon: capability.isSensitive ? "exclamationmark.shield.fill" : "checkmark.shield",
                            color: capability.isSensitive ? .orange : .white
                        )
                    }
                }
            }

            section(title: L10n.tr("Erişebileceği alan adları"), icon: "network") {
                if newHosts.isEmpty {
                    emptyLine(L10n.tr("Yeni bir alan adına bağlanmıyor"))
                } else {
                    ForEach(newHosts, id: \.self) { host in
                        line(host, icon: "globe", color: .white)
                    }
                }
            }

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
                    Label(isUpdate ? L10n.tr("Güncelle") : L10n.tr("Onayla"), systemImage: isUpdate ? "arrow.triangle.2.circlepath" : "checkmark")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(Capsule().fill(accent.opacity(0.92)))
                }
                .buttonStyle(.plain)
                .appInteractiveHover()
                .foregroundStyle(Color.black.opacity(0.88))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 440, alignment: .topLeading)
        .background(appSurfaceBackground(
            role: isCommunity ? .community : .widgetLibrary,
            cornerRadius: 22,
            opacity: 0
        ))
        .environment(\.colorScheme, .dark)
        .onExitCommand(perform: onCancel)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(accent.opacity(0.2))
                Image(systemName: manifest.presentation.systemImageName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: manifest.presentation.title)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .lineLimit(2)
                    .foregroundStyle(.white.opacity(0.94))
                Text(verbatim: "\(manifest.author.name) · v\(manifest.version)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .foregroundStyle(.white.opacity(0.5))
            }
            Spacer(minLength: 0)
            if !isCommunity {
                Text(verbatim: L10n.tr("Resmi"))
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .padding(.horizontal, 7)
                    .frame(height: 20)
                    .foregroundStyle(Color.cyan.opacity(0.9))
                    .background(Capsule().fill(Color.cyan.opacity(0.13)))
            }
        }
    }

    private var communityNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(verbatim: Self.communityNotice)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "person.2.fill")
            }
            .foregroundStyle(Color.orange.opacity(0.9))

            if let url = manifest.author.url {
                Link(destination: url) {
                    Label(L10n.tr("Kaynak kodunu görüntüle"), systemImage: "arrow.up.right.square")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                }
                .foregroundStyle(Color.purple.opacity(0.95))
                .help(url.absoluteString)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.orange.opacity(0.08))
        )
    }

    private func section<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: icon)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.56))
            VStack(alignment: .leading, spacing: 5, content: content)
        }
    }

    private func line(_ text: String, detail: String? = nil, icon: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(color.opacity(0.82))
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: text)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.white.opacity(0.86))
                if let detail {
                    Text(verbatim: detail)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(.white.opacity(0.52))
                }
            }
        }
    }

    private func emptyLine(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(.white.opacity(0.42))
    }
}

/// Dims the window and shows the consent sheet on top of it.
struct PackageConsentOverlay: View {
    let request: PackageConsentRequest
    let onApprove: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.5)
                .contentShape(Rectangle())
                .onTapGesture(perform: onCancel)
            PackageConsentView(request: request, onApprove: onApprove, onCancel: onCancel)
                .shadow(color: .black.opacity(0.45), radius: 20, y: 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shows the consent sheet in its own small window; used by the tile's "İzinleri gözden geçir" button.
@MainActor
final class PackageConsentPanelPresenter {
    private var panel: NSPanel?

    func present(_ request: PackageConsentRequest, onApprove: @escaping () -> Void) {
        close()
        let view = PackageConsentView(
            request: request,
            onApprove: { [weak self] in
                onApprove()
                self?.close()
            },
            onCancel: { [weak self] in self?.close() }
        )
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 480),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = L10n.tr("İzinleri gözden geçir")
        panel.titlebarAppearsTransparent = true
        // Press and hold anywhere outside the buttons to move the sheet.
        let host = AppWindowHostingView(rootView: view)
        panel.contentView = host
        let fitting = host.fittingSize
        if fitting.width > 0, fitting.height > 0 { panel.setContentSize(fitting) }
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        let screen = NSScreen.main
        if let visibleFrame = screen?.visibleFrame {
            let size = panel.frame.size
            panel.setFrameOrigin(AppWindowPlacement.origin(
                for: size, centeredOn: visibleFrame.midX, in: visibleFrame,
                below: AppWindowPlacement.panelBottom(on: screen, excluding: panel)))
        } else {
            panel.center()
        }
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func close() {
        panel?.close()
        panel = nil
    }
}
