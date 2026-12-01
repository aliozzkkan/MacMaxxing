import MacMaxxingCore
import SwiftUI

/// The state language the old detail header used (`NotchPanelWidget.state`): live, empty, off.
enum StatusDetailState: Equatable {
    case available
    case empty
    case unavailable

    var title: String {
        switch self {
        case .available: return L10n.tr("Canlı")
        case .empty: return L10n.tr("Boş")
        case .unavailable: return L10n.tr("Kapalı")
        }
    }

    var icon: String {
        switch self {
        case .available: return "dot.radiowaves.left.and.right"
        case .empty: return "tray"
        case .unavailable: return "exclamationmark.circle"
        }
    }

    var tint: Color {
        switch self {
        case .available: return .green
        case .empty: return .blue
        case .unavailable: return .red
        }
    }
}

/// What the old `NotchPanelWidget` carried for a status widget: the two summary lines, the rows and
/// the state. It comes from the capability's typed host-side snapshot.
struct StatusDetailContent: Equatable {
    var primaryText: String
    var secondaryText: String?
    var rows: [OfficialWidgetRow] = []
    var state: StatusDetailState = .available

    init(primaryText: String, secondaryText: String? = nil, rows: [OfficialWidgetRow] = [], state: StatusDetailState = .available) {
        self.primaryText = primaryText
        self.secondaryText = secondaryText
        self.rows = rows
        self.state = state
    }

    init(_ snapshot: OfficialWidgetSnapshot, state: StatusDetailState = .available) {
        self.init(primaryText: snapshot.primaryText, secondaryText: snapshot.secondaryText, rows: snapshot.rows, state: state)
    }

    static func unavailable(primary: String, secondary: String) -> StatusDetailContent {
        StatusDetailContent(primaryText: primary, secondaryText: secondary, state: .unavailable)
    }
}
