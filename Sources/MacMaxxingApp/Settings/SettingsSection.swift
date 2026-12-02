import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

enum SettingsSection: CaseIterable {
    case general, panel, dynamicIsland, appearance, widgets, behavior, permissions, updates, logs, features, shortcuts

    var title: String {
        switch self {
        case .general: return L10n.text(.settingsSectionGeneral)
        case .panel: return L10n.text(.settingsSectionPanel)
        case .dynamicIsland: return L10n.tr("Dynamic Island")
        case .appearance: return L10n.text(.settingsSectionAppearance)
        case .widgets: return L10n.text(.settingsSectionWidgets)
        case .behavior: return L10n.text(.settingsSectionBehavior)
        case .permissions: return L10n.text(.settingsSectionPermissions)
        case .updates: return L10n.text(.settingsSectionUpdates)
        case .logs: return L10n.text(.settingsSectionLogs)
        case .features: return L10n.tr("Araçlar")
        case .shortcuts: return L10n.tr("Kısayollar")
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .panel: return "rectangle.topthird.inset.filled"
        case .dynamicIsland: return "capsule"
        case .appearance: return "paintpalette"
        case .widgets: return "square.grid.2x2"
        case .behavior: return "cursorarrow.motionlines"
        case .permissions: return "lock.shield"
        case .updates: return "arrow.down.circle"
        case .logs: return "doc.text.magnifyingglass"
        case .features: return "wrench.and.screwdriver"
        case .shortcuts: return "keyboard"
        }
    }
}
