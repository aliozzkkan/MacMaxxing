import AppKit
import MacMaxxingCore
import SwiftUI

/// Liquid Glass surface for small floating bars; falls back to a material and respects Reduce Transparency.
struct GlassBarBackground<S: InsettableShape>: View {
    let shape: S

    var body: some View {
        Group {
            if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
                shape.fill(Color(white: 0.16, opacity: 0.94))
            } else if #available(macOS 26.0, *) {
                Color.clear.glassEffect(.regular, in: shape)
            } else {
                AppGlassMaterialView().clipShape(shape)
            }
        }
        .overlay(shape.strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8))
    }
}

/// Compact Liquid Glass toolbar of the markup editor.
struct ScreenshotAnnotationToolbar: View {
    @ObservedObject var editor: ScreenshotAnnotationEditor
    let isSaving: Bool
    let onSave: (Bool) -> Void

    private var showsTextSize: Bool {
        editor.tool == .text || editor.selectedAnnotation?.kind == .text
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            VStack(spacing: 4) {
                HStack(spacing: 10) {
                    toolButtons
                    separator
                    styleControls
                    separator
                    historyControls
                    Spacer(minLength: 0)
                }
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) { Spacer(minLength: 0); saveControls }
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            VStack(spacing: 4) {
                HStack(spacing: 10) { toolButtons; separator; historyControls }
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 10) { styleControls }
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
                saveControls
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(GlassBarBackground(shape: RoundedRectangle(cornerRadius: 18, style: .continuous)))
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private var separator: some View {
        Divider().frame(height: 20).overlay(Color.white.opacity(0.2))
    }

    private var toolButtons: some View {
        HStack(spacing: 4) {
            ForEach(ScreenshotAnnotationTool.allCases) { tool in
                Button { editor.selectTool(tool) } label: {
                    Image(systemName: tool.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 28, height: 28)
                        .foregroundStyle(editor.tool == tool ? Color.blue : Color.white.opacity(0.84))
                        .background(Circle().fill(editor.tool == tool ? Color.blue.opacity(0.2) : Color.clear))
                        .overlay(Circle().stroke(editor.tool == tool ? Color.blue.opacity(0.7) : Color.clear, lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("\(tool.title) (\(String(tool.shortcut).uppercased()))")
                .accessibilityLabel(tool.title)
            }
        }
    }

    private var styleControls: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(ScreenshotAnnotationColor.allCases) { color in
                    Button { editor.setColor(color) } label: {
                        Circle()
                            .fill(Color(nsColor: color.color))
                            .frame(width: 15, height: 15)
                            .overlay {
                                Circle()
                                    .stroke(Color.white.opacity(editor.color == color ? 0.95 : 0.2),
                                            lineWidth: editor.color == color ? 2 : 1)
                                    .padding(-3)
                            }
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(color.rawValue)
                }
            }
            HStack(spacing: 2) {
                ForEach([CGFloat(0.004), 0.008, 0.014], id: \.self) { (width: CGFloat) in
                    Button { editor.setWidthFraction(width) } label: {
                        widthDot(width)
                    }
                    .buttonStyle(.plain)
                    .help(L10n.tr("Çizgi kalınlığı"))
                }
            }
            if showsTextSize {
                HStack(spacing: 2) {
                    ForEach(ScreenshotAnnotation.TextSize.allCases, id: \.self) { size in
                        Button { editor.setTextSize(size) } label: {
                            Text(verbatim: size.label)
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .frame(width: 24, height: 24)
                                .foregroundStyle(editor.textSize == size ? Color.blue : Color.white.opacity(0.84))
                                .background(Circle().fill(editor.textSize == size ? Color.blue.opacity(0.22) : Color.clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(L10n.tr("Metin boyutu"))
                    }
                }
            }
        }
    }

    private func widthDot(_ width: CGFloat) -> some View {
        let diameter: CGFloat = max(4, width * 700)
        let selected = editor.widthFraction == width
        return Circle()
            .fill(Color.white.opacity(0.84))
            .frame(width: diameter, height: diameter)
            .frame(width: 24, height: 24)
            .background(Circle().fill(selected ? Color.blue.opacity(0.22) : Color.clear))
            .contentShape(Rectangle())
    }

    private var historyControls: some View {
        HStack(spacing: 4) {
            iconButton("arrow.uturn.backward", help: L10n.tr("Geri al"), enabled: editor.canUndo && editor.editingTextID == nil) {
                editor.undo()
            }
            .keyboardShortcut("z", modifiers: .command)
            iconButton("arrow.uturn.forward", help: L10n.tr("Yinele"), enabled: editor.canRedo && editor.editingTextID == nil) {
                editor.redo()
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            iconButton("trash", help: L10n.tr("Seçili işareti sil"), enabled: editor.selection != nil && editor.editingTextID == nil) {
                editor.deleteSelection()
            }
        }
    }

    private func iconButton(_ symbol: String, help: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(enabled ? 0.84 : 0.3))
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
        .accessibilityLabel(help)
    }

    private var saveControls: some View {
        HStack(spacing: 8) {
            if let name = editor.savedName {
                Label(name, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.green.opacity(0.86))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 96, alignment: .trailing)
            }
            saveButton(L10n.tr("Kopyala"), symbol: "doc.on.doc", prominent: false, enabled: true,
                       help: L10n.tr("İşaretli görseli panoya kopyala")) {
                if !editor.copyRendered() { NSSound.beep() }
            }
            saveButton(L10n.tr("Üzerine yaz"), symbol: "square.and.arrow.down.fill", prominent: false,
                       enabled: !editor.annotations.isEmpty && !isSaving,
                       help: L10n.tr("İşaretlemeleri mevcut ekran görüntüsüne kaydet")) { onSave(true) }
            saveButton(L10n.tr("Kopyayı kaydet"), symbol: "square.and.arrow.down", prominent: true,
                       enabled: !editor.annotations.isEmpty && !isSaving,
                       help: L10n.tr("İşaretlenmiş PNG kopyasını aynı klasöre kaydet")) { onSave(false) }
        }
    }

    private func saveButton(_ title: String, symbol: String, prominent: Bool, enabled: Bool, help: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Capsule().fill(Color.blue.opacity(prominent ? (enabled ? 0.28 : 0.1) : 0)))
                .overlay(Capsule().stroke(Color.white.opacity(prominent ? 0.0 : 0.16), lineWidth: 0.6))
                .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }
}

/// Image with live annotations, selection handles and in-place text editing.
struct ScreenshotAnnotationCanvas: View {
    @ObservedObject var editor: ScreenshotAnnotationEditor
    let isAnnotating: Bool
    @State private var isDragging = false
    @FocusState private var canvasFocused: Bool
    @FocusState private var textFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            let fitted = aspectFit(editor.imageSize, in: proxy.size)
            ZStack(alignment: .topLeading) {
                preview
                    .frame(width: fitted.width, height: fitted.height)
                if isAnnotating {
                    selectionOverlay(fitted: fitted)
                        .frame(width: fitted.width, height: fitted.height)
                        .allowsHitTesting(false)
                    Color.clear
                        .frame(width: fitted.width, height: fitted.height)
                        .contentShape(Rectangle())
                        .gesture(dragGesture(fitted: fitted))
                    if let id = editor.editingTextID, let item = editor.annotations.first(where: { $0.id == id }) {
                        textField(for: item, fitted: fitted)
                    }
                }
            }
            .frame(width: fitted.width, height: fitted.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .padding(18)
        .focusable(isAnnotating)
        .focusEffectDisabled()
        .focused($canvasFocused)
        .onKeyPress(phases: .down) { press in handleKey(press) }
        .onAppear { if isAnnotating { canvasFocused = true } }
        .onChange(of: isAnnotating) { _, now in if now { canvasFocused = true } }
    }

    @ViewBuilder
    private var preview: some View {
        if let cg = editor.previewImage() {
            Image(decorative: cg, scale: 1).resizable().interpolation(.high)
        } else {
            Image(nsImage: editor.image).resizable()
        }
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard isAnnotating, editor.editingTextID == nil else { return .ignored }
        if press.key == .delete || press.key == .deleteForward {
            editor.deleteSelection()
            return .handled
        }
        guard press.modifiers.isDisjoint(with: [.command, .control, .option]),
              let character = press.characters.first,
              let tool = ScreenshotAnnotationTool.tool(forKey: character) else { return .ignored }
        editor.selectTool(tool)
        return .handled
    }

    private func dragGesture(fitted: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard fitted.width > 0, fitted.height > 0 else { return }
                let point = CGPoint(x: value.location.x / fitted.width, y: value.location.y / fitted.height)
                if !isDragging {
                    isDragging = true
                    canvasFocused = true
                    editor.pointerDown(at: CGPoint(x: value.startLocation.x / fitted.width,
                                                   y: value.startLocation.y / fitted.height))
                }
                editor.pointerDragged(to: point)
            }
            .onEnded { value in
                guard fitted.width > 0, fitted.height > 0 else { return }
                if !isDragging {
                    editor.pointerDown(at: CGPoint(x: value.location.x / fitted.width, y: value.location.y / fitted.height))
                }
                editor.pointerDragged(to: CGPoint(x: value.location.x / fitted.width, y: value.location.y / fitted.height))
                isDragging = false
                editor.pointerUp()
            }
    }

    private func selectionOverlay(fitted: CGSize) -> some View {
        Canvas { context, size in
            guard let selected = editor.selectedAnnotation, editor.editingTextID != selected.id else { return }
            let b = ScreenshotAnnotationGeometry.bounds(of: selected, imageSize: editor.imageSize)
            let rect = CGRect(x: b.minX * size.width, y: b.minY * size.height,
                              width: b.width * size.width, height: b.height * size.height).insetBy(dx: -4, dy: -4)
            context.stroke(Path(roundedRect: rect, cornerRadius: 4), with: .color(.white.opacity(0.9)),
                           style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            for item in ScreenshotAnnotationGeometry.handles(of: selected) {
                let c = CGPoint(x: item.point.x * size.width, y: item.point.y * size.height)
                let dot = CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)
                context.fill(Path(ellipseIn: dot), with: .color(.white))
                context.stroke(Path(ellipseIn: dot), with: .color(.blue), lineWidth: 1.5)
            }
        }
    }

    private func textField(for item: ScreenshotAnnotation, fitted: CGSize) -> some View {
        let pixels = editor.imageSize
        let layout = ScreenshotAnnotationGeometry.textLayout(for: item, imageSize: pixels)
        let scale = pixels.width > 0 ? fitted.width / pixels.width : 1
        let size = max(8, layout.fontSize * scale)
        let width = min(max(layout.rect.width * scale + size, 80), max(80, fitted.width - layout.rect.minX * scale))
        return TextField("", text: Binding(get: { item.text }, set: { editor.updateEditingText($0) }),
                         prompt: Text(L10n.tr("Metin")).foregroundStyle(.white.opacity(0.5)))
            .textFieldStyle(.plain)
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(Color(nsColor: item.color.color))
            .focused($textFocused)
            .onSubmit { editor.commitTextEditing(); canvasFocused = true }
            .onExitCommand { editor.commitTextEditing(); canvasFocused = true }
            .padding(.horizontal, 4)
            .frame(width: width, height: max(layout.rect.height * scale, size * 1.3), alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.black.opacity(0.35)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.blue.opacity(0.8), lineWidth: 1))
            .offset(x: layout.rect.minX * scale, y: layout.rect.minY * scale)
            .onAppear { textFocused = true }
    }

    private func aspectFit(_ imageSize: CGSize, in container: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0, container.width > 0, container.height > 0 else { return .zero }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        return CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    }
}
