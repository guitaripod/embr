import CoreText
import Metal
import UIKit

/// A finished texture on its way back to the main thread; nothing writes to it after it is made.
struct TextureBox: @unchecked Sendable {
    let texture: MTLTexture?
}

/// Makes the hearth's textures off the main thread: each favorite's picture as a square with every mip level, so a
/// small coal is as smooth as a large flame, a lettered disc for a channel whose picture has not come, and each live
/// channel's name and audience as a two-channel mask (the text, and a blurred copy that keeps it readable over fire).
final class HearthArtwork: @unchecked Sendable {
    private let parts: HearthRenderer.Parts
    private let queue = DispatchQueue(label: "embr.hearth.artwork", qos: .userInitiated)

    static let pictureSide = 192
    static let labelHeight: CGFloat = 32

    init(parts: HearthRenderer.Parts) {
        self.parts = parts
    }

    func picture(from image: UIImage?, name: String, seed: Double, completion: @escaping @Sendable (MTLTexture?) -> Void) {
        let cgImage = image?.cgImage
        queue.async { [parts] in
            let side = Self.pictureSide
            guard let context = Self.colorContext(side: side) else { return completion(nil) }
            if let cgImage {
                Self.drawFilling(cgImage, in: context, side: side)
            } else {
                Self.drawLetter(of: name, seed: seed, in: context, side: side)
            }
            completion(Self.mippedTexture(from: context, side: side, parts: parts))
        }
    }

    func picture(from image: UIImage?, name: String, seed: Double) async -> MTLTexture? {
        let box: TextureBox = await withCheckedContinuation { continuation in
            picture(from: image, name: name, seed: seed) { texture in
                continuation.resume(returning: TextureBox(texture: texture))
            }
        }
        return box.texture
    }

    func label(name: String, detail: String?, width: CGFloat, scale: CGFloat, completion: @escaping @Sendable (HearthLabelArt?) -> Void) {
        queue.async { [parts] in
            completion(Self.labelArt(name: name, detail: detail, width: width, scale: scale, device: parts.device))
        }
    }

    /// The lettered disc the fire draws for a channel without a picture, as an image for a view to show.
    static func letterImage(of name: String, seed: Double, side: CGFloat, scale: CGFloat) -> UIImage? {
        let pixels = max(Int((side * scale).rounded(.up)), 1)
        guard let context = colorContext(side: pixels) else { return nil }
        drawLetter(of: name, seed: seed, in: context, side: pixels)
        return context.makeImage().map { UIImage(cgImage: $0, scale: scale, orientation: .up) }
    }

    private static func colorContext(side: Int) -> CGContext? {
        CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
    }

    private static func drawFilling(_ image: CGImage, in context: CGContext, side: Int) {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let fill = CGFloat(side) / max(min(width, height), 1)
        let size = CGSize(width: width * fill, height: height * fill)
        let origin = CGPoint(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: origin, size: size))
    }

    /// The channel's first letter on a disc of its own colour, until its picture arrives.
    private static func drawLetter(of name: String, seed: Double, in context: CGContext, side: Int) {
        let hue = CGFloat(seed)
        let top = UIColor(hue: hue, saturation: 0.55, brightness: 0.62, alpha: 1).cgColor
        let bottom = UIColor(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.34, alpha: 1).cgColor
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [top, bottom] as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: CGFloat(side)), end: .zero, options: [])
        }
        let letter = String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased()
        let font = UIFont.systemFont(ofSize: CGFloat(side) * 0.46, weight: .bold)
        let text = NSAttributedString(string: letter, attributes: [.font: font, .foregroundColor: UIColor.white])
        let line = CTLineCreateWithAttributedString(text)
        let glyphs = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        context.textPosition = CGPoint(x: bounds.midX - glyphs.midX, y: bounds.midY - glyphs.midY)
        CTLineDraw(line, context)
    }

    private static func mippedTexture(from context: CGContext, side: Int, parts: HearthRenderer.Parts) -> MTLTexture? {
        guard let data = context.data else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: true)
        descriptor.usage = [.shaderRead]
        guard let texture = parts.device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: data, bytesPerRow: side * 4)
        guard let buffer = parts.queue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() else { return texture }
        blit.generateMipmaps(for: texture)
        blit.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        return texture
    }

    /// The name on the first line and the audience on the second, centred and cut short with an ellipsis, drawn in
    /// one channel and blurred into the other.
    private static func labelArt(name: String, detail: String?, width: CGFloat, scale: CGFloat, device: MTLDevice) -> HearthLabelArt? {
        let pixelWidth = Int((width * scale).rounded(.up))
        let pixelHeight = Int((labelHeight * scale).rounded(.up))
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }
        let nameFont = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        let detailFont = UIFont.systemFont(ofSize: 10.5, weight: .medium)
        let text = mask(width: pixelWidth, height: pixelHeight, scale: scale, shadow: false) { context in
            drawLine(name, font: nameFont, gray: 1, width: width, baseline: labelHeight - 13, in: context)
            if let detail { drawLine(detail, font: detailFont, gray: 0.72, width: width, baseline: labelHeight - 26.5, in: context) }
        }
        let halo = mask(width: pixelWidth, height: pixelHeight, scale: scale, shadow: true) { context in
            drawLine(name, font: nameFont, gray: 1, width: width, baseline: labelHeight - 13, in: context)
            if let detail { drawLine(detail, font: detailFont, gray: 1, width: width, baseline: labelHeight - 26.5, in: context) }
        }
        guard let text, let halo else { return nil }
        var paired = [UInt8](repeating: 0, count: pixelWidth * pixelHeight * 2)
        for index in 0..<(pixelWidth * pixelHeight) {
            paired[index * 2] = text[index]
            paired[index * 2 + 1] = max(halo[index], text[index])
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg8Unorm, width: pixelWidth, height: pixelHeight, mipmapped: false)
        descriptor.usage = [.shaderRead]
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, pixelWidth, pixelHeight), mipmapLevel: 0, withBytes: paired, bytesPerRow: pixelWidth * 2)
        return HearthLabelArt(texture: texture, size: SIMD2(Double(width), Double(labelHeight)))
    }

    private static func mask(width: Int, height: Int, scale: CGFloat, shadow: Bool, draw: (CGContext) -> Void) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: width * height)
        let drawn: Bool = bytes.withUnsafeMutableBytes { raw in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.scaleBy(x: scale, y: scale)
            if shadow {
                context.setShadow(offset: .zero, blur: 5 * scale, color: UIColor.white.cgColor)
            }
            draw(context)
            if shadow {
                draw(context)
            }
            return true
        }
        return drawn ? bytes : nil
    }

    private static func drawLine(_ string: String, font: UIFont, gray: CGFloat, width: CGFloat, baseline: CGFloat, in context: CGContext) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(white: gray, alpha: 1)]
        let full = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "\u{2026}", attributes: attributes))
        let line = CTLineCreateTruncatedLine(full, Double(width - 4), .end, ellipsis) ?? full
        let lineWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        context.textPosition = CGPoint(x: ((width - lineWidth) / 2).rounded(), y: baseline)
        CTLineDraw(line, context)
    }
}
