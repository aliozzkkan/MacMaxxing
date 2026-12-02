import AppKit
import Charts
import Combine
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers

struct WidgetLibraryRootView: View {
    @ObservedObject var model: WidgetLibraryViewModel
    @State private var dropTargeted = false

    var body: some View {
        Group {
            if let installer = model.fileInstaller {
                WidgetFileInstallerObserver(installer: installer) { catalogLayer(installer) }
            } else {
                catalogLayer(nil)
            }
        }
        .overlay {
            if dropTargeted, WidgetFileDrop.isDraggingOnlyWidgetFiles {
                ZStack {
                    Color.black.opacity(0.4)
                    WidgetFileDropOverlay()
                }
                .clipShape(RoundedRectangle(cornerRadius: AppWindowChrome.cornerRadius, style: .continuous))
                .allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $dropTargeted) { providers in
            dropTargeted = false
            return WidgetFileDrop.loadFileURLs(from: providers) { urls in model.installFiles(urls) }
        }
    }

    @ViewBuilder
    private func catalogLayer(_ installer: WidgetFileInstaller?) -> some View {
        if let actions = model.catalogActions {
            WidgetLibraryActionsObserver(actions: actions) { library(actions, installer: installer) }
        } else {
            library(nil, installer: installer)
        }
    }

    private func library(_ actions: WidgetLibraryCatalogActions?, installer: WidgetFileInstaller?) -> some View {
        let content = model.content
        return IslandWidgetEditorPopup(
            settings: content.settings,
            onClose: model.close,
            targetSlot: content.targetSlot,
            packages: content.packages,
            onPackageAdded: { model.add(.package($0)) },
            onPackageRemoved: { model.changeVisibility(of: .package($0), to: false) },
            onPackageSelected: { id, slot in model.select(.package(id), in: slot) },
            catalogState: content.catalogState,
            busyPackages: actions?.busy ?? [],
            statusText: installer?.statusText ?? actions?.statusText,
            offersDeveloperPanel: installer?.offersDeveloperPanel ?? false,
            developerModeEnabled: content.developerModeEnabled,
            onOpenDeveloper: model.openDeveloper,
            onUpdatePackage: { model.update($0) },
            onUpdateAll: model.updateAll,
            onRollbackPackage: { model.rollback($0) },
            onReportPackage: { model.report($0) },
            onOpenSource: { model.openSource($0) },
            onRetryCatalog: model.retryCatalog
        )
        .overlay {
            if let request = model.pendingConsent {
                PackageConsentOverlay(
                    request: request,
                    onApprove: model.approveConsent,
                    onCancel: model.cancelConsent
                )
                .clipShape(RoundedRectangle(cornerRadius: AppWindowChrome.cornerRadius, style: .continuous))
            }
        }
        .overlay {
            if let pending = actions?.pending {
                WidgetLibraryCatalogConsent(
                    pending: pending,
                    onApprove: model.approveCatalog,
                    onCancel: model.cancelCatalog
                )
                .clipShape(RoundedRectangle(cornerRadius: AppWindowChrome.cornerRadius, style: .continuous))
            }
        }
        .overlay {
            if let pending = installer?.pending {
                PackageConsentOverlay(
                    request: pending.request,
                    onApprove: model.approveFile,
                    onCancel: model.cancelFile
                )
                .clipShape(RoundedRectangle(cornerRadius: AppWindowChrome.cornerRadius, style: .continuous))
            }
        }
    }
}

/// Re-renders the library when the file installer changes (pending consent, status).
struct WidgetFileInstallerObserver<Content: View>: View {
    @ObservedObject var installer: WidgetFileInstaller
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

/// Re-renders the library when the catalog actions change (busy ids, status, pending consent).
struct WidgetLibraryActionsObserver<Content: View>: View {
    @ObservedObject var actions: WidgetLibraryCatalogActions
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

/// The consent sheet for a catalog install, one update, or all updates.
struct WidgetLibraryCatalogConsent: View {
    let pending: WidgetLibraryCatalogActions.Pending
    let onApprove: () -> Void
    let onCancel: () -> Void

    var body: some View {
        switch pending {
        case .install(_, let request), .update(_, let request):
            PackageConsentOverlay(request: request, onApprove: onApprove, onCancel: onCancel)
        case .updateAll(let offers, let requests):
            PackageUpdateAllOverlay(offers: offers, requests: requests, onApprove: onApprove, onCancel: onCancel)
        }
    }
}
