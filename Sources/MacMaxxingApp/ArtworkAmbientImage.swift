import AppKit
import CoreImage

/// Medya kapağından türeyen bulanık "ışık" görüntüsü. Önceden 34 pt'lik canlı `.blur` her karede
/// GPU'da yeniden çiziliyordu; burada kapak bir kez küçültülür, doygunluğu artırılır, bulanıklaştırılır
/// ve önbelleğe alınır. Görünüm yalnızca hazır küçük görüntüyü büyüterek çizer.
@MainActor
enum ArtworkAmbientImage {
    static let sourceEdge: CGFloat = 64
    /// 34 pt'lik bulanıklığın, ~250 pt'e büyütülen 64 px'lik görüntüdeki karşılığı.
    static let blurRadius: Double = 9
    static let saturation: Double = 1.35

    private static let cache: NSCache<NSImage, NSImage> = {
        let cache = NSCache<NSImage, NSImage>()
        cache.countLimit = 6
        return cache
    }()
    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    static func image(for artwork: NSImage) -> NSImage? {
        if let cached = cache.object(forKey: artwork) { return cached }
        guard let rendered = render(artwork) else { return nil }
        cache.setObject(rendered, forKey: artwork)
        return rendered
    }

    static func render(_ artwork: NSImage) -> NSImage? {
        var rect = CGRect(origin: .zero, size: artwork.size)
        guard let cg = artwork.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              cg.width > 0, cg.height > 0 else { return nil }
        let scale = sourceEdge / CGFloat(max(cg.width, cg.height))
        let input = CIImage(cgImage: cg)
            .transformed(by: CGAffineTransform(scaleX: min(scale, 1), y: min(scale, 1)))
        let extent = input.extent
        let colored = input.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: saturation])
        let blurred = colored
            .clampedToExtent()
            .applyingGaussianBlur(sigma: blurRadius)
            .cropped(to: extent)
        guard let output = context.createCGImage(blurred, from: extent) else { return nil }
        return NSImage(cgImage: output, size: NSSize(width: output.width, height: output.height))
    }
}
