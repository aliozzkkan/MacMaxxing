import AppKit
import MacMaxxingWidgetFoundation
import MacMaxxingCore
import SwiftUI

/// Kamera detayı (eski adıyla Mirror): izin durumuna göre durum paneli ya da Kamera Stüdyosu girişi.
/// `state` kamera iznini yansıtır: izin verilmiş ya da henüz sorulmamış `available`, reddedilmiş `needsPermission`.
struct CameraDetailView: View {
    var title = L10n.tr("Kamera")
    var symbol = "camera"
    let state: DetailWidgetState
    let onOpenCamera: (() -> Void)?
    let onClose: () -> Void

    private let accent = Color.cyan

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WidgetDetailHeader(
                icon: symbol,
                title: title,
                subtitle: L10n.tr("Görüntülü görüşme öncesi hızlı ayna"),
                statusTitle: state.statusTitle,
                statusIcon: state.statusIcon,
                tint: state == .available ? accent : state.tint,
                onClose: onClose
            )

            switch state {
            case .needsPermission:
                WidgetDetailStatePanel(
                    icon: "video.slash",
                    title: L10n.tr("Kamera izni gerekiyor"),
                    detail: L10n.tr("Gizlilik ve Güvenlik > Kamera bölümünde MacMaxxing'e izin verin. Görüntü kaydedilmez ve bu Mac'ten çıkmaz."),
                    tint: .orange,
                    actionTitle: L10n.tr("Kamera iznini aç"),
                    actionIcon: "lock.open"
                ) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                        NSWorkspace.shared.open(url)
                    }
                }
            case .unavailable:
                WidgetDetailStatePanel(
                    icon: "video.badge.exclamationmark",
                    title: L10n.tr("Kamera bulunamadı"),
                    detail: L10n.tr("Dahili kamera kapalıysa veya harici kamera bağlı değilse önizleme başlatılamaz."),
                    tint: .red
                )
            default:
                HStack(alignment: .top, spacing: 18) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(LinearGradient(colors: [accent.opacity(0.18), Color.white.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                        VStack(spacing: 10) {
                            Image(systemName: "person.crop.square.badge.camera")
                                .font(.system(size: 46, weight: .light))
                                .foregroundStyle(accent.opacity(0.85))
                            Text(verbatim: L10n.tr("Kamera hazır"))
                                .detailFont(size: 15, weight: .bold)
                                .foregroundStyle(WidgetInk.fg(0.9))
                            Text(verbatim: L10n.tr("Önizleme yalnızca Kamera Stüdyosu açıkken çalışır"))
                                .detailFont(size: WidgetDetailStyle.captionSize, weight: .semibold)
                                .foregroundStyle(WidgetInk.fg(0.44))
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(WidgetInk.fg(0.1), lineWidth: 1))
                    .allowsHitTesting(false)

                    VStack(alignment: .leading, spacing: 10) {
                        WidgetDetailSectionTitle(title: L10n.tr("Stüdyoda neler var"))
                        feature("camera.aperture", L10n.tr("Görüşmeden önce kadrajı ve ışığı kontrol edin."))
                        feature("rectangle.on.rectangle", L10n.tr("Önizlemeyi ekranın istediğiniz yerine taşıyın."))
                        feature("lock.shield", L10n.tr("Görüntü kaydedilmez; pencere kapanınca kamera durur."))
                        Spacer(minLength: 0)
                        if let onOpenCamera {
                            WidgetDetailActionButton(title: L10n.tr("Kamera Stüdyosu'nu aç"), icon: "camera", tint: accent, isProminent: true, action: onOpenCamera)
                        }
                    }
                    .frame(width: 240)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }

    private func feature(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon)
            .detailFont(size: WidgetDetailStyle.bodySize, weight: .semibold)
            .foregroundStyle(WidgetInk.fg(0.62))
            .fixedSize(horizontal: false, vertical: true)
            .allowsHitTesting(false)
    }
}

/// Komut widgetları ve henüz kullanıma açılmamış widgetlar için amaç odaklı detay:
