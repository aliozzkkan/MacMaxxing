import AppKit
import MacMaxxingCore
import SwiftUI

/// Vurgu rengi için 12 hazır renk. Tıklanan renk vurgu rengini (ve vurguyu izleyen cam tonunu) belirler.
struct AccentSwatchRow: View {
    @Binding var selection: Color
    let primaryText: Color
    let separator: Color

    private let columns = Array(repeating: GridItem(.flexible(minimum: 24, maximum: 34), spacing: 10), count: 12)

    var body: some View {
        let current = selection.appColorValue
        LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
            ForEach(AccentColorPalette.swatches, id: \.id) { swatch in
                let isSelected = swatch.color == current
                Button {
                    selection = swatch.color.swiftUIColor
                } label: {
                    ZStack {
                        Circle().fill(swatch.color.swiftUIColor)
                        Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5)
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.45), radius: 1)
                        }
                    }
                    .frame(width: 26, height: 26)
                    .padding(3)
                    .overlay(
                        Circle().strokeBorder(isSelected ? primaryText.opacity(0.9) : Color.clear, lineWidth: 2)
                    )
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .focusable()
                .appInteractiveHover(scale: 1.08)
                .help(swatch.name)
                .accessibilityLabel(swatch.name)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(L10n.tr("Hazır renkler")))
    }
}

/// Menü çubuğu simgesi seçimi: 6 sembol yan yana.
struct StatusItemSymbolPicker: View {
    let selection: StatusItemSymbol
    let accent: Color
    let primaryText: Color
    let separator: Color
    let onSelect: (StatusItemSymbol) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(StatusItemSymbol.allCases, id: \.self) { symbol in
                let isSelected = symbol == selection
                Button { onSelect(symbol) } label: {
                    Image(systemName: symbol.symbolName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isSelected ? accent : primaryText.opacity(0.8))
                        .frame(width: 38, height: 32)
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(isSelected ? accent : separator, lineWidth: isSelected ? 2 : 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .focusable()
                .appInteractiveHover(scale: 1.05)
                .help(symbol.title)
                .accessibilityLabel(symbol.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

/// Uygulama simgesi renk varyantları: özgün simgenin tonu döndürülmüş küçük resimler.
struct AppIconVariantPicker: View {
    let selection: AppIconVariant
    let accent: Color
    let primaryText: Color
    let separator: Color
    let image: (AppIconVariant) -> NSImage?
    let onSelect: (AppIconVariant) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(AppIconVariant.allCases, id: \.self) { variant in
                let isSelected = variant == selection
                Button { onSelect(variant) } label: {
                    Group {
                        if let icon = image(variant) {
                            Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
                        } else {
                            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(separator)
                        }
                    }
                    .frame(width: 38, height: 38)
                    .padding(4)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(isSelected ? accent : separator, lineWidth: isSelected ? 2 : 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .focusable()
                .appInteractiveHover(scale: 1.05)
                .help(variant.title)
                .accessibilityLabel(variant.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}
