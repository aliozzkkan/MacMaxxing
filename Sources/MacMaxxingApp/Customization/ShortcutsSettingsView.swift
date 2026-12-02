import AppKit
import MacMaxxingCore
import SwiftUI

/// Ayarlar > Kısayollar: tüm genel kısayollar tek sayfada; her biri için kaydet, temizle, varsayılana dön.
@MainActor
final class ShortcutsPageModel: ObservableObject {
    enum Notice: Equatable {
        case duplicate(String)
        case refused
        case savedOnly
    }

    let actions: [ShortcutAction]
    @Published private(set) var assignments: [String: Hotkey] = [:]
    @Published private(set) var notices: [String: Notice] = [:]
    private let defaults: UserDefaults
    private let center: GlobalHotkeyCenter

    init(actions: [ShortcutAction]? = nil, defaults: UserDefaults = .standard, center: GlobalHotkeyCenter = .shared) {
        self.actions = actions ?? ShortcutRegistry.actions()
        self.defaults = defaults
        self.center = center
        reload()
    }

    func reload() {
        var map: [String: Hotkey] = [:]
        for action in actions {
            if let hotkey = ShortcutRegistry.current(action, defaults: defaults) { map[action.id] = hotkey }
        }
        assignments = map
    }

    func hotkey(for action: ShortcutAction) -> Hotkey? { assignments[action.id] }

    func isDefault(_ action: ShortcutAction) -> Bool { hotkey(for: action) == action.defaultHotkey }

    func title(forID id: String) -> String { actions.first { $0.id == id }?.title ?? id }

    /// Bilinen bir sistem kısayoluyla aynıysa uyarı metni.
    func systemWarning(for action: ShortcutAction) -> String? {
        hotkey(for: action).flatMap(ShortcutConflicts.systemShortcut(matching:))
    }

    func assign(_ newHotkey: Hotkey?, to action: ShortcutAction) {
        notices[action.id] = nil
        if let newHotkey {
            let clashes = ShortcutConflicts.duplicates(of: newHotkey, excluding: action.id, in: assignments)
            if let first = clashes.first {
                notices[action.id] = .duplicate(title(forID: first))
                objectWillChange.send()
                return
            }
        }
        let previous = hotkey(for: action)
        let result = ShortcutRegistry.set(newHotkey, for: action, defaults: defaults, center: center)
        if result == .refused {
            ShortcutRegistry.set(previous, for: action, defaults: defaults, center: center)
            notices[action.id] = .refused
        } else if result == .savedOnly {
            notices[action.id] = .savedOnly
        }
        reload()
    }

    func reset(_ action: ShortcutAction) {
        notices[action.id] = nil
        if let fallback = action.defaultHotkey,
           let clash = ShortcutConflicts.duplicates(of: fallback, excluding: action.id, in: assignments).first {
            notices[action.id] = .duplicate(title(forID: clash))
            return
        }
        ShortcutRegistry.reset(action, defaults: defaults, center: center)
        reload()
    }

    func resetAll() {
        for action in actions where !isDefault(action) { reset(action) }
    }

    var groups: [(title: String, actions: [ShortcutAction])] {
        var order: [String] = []
        for action in actions where !order.contains(action.group) { order.append(action.group) }
        return order.map { group in (group, actions.filter { $0.group == group }) }
    }
}

struct ShortcutsSettingsView: View {
    let colorScheme: ColorScheme
    @StateObject private var model = ShortcutsPageModel()

    private var primary: Color { colorScheme == .dark ? .white : Color(red: 0.10, green: 0.12, blue: 0.15) }
    private var secondary: Color { primary.opacity(0.52) }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.tr("Genel kısayollar tek yerde. Bir kısayolu değiştirmek için düğmeye tıklayıp yeni tuşlara bas; Esc vazgeçer."))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Button(L10n.tr("Hepsini varsayılana döndür")) { model.resetAll() }
                    .controlSize(.small)
            }
            ForEach(model.groups, id: \.title) { group in
                VStack(alignment: .leading, spacing: 12) {
                    Text(group.title)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(primary)
                    VStack(spacing: 0) {
                        ForEach(group.actions) { action in row(action) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.reload()
        }
    }

    private func row(_ action: ShortcutAction) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(action.title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(primary)
                Spacer(minLength: 8)
                HotkeyRecorderField(hotkey: Binding(
                    get: { model.hotkey(for: action) },
                    set: { model.assign($0, to: action) }
                ))
                .disabled(false)
                Button(L10n.tr("Varsayılana dön")) { model.reset(action) }
                    .controlSize(.small)
                    .disabled(model.isDefault(action))
            }
            if let message = message(for: action) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.orange)
                    .labelStyle(.titleAndIcon)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(primary.opacity(0.070))
        .overlay(alignment: .bottom) { Rectangle().fill(primary.opacity(0.12)).frame(height: 1) }
    }

    private func message(for action: ShortcutAction) -> String? {
        switch model.notices[action.id] {
        case .duplicate(let other): return L10n.tr("Bu kısayol \"\(other)\" tarafından kullanılıyor")
        case .refused: return L10n.tr("Kısayol başka bir uygulamada kullanılıyor; değişiklik uygulanmadı")
        case .savedOnly: return L10n.tr("Özellik kapalı; kısayol açıldığında geçerli olur")
        case nil:
            return model.systemWarning(for: action).map { L10n.tr("macOS'te \"\($0)\" kısayoluyla çakışabilir") }
        }
    }
}
