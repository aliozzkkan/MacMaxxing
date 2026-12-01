import MacMaxxingCore
import AppKit

/// Themed explanations for the recorder (`AppThemedAlert` keeps the app's window language).
@MainActor
enum ScreenRecorderAlerts {
    static func presentPermissionDenied() {
        let alert = AppThemedAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.tr("Ekran kaydı izni gerekiyor")
        alert.informativeText = L10n.tr("MacMaxxing ekranı kaydedebilmek için Sistem Ayarları > Gizlilik ve Güvenlik > Ekran ve Sistem Ses Kaydı bölümünde izin almalı. İzni verdikten sonra uygulamayı yeniden başlatmanız gerekebilir.")
        alert.addButton(withTitle: L10n.tr("Sistem Ayarlarını Aç"))
        alert.addButton(withTitle: L10n.tr("Vazgeç"))
        if alert.runModal() == .alertFirstButtonReturn, let url = PermissionCenter.settingsURL(for: .screenCapture) {
            NSWorkspace.shared.open(url)
        }
    }

    static func presentFailure(_ message: String) {
        let alert = AppThemedAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.tr("Ekran kaydı tamamlanamadı")
        alert.informativeText = message
        alert.addButton(withTitle: L10n.tr("Tamam"))
        alert.runModal()
    }

    static func confirmTrash(name: String) -> Bool {
        let alert = AppThemedAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.tr("Kayıt Çöp Sepeti'ne taşınsın mı?")
        alert.informativeText = L10n.tr("“\(name)” Çöp Sepeti'ne taşınacak. Oradan geri alabilirsiniz.")
        alert.addButton(withTitle: L10n.tr("Çöp Sepeti'ne Taşı"))
        alert.addButton(withTitle: L10n.tr("Vazgeç"))
        return alert.runModal() == .alertFirstButtonReturn
    }
}
