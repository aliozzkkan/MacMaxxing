import MacMaxxingCore
import AppKit
import SwiftUI

// MARK: - Glass surface

struct LocalSendGlassSurface: ViewModifier {
    var cornerRadius: CGFloat = 14
    var selected = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                if reduceTransparency {
                    shape.fill(Color(white: selected ? 0.22 : 0.14))
                } else if #available(macOS 26.0, *) {
                    Color.clear.glassEffect(.regular, in: shape)
                } else {
                    AppGlassMaterialView().clipShape(shape)
                }
            }
            .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.white.opacity(0.10), lineWidth: selected ? 1.5 : 0.5))
    }
}

extension View {
    func localSendGlass(cornerRadius: CGFloat = 14, selected: Bool = false) -> some View {
        modifier(LocalSendGlassSurface(cornerRadius: cornerRadius, selected: selected))
    }
}

// MARK: - Root

struct LocalSendFlowView: View {
    @ObservedObject var model: LocalSendFlowModel

    var body: some View {
        Group {
            if model.phase == .picking {
                LocalSendPickerView(model: model)
            } else {
                LocalSendProgressView(model: model)
            }
        }
    }
}

// MARK: - Picker

struct LocalSendPickerView: View {
    @ObservedObject var model: LocalSendFlowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "doc.on.doc").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("Gönderilecek")).font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.55))
                    Text(model.summary).font(.system(size: 13, weight: .semibold, design: .rounded))
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.5))
                TextField(L10n.tr("Cihaz ara"), text: $model.search)
                    .textFieldStyle(.plain)
                    .accessibilityLabel(L10n.tr("Cihaz ara"))
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .localSendGlass(cornerRadius: 12)

            deviceArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button(L10n.tr("Vazgeç")) { model.onClose() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.tr("Gönder")) { model.send() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canSend)
            }
        }
        .padding(20)
    }

    @ViewBuilder private var deviceArea: some View {
        let visible = model.visibleDevices
        switch model.discoveryState {
        case .permissionDenied where model.devices.isEmpty:
            stateMessage(symbol: "lock.shield", title: L10n.tr("Yerel ağ erişimi kapalı"),
                         detail: L10n.tr("Cihazları bulmak için Sistem Ayarları > Gizlilik ve Güvenlik > Yerel Ağ bölümünde MacMaxxing’i açın."),
                         action: (L10n.tr("Ayarları aç"), Self.openLocalNetworkSettings))
        case .failed(let message) where model.devices.isEmpty:
            stateMessage(symbol: "exclamationmark.triangle", title: L10n.tr("Cihazlar aranamadı"), detail: message, action: nil)
        default:
            if visible.isEmpty {
                if model.devices.isEmpty {
                    stateMessage(symbol: "dot.radiowaves.left.and.right", title: L10n.tr("Cihaz bulunamadı"),
                                 detail: L10n.tr("Alıcı cihazda LocalSend’in açık ve aynı ağda olduğundan emin olun."),
                                 action: nil, searching: model.discoveryState == .searching)
                } else {
                    stateMessage(symbol: "magnifyingglass", title: L10n.tr("Eşleşen cihaz yok"), detail: nil, action: nil)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(visible) { device in
                            LocalSendDeviceRow(device: device, selected: device.id == model.selectedID) {
                                model.selectedID = device.id
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func stateMessage(symbol: String, title: String, detail: String?,
                              action: (String, () -> Void)?, searching: Bool = false) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 26, weight: .light)).foregroundStyle(.white.opacity(0.5))
            Text(title).font(.system(size: 14, weight: .semibold, design: .rounded)).multilineTextAlignment(.center)
            if let detail {
                Text(detail).font(.system(size: 12, design: .rounded)).foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            if searching { ProgressView().controlSize(.small) }
            if let action { Button(action.0, action: action.1) }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private static func openLocalNetworkSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct LocalSendDeviceRow: View {
    let device: LocalSendDevice
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: device.deviceType.symbol)
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 30, height: 30)
                    .foregroundStyle(selected ? Color.accentColor : .white.opacity(0.8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.info.alias).font(.system(size: 13, weight: .semibold, design: .rounded))
                        .lineLimit(1).truncationMode(.tail)
                    Text(device.info.deviceModel?.isEmpty == false ? device.info.deviceModel! : device.deviceType.title)
                        .font(.system(size: 11, design: .rounded)).foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .localSendGlass(cornerRadius: 14, selected: selected)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Progress

struct LocalSendProgressView: View {
    @ObservedObject var model: LocalSendFlowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: headerSymbol).font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(headerColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline).font(.system(size: 14, weight: .semibold, design: .rounded))
                        .lineLimit(2)
                    if let detail = detailText {
                        Text(detail).font(.system(size: 12, design: .rounded)).foregroundStyle(.white.opacity(0.65))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }

            if model.phase == .preparing {
                HStack { ProgressView().controlSize(.small); Text(L10n.tr("Dosyalar hazırlanıyor…")).foregroundStyle(.white.opacity(0.65)) }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: model.totalFraction)
                        .progressViewStyle(.linear)
                        .accessibilityLabel(L10n.tr("Toplam ilerleme"))
                    Text("\(ByteCountFormatter.string(fromByteCount: model.totalSentBytes, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: model.totalBytes, countStyle: .file))")
                        .font(.system(size: 11, design: .rounded).monospacedDigit()).foregroundStyle(.white.opacity(0.55))
                }
            }

            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(model.files) { LocalSendFileRow(file: $0) }
                }
            }
            .frame(maxHeight: .infinity)

            HStack(spacing: 10) {
                Spacer(minLength: 0)
                switch model.phase {
                case .preparing, .sending:
                    Button(L10n.tr("İptal")) { model.cancelTransfer() }.keyboardShortcut(.cancelAction)
                case .finished:
                    Button(L10n.tr("Kapat")) { model.onClose() }.keyboardShortcut(.defaultAction)
                case .failed, .cancelled:
                    Button(L10n.tr("Cihaz seç")) { model.backToPicker() }
                    Button(L10n.tr("Kapat")) { model.onClose() }.keyboardShortcut(.defaultAction)
                case .picking:
                    EmptyView()
                }
            }
        }
        .padding(20)
    }

    private var headline: String {
        switch model.phase {
        case .preparing, .sending: return L10n.tr("\(model.targetName) cihazına gönderiliyor")
        case .finished: return L10n.tr("\(model.targetName) cihazına gönderildi")
        case .failed: return L10n.tr("Gönderilemedi")
        case .cancelled: return L10n.tr("Gönderim iptal edildi")
        case .picking: return ""
        }
    }

    private var detailText: String? {
        if case .failed(let error) = model.phase { return error.message }
        if model.phase == .sending { return L10n.tr("Alıcıda onay gerekebilir.") }
        return nil
    }

    private var headerSymbol: String {
        switch model.phase {
        case .finished: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .cancelled: return "xmark.circle"
        default: return "paperplane.fill"
        }
    }

    private var headerColor: Color {
        switch model.phase {
        case .finished: return .green
        case .failed: return .orange
        default: return .accentColor
        }
    }
}

struct LocalSendFileRow: View {
    let file: LocalSendFileProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(file.name).font(.system(size: 12, weight: .medium, design: .rounded))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                statusView
            }
            if case .sending = file.status {
                ProgressView(value: file.fraction).progressViewStyle(.linear).controlSize(.small)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .localSendGlass(cornerRadius: 12)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var statusView: some View {
        switch file.status {
        case .pending:
            Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                .font(.system(size: 11, design: .rounded)).foregroundStyle(.white.opacity(0.5))
        case .sending:
            Text("\(Int((file.fraction * 100).rounded()))%")
                .font(.system(size: 11, design: .rounded).monospacedDigit()).foregroundStyle(.white.opacity(0.7))
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .skipped:
            Text(L10n.tr("Atlandı")).font(.system(size: 11, design: .rounded)).foregroundStyle(.white.opacity(0.5))
        case .failed:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
        }
    }
}
