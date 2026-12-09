import CoreImage
import UIKit

/// Blurs a clip's poster once, off the main thread, so the letterbox behind a page is a picture
/// rather than a live blur that re-composites under a running player every frame.
nonisolated enum ClipBackdrop {
    private nonisolated(unsafe) static let context = CIContext(options: [.useSoftwareRenderer: false])

    static func blurred(_ image: UIImage, radius: CGFloat = 28) -> UIImage? {
        guard let source = image.cgImage else { return nil }
        let input = CIImage(cgImage: source)
        guard let filter = CIFilter(name: "CIGaussianBlur", parameters: [
            kCIInputImageKey: input,
            kCIInputRadiusKey: radius
        ]), let output = filter.outputImage else { return nil }
        let cropped = output.cropped(to: input.extent)
        guard let result = context.createCGImage(cropped, from: input.extent) else { return nil }
        return UIImage(cgImage: result, scale: image.scale, orientation: image.imageOrientation)
    }
}
