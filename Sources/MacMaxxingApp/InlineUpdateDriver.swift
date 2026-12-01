import AppKit
import Combine
import MacMaxxingCore
import Sparkle
import SwiftUI

/// Sparkle owns validation and installation; Settings owns all application UI.
@MainActor
final class InlineUpdateDriver: NSObject, ObservableObject, SPUUserDriver {
    static let shared = InlineUpdateDriver()
    @Published private(set) var state = UpdateState.idle
    @Published private(set) var progress: Double?
    @Published private var primaryLabel: (() -> String)?
    var primaryTitle: String? { primaryLabel?() }
    @Published private var secondaryLabel: (() -> String)?
    var secondaryTitle: String? { secondaryLabel?() }
    @Published private var skipLabel: (() -> String)?
    var skipTitle: String? { skipLabel?() }
    @Published private(set) var releaseNotes = ""
    var onStateChanged: ((UpdateState) -> Void)?
    private var primary: (() -> Void)?
    private var secondary: (() -> Void)?
    private var skip: (() -> Void)?
    private var expectedBytes: UInt64 = 0
    private var receivedBytes: UInt64 = 0

    var canCheck: Bool { !state.isBusy && primary == nil && secondary == nil }

    private var localizedState: (() -> UpdateState)?

    func refreshLanguage() {
        objectWillChange.send()
        if let localizedState { publishState(localizedState()) }
        else if state.status == .idle { publishState(.idle) }
        else if state.status == .checking { publishState(.checking) }
    }

    private func setLocalizedState(_ value: @escaping () -> UpdateState) {
        localizedState = value
        publishState(value())
    }

    func setState(_ value: UpdateState) {
        localizedState = nil
        publishState(value)
    }

    private func publishState(_ value: UpdateState) {
        state = value
        onStateChanged?(value)
    }

    private func clearActions() {
        primary = nil; secondary = nil; skip = nil
        primaryLabel = nil; secondaryLabel = nil; skipLabel = nil
    }

    func performPrimaryAction() {
        let action = primary
        clearActions()
        action?()
    }

    func performSecondaryAction() {
        let action = secondary
        clearActions()
        action?()
    }

    func performSkipAction() {
        let action = skip
        clearActions()
        action?()
    }

    private func offer(_ title: @escaping () -> String, action: @escaping () -> Void,
                       secondaryTitle: @escaping () -> String = { L10n.tr("Daha sonra") }, secondary: @escaping () -> Void) {
        clearActions()
        primaryLabel = title
        primary = action
        self.secondaryLabel = secondaryTitle
        self.secondary = secondary
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        setLocalizedState { .init(status: .permission, message: L10n.tr("Güncellemeler otomatik kontrol edilsin mi?")) }
        offer({ L10n.tr("İzin ver") }, action: { [weak self] in
            self?.setState(.idle)
            reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
        }, secondaryTitle: { L10n.tr("Yalnızca elle") }, secondary: { [weak self] in
            self?.setState(.idle)
            reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
        })
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        clearActions()
        progress = nil
        releaseNotes = ""
        setState(.checking)
        secondaryLabel = { L10n.tr("İptal") }
        secondary = { [weak self] in self?.setState(.idle); cancellation() }
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        presentUpdate(item, stage: state.stage, reply: reply)
    }

    func presentUpdate(_ item: SUAppcastItem, stage: SPUUserUpdateStage, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        progress = nil
        releaseNotes = Self.plainText(item.itemDescription ?? "")
        setLocalizedState { .init(status: .available, message: L10n.tr("Yeni sürüm var: \(item.displayVersionString)")) }
        if item.isInformationOnlyUpdate {
            clearActions()
            if let url = item.infoURL { releaseNotes += "\n\n" + url.absoluteString }
            secondaryLabel = { L10n.tr("Tamam") }
            secondary = { reply(.dismiss) }
        } else {
            let title = { stage == .installing ? L10n.tr("Yükle ve yeniden başlat") : L10n.tr("Güncellemeyi yükle") }
            offer(title, action: { reply(.install) }, secondary: { reply(.dismiss) })
            skipLabel = { L10n.tr("Bu sürümü atla") }
            skip = { reply(.skip) }
        }
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
        releaseNotes = Self.plainText(String(data: downloadData.data, encoding: .utf8) ?? "")
    }

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {
        releaseNotes = L10n.tr("Sürüm notları şu anda alınamıyor.")
    }

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        clearActions()
        progress = nil
        // Sparkle's reason can also explain an unsupported macOS version.
        let nsError = error as NSError
        let reason = (nsError.userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber)?.intValue
        let isCurrent = reason == Int(SPUNoUpdateFoundReason.onLatestVersion.rawValue)
            || reason == Int(SPUNoUpdateFoundReason.onNewerThanLatestVersion.rawValue)
        let detail = isCurrent ? nil : nsError.localizedRecoverySuggestion
        setLocalizedState { .init(status: .upToDate, message: detail ?? L10n.tr("Güncel sürüm kullanılıyor")) }
        acknowledgement()
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        clearActions()
        progress = nil
        setLocalizedState { .init(status: .failed, message: L10n.tr("Kontrol başarısız: \(error.localizedDescription)")) }
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        clearActions()
        receivedBytes = 0; expectedBytes = 0; progress = nil
        setLocalizedState { .init(status: .downloading, message: L10n.tr("Güncelleme indiriliyor")) }
        secondaryLabel = { L10n.tr("İptal") }
        secondary = { [weak self] in self?.setState(.idle); cancellation() }
    }
    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {
        expectedBytes = length
        updateDownloadProgress()
    }
    func showDownloadDidReceiveData(ofLength length: UInt64) {
        let sum = receivedBytes.addingReportingOverflow(length)
        receivedBytes = sum.overflow ? UInt64.max : sum.partialValue
        updateDownloadProgress()
    }
    private func updateDownloadProgress() {
        progress = expectedBytes > 0 ? min(Double(receivedBytes) / Double(expectedBytes), 1) : nil
    }
    func showDownloadDidStartExtractingUpdate() {
        clearActions()
        progress = nil
        setLocalizedState { .init(status: .extracting, message: L10n.tr("Güncelleme hazırlanıyor")) }
    }
    func showExtractionReceivedProgress(_ progress: Double) {
        self.progress = progress.isFinite ? min(max(progress, 0), 1) : nil
    }
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        progress = nil
        setLocalizedState { .init(status: .ready, message: L10n.tr("Güncelleme yüklenmeye hazır")) }
        offer({ L10n.tr("Yükle ve yeniden başlat") }, action: { reply(.install) }, secondary: { reply(.dismiss) })
    }
    func showInstallingUpdate(withApplicationTerminated terminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        clearActions()
        progress = nil
        setLocalizedState { .init(status: .installing, message: L10n.tr("Güncelleme yükleniyor")) }
        if !terminated {
            primaryLabel = { L10n.tr("Yeniden başlatmayı dene") }
            primary = retryTerminatingApplication
        }
    }
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        clearActions()
        progress = nil
        setLocalizedState { .init(status: .installed, message: L10n.tr("Güncelleme yüklendi")) }
        acknowledgement()
    }
    func dismissUpdateInstallation() {
        clearActions()
        progress = nil
        if state.isBusy { setState(.idle) }
    }
    func showUpdateInFocus() {} // Never open or raise a window in the background.

    static func plainText(_ source: String) -> String {
        String(source.prefix(40_000))
            .replacingOccurrences(of: "(?is)<(script|style)[^>]*>.*?</\\1>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "(?i)<(?:br\\s*/?|/p|/li|/div)>", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct InlineUpdateStatusView: View {
    @ObservedObject var driver: InlineUpdateDriver
    let onCheck: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: L10n.tr("Sürüm durumu")).font(.headline)
            Text("MacMaxxing \(AppVersionLabel.current)")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("settings.appVersion")
            Text(verbatim: driver.state.message)
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                .accessibilityIdentifier("settings.update.status")
            if driver.state.isBusy {
                if let progress = driver.progress {
                    ProgressView(value: progress)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actionButtons }
                VStack(alignment: .leading, spacing: 8) { actionButtons }
            }
            .appInteractiveHover()
            if !driver.releaseNotes.isEmpty {
                Divider()
                Text(verbatim: L10n.tr("Sürüm notları")).font(.headline)
                Text(verbatim: driver.releaseNotes).font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var actionButtons: some View {
        Button(L10n.tr("Kontrol et"), action: onCheck).disabled(!driver.canCheck)
        if let title = driver.primaryTitle {
            Button(title, action: driver.performPrimaryAction).buttonStyle(.borderedProminent)
        }
        if let title = driver.secondaryTitle {
            Button(title, action: driver.performSecondaryAction)
        }
        if let title = driver.skipTitle {
            Button(title, action: driver.performSkipAction)
        }
    }
}

@MainActor
final class SettingsNoticeStore: ObservableObject {
    static let shared = SettingsNoticeStore()
    @Published var message: String?
}

struct SettingsInlineNotice: View {
    @ObservedObject private var notice = SettingsNoticeStore.shared
    var body: some View {
        if let message = notice.message {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                Text(verbatim: message).font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Spacer(minLength: 0)
                Button { notice.message = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).accessibilityLabel(L10n.tr("Kapat"))
            }
            .padding(12)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.secondary.opacity(0.3)))
        }
    }
}
