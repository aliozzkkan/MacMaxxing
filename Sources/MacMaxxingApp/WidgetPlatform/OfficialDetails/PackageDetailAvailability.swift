import MacMaxxingCore
import SwiftUI

/// The state vocabulary the old details read from `NotchPanelWidget.state`: it picks the header's
/// status badge ("Canlı", "Boş", "İzin", "Kapalı") and which panel the view draws.
enum PackageDetailAvailability: Equatable {
    case available
    case empty
    case needsPermission
    case unavailable

    /// Detay başlığında gösterilen ortak durum dili.
    var detailStatusTitle: String {
        switch self {
        case .available: return L10n.tr("Canlı")
        case .empty: return L10n.tr("Boş")
        case .needsPermission: return L10n.tr("İzin")
        case .unavailable: return L10n.tr("Kapalı")
        }
    }

    var detailStatusIcon: String {
        switch self {
        case .available: return "dot.radiowaves.left.and.right"
        case .empty: return "tray"
        case .needsPermission: return "lock.shield"
        case .unavailable: return "exclamationmark.circle"
        }
    }

    /// The accent the old popup used for the state (also its chrome tint).
    var detailAccent: Color {
        switch self {
        case .available: return .green
        case .empty: return .blue
        case .needsPermission: return .orange
        case .unavailable: return .red
        }
    }
}
