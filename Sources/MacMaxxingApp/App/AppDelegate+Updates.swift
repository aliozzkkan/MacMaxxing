import AppKit
import Combine
import IOKit.ps
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SonyHeadphonesKit
import Sparkle

extension AppDelegate {
    func checkForUpdates() {
        guard inlineUpdateDriver.canCheck, updater.canCheckForUpdates else {
            return
        }

        inlineUpdateDriver.setState(.checking)
        logStore.record("Güncelleme kontrolü başladı")

        updateCheckTask?.cancel()
        updateCheckTask = Task { [weak self] in
            guard let self else {
                return
            }
            guard let feedURLString = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
                  let feedURL = URL(string: feedURLString) else {
                inlineUpdateDriver.setState(UpdateState(status: .failed, message: L10n.tr("Güncelleme adresi yapılandırılmamış")))
                logStore.record("Sparkle güncelleme adresi bulunamadı")
                updateSettingsAuxiliaryState()
                return
            }

            let availability = await UpdateFeedChecker.check(url: feedURL)
            guard !Task.isCancelled else {
                return
            }

            switch availability {
            case .available:
                updater.checkForUpdates()
            case let .unavailable(message):
                inlineUpdateDriver.setState(UpdateState(status: .failed, message: message))
                logStore.record("Sparkle güncelleme kaynağı kullanılamıyor: \(message)")
                updateSettingsAuxiliaryState()
            }
        }
    }

    func openUpdatePage() {
        showSettings(section: .updates)
    }
}
