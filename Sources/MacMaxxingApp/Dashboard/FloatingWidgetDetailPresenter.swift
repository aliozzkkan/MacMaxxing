import AppKit
import Charts
import Combine
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers

struct FloatingWidgetDetailPresenter: NSViewRepresentable {
    let popup: IslandPopup?
    let size: CGSize
    let opacity: Double
    let surfaceOpacity: Double
    /// Cam görünümde panelin açık/koyu teması; nil: klasik, pencere görünümüne dokunulmaz.
    var glassIsLight: Bool?
    let content: () -> AnyView

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard popup != nil else {
            context.coordinator.close()
            return
        }

        context.coordinator.show(
            rootView: AnyView(
                content()
                    // Detay yüzeyi isabet testine katılmaz; boş ve pasif alanlara
                    // basıldığında bu katman pencereyi sürükler.
                    .background(AppWindowDragArea())
                    .environment(\.detailSurfaceOpacity, opacity)
                    .environment(\.widgetDetailSurfaceOpacity, surfaceOpacity)
            ),
            size: NSSize(width: size.width, height: size.height),
            anchorWindow: nsView.window,
            glassIsLight: glassIsLight
        )
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.close()
    }

    @MainActor
    final class Coordinator {
        private var panel: NSPanel?

        func show(rootView: AnyView, size: NSSize, anchorWindow: NSWindow?, glassIsLight: Bool?) {
            let panel = panel ?? makePanel()
            // Açık cam temasında AppKit denetimleri ve sistem renkleri de açık çözülsün.
            panel.appearance = glassIsLight.flatMap { NSAppearance(named: $0 ? .aqua : .darkAqua) }
            let shouldPlaceInitially = !panel.isVisible
            self.panel = panel

            // Fare basılıyken kök görünümü değiştirmek, mouseDown ile mouseUp
            // arasındaki Button kimliğini yok ederek tıklamayı düşürür.
            guard FloatingDetailUpdatePolicy.shouldRefreshContent(
                isVisible: panel.isVisible,
                isPointerButtonPressed: NSEvent.pressedMouseButtons != 0
            ) else {
                return
            }

            // Cam görünümde her açılış taze bir görünümle başlar; böylece açılış animasyonu yeniden oynar.
            if glassIsLight != nil, shouldPlaceInitially { panel.contentView = nil }

            if let hostingView = panel.contentView as? AppWindowHostingView<AnyView> {
                hostingView.rootView = rootView
            } else {
                panel.contentView = AppWindowHostingView(rootView: rootView)
            }

            panel.setContentSize(size)
            if shouldPlaceInitially {
                place(panel, beside: anchorWindow)
                panel.orderFrontRegardless()
                panel.makeKey()
            }
        }

        func close() {
            panel?.orderOut(nil)
        }

        private func makePanel() -> NSPanel {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 600, height: 430),
                styleMask: [.titled, .utilityWindow, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            panel.title = L10n.tr("Widget Detayı")
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.titlebarSeparatorStyle = .none
            panel.standardWindowButton(.closeButton)?.isHidden = true
            panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
            panel.standardWindowButton(.zoomButton)?.isHidden = true
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = true
            panel.isMovable = true
            // Teleprompter ile aynı pencere davranışı: kontroller tıklanabilir
            // kalırken detay yüzeyinin boş alanları pencereyi sürükler.
            panel.isMovableByWindowBackground = true
            AppWindowChrome.configure(panel)
            panel.minSize = NSSize(width: 320, height: 300)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            return panel
        }

        /// Opens under the panel (not centred over it, where the panel window would cover it).
        private func place(_ panel: NSPanel, beside anchorWindow: NSWindow?) {
            let screen = anchorWindow?.screen ?? NSScreen.main
            guard let visibleFrame = screen?.visibleFrame else {
                panel.center()
                return
            }
            let midX = anchorWindow?.frame.midX ?? visibleFrame.midX
            let topLimit = AppWindowPlacement.panelBottom(on: screen, excluding: panel)
            panel.setFrameOrigin(AppWindowPlacement.origin(
                for: panel.frame.size, centeredOn: midX, in: visibleFrame, below: topLimit))
        }
    }
}

enum FloatingDetailUpdatePolicy {
    static func shouldRefreshContent(
        isVisible: Bool,
        isPointerButtonPressed: Bool
    ) -> Bool {
        !isVisible || !isPointerButtonPressed
    }
}

/// SwiftUI'nin DragGesture'i gerçek trackpad/mouse scroll olaylarını görmez.
/// Bu görünüm yalnızca kendi dashboard alanındaki AppKit scroll olaylarını
/// dinler ve bir fiziksel hareketi en fazla bir sayfa geçişine dönüştürür.
