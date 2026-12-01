import AppKit
import MacMaxxingCore
import SwiftUI

/// State shared by the SwiftUI pieces (mode bar, permission card) of one capture session.
@MainActor
final class ElementCaptureOverlayModel: ObservableObject {
    @Published var mode: ElementCaptureMode
    @Published var includeWindowShadow: Bool
    @Published var accessibilityGranted: Bool

    init(mode: ElementCaptureMode, includeWindowShadow: Bool, accessibilityGranted: Bool) {
        self.mode = mode
        self.includeWindowShadow = includeWindowShadow
        self.accessibilityGranted = accessibilityGranted
    }
}

/// Small Liquid Glass mode switcher shown at the bottom centre of every display.
struct ElementCaptureModeBar: View {
    @ObservedObject var model: ElementCaptureOverlayModel
    let onSelect: (ElementCaptureMode) -> Void
    let onShadowChange: (Bool) -> Void
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(ElementCaptureMode.allCases) { mode in
                Button { onSelect(mode) } label: { modeLabel(mode) }
                    .buttonStyle(.plain)
                    .help("\(mode.title) (\(String(mode.key).uppercased()))")
                    .accessibilityLabel(mode.title)
            }
            if model.mode == .window {
                Divider().frame(height: 18).overlay(Color.white.opacity(0.2))
                Toggle(isOn: Binding(get: { model.includeWindowShadow }, set: { onShadowChange($0) })) {
                    Text(L10n.tr("Gölgeyi dahil et"))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .lineLimit(1)
                }
                .toggleStyle(.checkbox)
                .fixedSize()
            }
            Divider().frame(height: 18).overlay(Color.white.opacity(0.2))
            Button(action: onCancel) {
                HStack(spacing: 4) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                    Text(verbatim: "Esc").font(.system(size: 10, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(Color.white.opacity(0.7))
                .padding(.horizontal, 8)
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.tr("Vazgeç"))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .fixedSize()
        .background(GlassBarBackground(shape: Capsule(style: .continuous)))
        .preferredColorScheme(.dark)
    }

    private func modeLabel(_ mode: ElementCaptureMode) -> some View {
        let selected = model.mode == mode
        return HStack(spacing: 5) {
            Image(systemName: mode.symbol).font(.system(size: 12, weight: .semibold))
            Text(mode.title).font(.system(size: 11, weight: .semibold, design: .rounded)).lineLimit(1)
            Text(verbatim: String(mode.key).uppercased())
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.5))
        }
        .foregroundStyle(selected ? Color.white : Color.white.opacity(0.74))
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Capsule().fill(selected ? Color.blue.opacity(0.42) : Color.clear))
        .overlay(Capsule().stroke(selected ? Color.white.opacity(0.35) : Color.clear, lineWidth: 0.8))
        .contentShape(Capsule())
    }
}

/// Themed explanation shown over the overlay when Element mode lacks Accessibility access.
struct ElementCaptureAccessibilityCard: View {
    let onGrant: () -> Void
    let onUseWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L10n.tr("Öğe modu için Erişilebilirlik izni gerekiyor"), systemImage: "hand.raised.fill")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
            Text(L10n.tr("Fare altındaki arayüz öğesini bulmak için Sistem Ayarları > Gizlilik ve Güvenlik > Erişilebilirlik bölümünde MacMaxxing'e izin verin. Pencere, Alan ve Ekran modları izin olmadan çalışır."))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.72))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(action: onGrant) {
                    Text(L10n.tr("İzin ver"))
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Capsule().fill(Color.blue.opacity(0.4)))
                }
                .buttonStyle(.plain)
                Button(action: onUseWindow) {
                    Text(L10n.tr("Pencere moduna geç"))
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .padding(.horizontal, 12).frame(height: 28)
                        .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(width: 360, alignment: .leading)
        .background(GlassBarBackground(shape: RoundedRectangle(cornerRadius: 22, style: .continuous)))
        .preferredColorScheme(.dark)
    }
}

enum ElementRoleNames {
    /// Human readable name for an Accessibility role; unknown roles lose their "AX" prefix.
    static func title(for role: String?) -> String {
        switch role {
        case "AXButton": return L10n.tr("Düğme")
        case "AXTextField", "AXTextArea", "AXSearchField", "AXComboBox": return L10n.tr("Metin alanı")
        case "AXStaticText": return L10n.tr("Metin")
        case "AXImage": return L10n.tr("Görsel")
        case "AXGroup": return L10n.tr("Grup")
        case "AXScrollArea": return L10n.tr("Kaydırma alanı")
        case "AXWindow": return L10n.tr("Pencere")
        case "AXToolbar": return L10n.tr("Araç çubuğu")
        case "AXTable", "AXOutline", "AXList": return L10n.tr("Liste")
        case "AXRow", "AXCell": return L10n.tr("Satır")
        case "AXCheckBox": return L10n.tr("Onay kutusu")
        case "AXRadioButton": return L10n.tr("Seçenek")
        case "AXPopUpButton", "AXMenuButton": return L10n.tr("Açılır menü")
        case "AXSlider": return L10n.tr("Kaydırıcı")
        case "AXTabGroup": return L10n.tr("Sekmeler")
        case "AXWebArea": return L10n.tr("Web alanı")
        case .some(let value) where !value.isEmpty:
            return value.hasPrefix("AX") ? String(value.dropFirst(2)) : value
        default: return L10n.tr("Öğe")
        }
    }

    static func sizeText(_ size: CGSize) -> String {
        "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
    }
}

// MARK: - Overlay window

final class CaptureOverlayWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setFrame(screen.frame, display: false)
    }
}

/// What every overlay draws; owned by the session and updated as the pointer moves.
struct CaptureHighlight: Equatable {
    /// Global CG rectangle (points).
    var rect: CGRect
    var label: String
}

@MainActor
final class CaptureOverlayView: NSView {
    unowned let session: ElementCaptureSession
    private var trackingArea: NSTrackingArea?
    private var spaceDown = false

    init(session: ElementCaptureSession, frame: NSRect) {
        self.session = session
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var isOpaque: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: session.mode == .area ? .crosshair : .arrow)
    }

    private func globalPoint(_ event: NSEvent) -> CGPoint {
        guard let window else { return .zero }
        let screenPoint = window.convertPoint(toScreen: event.locationInWindow)
        return CaptureGeometry.flip(screenPoint, primaryHeight: CaptureSystem.primaryHeight)
    }

    override func mouseMoved(with event: NSEvent) { session.pointerMoved(to: globalPoint(event)) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        session.pointerDown(at: globalPoint(event))
    }

    override func mouseDragged(with event: NSEvent) {
        session.pointerDragged(to: globalPoint(event), shift: event.modifierFlags.contains(.shift), space: spaceDown)
    }

    override func mouseUp(with event: NSEvent) { session.pointerUp(at: globalPoint(event)) }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 { spaceDown = true; return }
        switch event.keyCode {
        case 53: session.handle(.escape)
        case 126: session.handle(.up)
        case 125: session.handle(.down)
        default:
            if let character = event.charactersIgnoringModifiers?.first { session.handle(.character(character)) }
        }
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { spaceDown = false }
    }

    override func cancelOperation(_ sender: Any?) { session.handle(.escape) }

    override func draw(_ dirtyRect: NSRect) {
        guard let window, let context = NSGraphicsContext.current?.cgContext else { return }
        // A faint tint over the whole display; clicks need a non-zero alpha to be delivered.
        NSColor.black.withAlphaComponent(0.2).setFill()
        bounds.fill()
        guard let highlight = session.highlight else { return }
        let height = CaptureSystem.primaryHeight
        let global = CaptureGeometry.flip(highlight.rect, primaryHeight: height)
        let local = global.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
        guard local.intersects(bounds) else { return }

        // The highlighted area stays bright: it is cut out of the tint.
        context.saveGState()
        context.setBlendMode(.copy)
        NSColor.black.withAlphaComponent(0.01).setFill()
        NSBezierPath(roundedRect: local, xRadius: 6, yRadius: 6).fill()
        context.restoreGState()

        let path = NSBezierPath(roundedRect: local.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        NSColor.systemBlue.withAlphaComponent(0.1).setFill()
        path.fill()
        context.saveGState()
        context.setShadow(offset: .zero, blur: 14, color: NSColor.systemBlue.withAlphaComponent(0.55).cgColor)
        NSColor.white.withAlphaComponent(0.95).setStroke()
        path.lineWidth = 2
        path.stroke()
        context.restoreGState()

        drawLabel(highlight.label, near: local)
    }

    private func drawLabel(_ text: String, near rect: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white]
        let size = (text as NSString).size(withAttributes: attributes)
        let pill = NSSize(width: size.width + 18, height: size.height + 8)
        var origin = NSPoint(x: rect.minX, y: rect.maxY + 6)
        if origin.y + pill.height > bounds.maxY - 4 { origin.y = rect.maxY - pill.height - 6 }
        origin.x = min(max(origin.x, bounds.minX + 6), bounds.maxX - pill.width - 6)
        let frame = NSRect(origin: origin, size: pill)
        let shape = NSBezierPath(roundedRect: frame, xRadius: pill.height / 2, yRadius: pill.height / 2)
        NSColor(white: 0.08, alpha: 0.78).setFill()
        shape.fill()
        NSColor.white.withAlphaComponent(0.28).setStroke()
        shape.lineWidth = 0.8
        shape.stroke()
        (text as NSString).draw(at: NSPoint(x: frame.minX + 9, y: frame.minY + 4), withAttributes: attributes)
    }
}
