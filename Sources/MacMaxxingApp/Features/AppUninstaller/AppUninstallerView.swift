import AppKit
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers

struct AppUninstallerView: View {
    @ObservedObject var model: AppUninstallerModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $model.tab) {
                Text(L10n.tr("Uygulamalar")).tag(AppUninstallerModel.Tab.apps)
                Text(L10n.tr("Önbellek ve günlükler")).tag(AppUninstallerModel.Tab.caches)
            }
            .pickerStyle(.segmented).labelsHidden()
            .frame(maxWidth: 360)
            .padding(.horizontal, 22).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            switch model.tab {
            case .apps: AppUninstallerAppsTab(model: model)
            case .caches: AppUninstallerCachesTab(model: model)
            }
        }
        .onChange(of: model.tab) { _, tab in
            if tab == .caches, model.cacheEntries.isEmpty, !model.cachesLoading { model.loadCaches() }
        }
    }
}

// MARK: - Apps tab

private struct AppUninstallerAppsTab: View {
    @ObservedObject var model: AppUninstallerModel
    @State private var dropTargeted = false

    var body: some View {
        HStack(spacing: 0) {
            AppUninstallerList(model: model).frame(width: 250)
            Rectangle().fill(.white.opacity(0.08)).frame(width: 1)
            AppUninstallerDetail(model: model).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .padding(8).allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in model.open(droppedURL: url) }
            }
            return true
        }
    }
}

private struct AppUninstallerList: View {
    @ObservedObject var model: AppUninstallerModel

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.5))
                TextField(L10n.tr("Uygulama ara"), text: $model.search).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.14)))
            .padding(.horizontal, 12).padding(.top, 4)

            if model.listLoading && model.rows.isEmpty {
                placeholder(icon: nil, text: L10n.tr("Uygulamalar yükleniyor…"), spinner: true)
            } else if model.filteredRows.isEmpty {
                placeholder(icon: "magnifyingglass",
                            text: model.rows.isEmpty ? L10n.tr("Uygulama bulunamadı. Bir .app dosyasını pencereye bırakabilirsiniz.")
                                                     : L10n.tr("Aramanızla eşleşen uygulama yok."), spinner: false)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.filteredRows) { row in
                            AppUninstallerRowView(row: row, selected: row.id == model.selectedID)
                                .contentShape(Rectangle())
                                .onTapGesture { model.select(row.id) }
                                .task(id: row.id) { await model.loadMeta(for: row.id) }
                        }
                    }
                    .padding(.horizontal, 8).padding(.bottom, 8)
                }
            }
            if model.dropRejected {
                Text(L10n.tr("Bırakılan öğe geçerli bir uygulama değil."))
                    .font(.system(size: 11, design: .rounded)).foregroundStyle(.orange)
                    .lineLimit(2).padding(.horizontal, 12).padding(.bottom, 6)
            }
        }
        .onAppear { if model.rows.isEmpty { model.loadAppList() } }
    }

    private func placeholder(icon: String?, text: String, spinner: Bool) -> some View {
        VStack(spacing: 8) {
            if spinner { ProgressView().controlSize(.small) }
            if let icon { Image(systemName: icon).font(.system(size: 22)).foregroundStyle(.white.opacity(0.4)) }
            Text(text).font(.system(size: 12, design: .rounded)).foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center).lineLimit(4)
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct AppUninstallerRowView: View {
    let row: InstalledAppRow
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            AppIconView(path: row.app.path).frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: row.app.name).font(.system(size: 13, weight: .semibold, design: .rounded)).lineLimit(1)
                Text(verbatim: subtitle).font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .opacity(row.protection == nil ? 1 : 0.45)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(selected ? Color.white.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .help(row.protection?.message ?? row.app.path)
    }

    private var subtitle: String {
        if let protection = row.protection { return protection.message }
        var parts = [AppUninstallerFormat.size(row.size)]
        if let used = row.lastUsed {
            parts.append(used.formatted(.relative(presentation: .named)))
        }
        return parts.joined(separator: " · ")
    }
}

struct AppIconView: View {
    let path: String
    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().interpolation(.high).scaledToFit()
    }
}

private struct AppUninstallerDetail: View {
    @ObservedObject var model: AppUninstallerModel

    var body: some View {
        if let row = model.selectedRow {
            VStack(alignment: .leading, spacing: 0) {
                header(row)
                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                if let summary = model.summary {
                    AppUninstallerSummaryView(summary: summary) { model.dismissSummary() }
                } else if let reason = row.protection {
                    notice(icon: "lock.fill", text: reason.message)
                } else if model.scanning {
                    VStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L10n.tr("Artık dosyalar aranıyor…")).font(.system(size: 12, design: .rounded)).foregroundStyle(.white.opacity(0.6))
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    leftoverList(row)
                    footer
                }
            }
        } else {
            notice(icon: "arrow.down.app", text: L10n.tr("Soldan bir uygulama seçin ya da bir .app dosyasını pencereye bırakın."))
        }
    }

    private func notice(icon: String, text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 26)).foregroundStyle(.white.opacity(0.4))
            Text(text).font(.system(size: 13, design: .rounded)).foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center).lineLimit(4)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func header(_ row: InstalledAppRow) -> some View {
        HStack(spacing: 12) {
            AppIconView(path: row.app.path).frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: row.app.name).font(.system(size: 16, weight: .bold, design: .rounded)).lineLimit(1)
                Text(verbatim: row.app.bundleID).font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button(L10n.tr("Finder'da göster")) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: row.app.path)])
            }.lineLimit(1)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
    }

    private func leftoverList(_ row: InstalledAppRow) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Toggle(isOn: $model.includeApp) {
                    HStack(spacing: 6) {
                        Text(L10n.tr("Uygulamanın kendisi")).font(.system(size: 13, weight: .semibold, design: .rounded)).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(AppUninstallerFormat.size(model.appSize)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    }
                }.toggleStyle(.checkbox)
                if model.leftovers.isEmpty {
                    Text(L10n.tr("Bu uygulamaya ait artık dosya bulunamadı."))
                        .font(.system(size: 12, design: .rounded)).foregroundStyle(.white.opacity(0.6)).lineLimit(2)
                }
                ForEach(model.groupedLeftovers, id: \.category) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(group.category.title).font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.5)).textCase(.uppercase).lineLimit(1)
                        ForEach(group.items) { item in leftoverRow(item) }
                    }
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func leftoverRow(_ item: LeftoverItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Toggle(isOn: Binding(get: { model.selection.contains(item.path) }, set: { _ in model.toggle(item) })) {
                    Text(verbatim: item.displayName).font(.system(size: 12, design: .rounded))
                        .lineLimit(1).truncationMode(.middle)
                }.toggleStyle(.checkbox)
                Spacer(minLength: 6)
                Text(AppUninstallerFormat.size(item.size)).font(.system(size: 12, design: .rounded))
                    .foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                } label: {
                    Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.7))
                .help(L10n.tr("Finder'da göster"))
                .accessibilityLabel(L10n.tr("Finder'da göster"))
            }
            if let note = item.note {
                Text(note).font(.system(size: 10.5, design: .rounded)).foregroundStyle(.orange.opacity(0.9))
                    .lineLimit(2).padding(.leading, 22)
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("Toplam: \(AppUninstallerFormat.size(model.totalSelectedBytes))"))
                        .font(.system(size: 13, weight: .semibold, design: .rounded)).lineLimit(1)
                    Text(L10n.tr("Öğeler Çöp Sepeti'ne taşınır; geri alınabilir."))
                        .font(.system(size: 11, design: .rounded)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button(L10n.tr("Çöp Sepeti'ne taşı")) { Task { await model.confirmAndRemoveApp() } }
                    .disabled(!model.canRemove).lineLimit(1)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
        }
    }
}

struct AppUninstallerSummaryView: View {
    let summary: RemovalSummary
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(summary.headline).font(.system(size: 14, weight: .semibold, design: .rounded)).lineLimit(3)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(summary.movedLines.enumerated()), id: \.offset) { _, line in
                        Label { Text(verbatim: line).lineLimit(1).truncationMode(.middle) }
                        icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                    }
                    ForEach(Array(summary.problemLines.enumerated()), id: \.offset) { _, line in
                        Label { Text(verbatim: line).lineLimit(3) }
                        icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    }
                }
                .font(.system(size: 12, design: .rounded))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(summary.hint).font(.system(size: 11, design: .rounded)).foregroundStyle(.white.opacity(0.6)).lineLimit(2)
            HStack { Spacer(); Button(L10n.tr("Tamam"), action: onDone) }
        }
        .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Cache and log tab

private struct AppUninstallerCachesTab: View {
    @ObservedObject var model: AppUninstallerModel

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
            Label {
                Text(L10n.tr("Uygulamalar önbelleği yeniden oluşturur; temizledikten sonra ilk açılışta biraz yavaş başlayabilirler."))
                    .lineLimit(2)
            } icon: { Image(systemName: "info.circle") }
                .font(.system(size: 11.5, design: .rounded)).foregroundStyle(.white.opacity(0.7))
                .padding(.horizontal, 22).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
            if let summary = model.cacheSummary {
                AppUninstallerSummaryView(summary: summary) { model.cacheSummary = nil }
            } else if model.cachesLoading && model.cacheEntries.isEmpty {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.tr("Klasörler taranıyor…")).font(.system(size: 12, design: .rounded)).foregroundStyle(.white.opacity(0.6))
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.cacheEntries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray").font(.system(size: 24)).foregroundStyle(.white.opacity(0.4))
                    Text(L10n.tr("Listelenecek önbellek veya günlük klasörü yok.")).font(.system(size: 12, design: .rounded))
                        .foregroundStyle(.white.opacity(0.6)).lineLimit(2)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.cacheEntries) { entry in cacheRow(entry) }
                    }.padding(.horizontal, 14).padding(.bottom, 8)
                }
                footer
            }
        }
    }

    private func cacheRow(_ entry: CacheFolderEntry) -> some View {
        let running = model.isCacheOwnerRunning(entry)
        return HStack(spacing: 8) {
            Toggle(isOn: Binding(get: { model.cacheSelection.contains(entry.path) }, set: { _ in model.toggleCache(entry) })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: entry.ownerName ?? entry.name).font(.system(size: 12.5, weight: .medium, design: .rounded))
                        .lineLimit(1).truncationMode(.middle)
                    Text(verbatim: running ? UninstallProtectionReason.running.message
                         : (entry.ownerName != nil ? entry.name : entry.root.title))
                        .font(.system(size: 10.5, design: .rounded)).foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            .toggleStyle(.checkbox).disabled(running)
            Spacer(minLength: 6)
            Text(entry.root.title).font(.system(size: 10.5, design: .rounded)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
            Text(AppUninstallerFormat.size(entry.size)).font(.system(size: 12, design: .rounded))
                .foregroundStyle(.white.opacity(0.7)).lineLimit(1).frame(minWidth: 56, alignment: .trailing)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.path)])
            } label: { Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)) }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.7))
                .help(L10n.tr("Finder'da göster")).accessibilityLabel(L10n.tr("Finder'da göster"))
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
            HStack(spacing: 10) {
                Text(L10n.tr("Seçilen: \(AppUninstallerFormat.size(model.cacheTotalBytes))"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded)).lineLimit(1)
                Spacer(minLength: 8)
                Button(L10n.tr("Yenile")) { model.loadCaches() }.disabled(model.cachesLoading || model.busy).lineLimit(1)
                Button(L10n.tr("Çöp Sepeti'ne taşı")) { Task { await model.confirmAndRemoveCaches() } }
                    .disabled(!model.canRemoveCaches).lineLimit(1)
            }
            .padding(.horizontal, 22).padding(.vertical, 12)
        }
    }
}
