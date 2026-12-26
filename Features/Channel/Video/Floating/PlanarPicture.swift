@preconcurrency import Accelerate
import CoreGraphics
import CoreVideo

/// A drawing in the two planes video is made of, brightness and color, so it can be put into a video frame by copying or,
/// where it lets the frame through, by blending. It never changes once it is made.
nonisolated final class PlanarPicture: Sendable {
    let width: Int
    let height: Int
    private let luma: [UInt8]
    private let chroma: [UInt8]
    /// How opaque each pixel and each pair of colors is; nil for a picture that covers everything.
    private let cover: (luma: [UInt8], chroma: [UInt8])?

    var byteCount: Int { luma.count + chroma.count + (cover.map { $0.luma.count + $0.chroma.count } ?? 0) }

    /// Draws a picture `width` by `height` pixels, both even, with the origin in the upper left corner.
    init?(width: Int, height: Int, isOpaque: Bool, draw: (CGContext) -> Void) {
        guard width >= 2, height >= 2, width.isMultiple(of: 2), height.isMultiple(of: 2),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ), let pixels = context.data else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        draw(context)
        var luma = [UInt8](repeating: 0, count: width * height), chroma = [UInt8](repeating: 0, count: width * height / 2)
        guard Self.convert(pixels, width: width, height: height, rowBytes: context.bytesPerRow, luma: &luma, chroma: &chroma) else { return nil }
        self.width = width
        self.height = height
        self.luma = luma
        self.chroma = chroma
        cover = isOpaque ? nil : Self.cover(of: pixels.assumingMemoryBound(to: UInt8.self), width: width, height: height, rowBytes: context.bytesPerRow)
    }

    private static func convert(_ pixels: UnsafeMutableRawPointer, width: Int, height: Int, rowBytes: Int, luma: inout [UInt8], chroma: inout [UInt8]) -> Bool {
        guard var conversion = toVideo else { return false }
        var source = vImage_Buffer(data: pixels, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: rowBytes)
        return luma.withUnsafeMutableBytes { luma in
            chroma.withUnsafeMutableBytes { chroma in
                var bright = vImage_Buffer(data: luma.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
                var color = vImage_Buffer(data: chroma.baseAddress, height: vImagePixelCount(height / 2), width: vImagePixelCount(width / 2), rowBytes: width)
                let order: [UInt8] = [3, 2, 1, 0]
                return vImageConvert_ARGB8888To420Yp8_CbCr8(&source, &bright, &color, &conversion, order, vImage_Flags(kvImageNoFlags)) == kvImageNoError
            }
        }
    }

    /// From sRGB to the range and colors of high definition video.
    private static let toVideo: vImage_ARGBToYpCbCr? = {
        var range = vImage_YpCbCrPixelRange(Yp_bias: 16, CbCr_bias: 128, YpRangeMax: 235, CbCrRangeMax: 240, YpMax: 235, YpMin: 16, CbCrMax: 240, CbCrMin: 16)
        var conversion = vImage_ARGBToYpCbCr()
        let error = vImageConvert_ARGBToYpCbCr_GenerateConversion(
            kvImage_ARGBToYpCbCrMatrix_ITU_R_709_2, &range, &conversion, kvImageARGB8888, kvImage420Yp8_CbCr8, vImage_Flags(kvImageNoFlags)
        )
        return error == kvImageNoError ? conversion : nil
    }()

    private static func cover(of pixels: UnsafePointer<UInt8>, width: Int, height: Int, rowBytes: Int) -> (luma: [UInt8], chroma: [UInt8]) {
        var luma = [UInt8](repeating: 0, count: width * height), chroma = [UInt8](repeating: 0, count: width * height / 2)
        for y in 0..<height {
            for x in 0..<width { luma[y * width + x] = pixels[y * rowBytes + x * 4 + 3] }
        }
        for y in stride(from: 0, to: height, by: 2) {
            for x in stride(from: 0, to: width, by: 2) {
                let at = y * width + x
                let mean = UInt8((Int(luma[at]) + Int(luma[at + 1]) + Int(luma[at + width]) + Int(luma[at + width + 1]) + 2) / 4)
                chroma[y / 2 * width + x] = mean
                chroma[y / 2 * width + x + 1] = mean
            }
        }
        return (luma, chroma)
    }

    /// Puts the picture into `frame` with its upper left corner at `x` and `y`, as far as it lies in the part of the frame
    /// from `rows` and `columns`. All of them are even.
    func put(into frame: VideoPlanes, x: Int, y: Int, rows: Range<Int>, columns: Range<Int>) {
        let left = max(x, columns.lowerBound), right = min(x + width, columns.upperBound)
        let top = max(y, rows.lowerBound), bottom = min(y + height, rows.upperBound)
        guard left < right, top < bottom else { return }
        let part = Part(from: (left - x, top - y), to: (left, top), width: right - left, height: bottom - top, stride: width)
        let half = Part(from: (left - x, (top - y) / 2), to: (left, top / 2), width: right - left, height: (bottom - top) / 2, stride: width)
        guard let cover else {
            Self.copy(luma, part, to: frame.luma, rowBytes: frame.lumaRowBytes)
            Self.copy(chroma, half, to: frame.chroma, rowBytes: frame.chromaRowBytes)
            return
        }
        Self.blend(luma, cover.luma, part, over: frame.luma, rowBytes: frame.lumaRowBytes, zero: 16)
        Self.blend(chroma, cover.chroma, half, over: frame.chroma, rowBytes: frame.chromaRowBytes, zero: 128)
    }

    private struct Part {
        let from: (x: Int, y: Int)
        let to: (x: Int, y: Int)
        let width: Int
        let height: Int
        let stride: Int
    }

    private static func copy(_ plane: [UInt8], _ part: Part, to target: UnsafeMutablePointer<UInt8>, rowBytes: Int) {
        plane.withUnsafeBufferPointer { plane in
            guard let source = plane.baseAddress else { return }
            for row in 0..<part.height {
                memcpy(target + (part.to.y + row) * rowBytes + part.to.x, source + (part.from.y + row) * part.stride + part.from.x, part.width)
            }
        }
    }

    /// The drawing's colors are already weighed by how opaque they are, around `zero`, so what is under it only has to give
    /// way: new = drawing + (1 - cover) × (old - zero).
    private static func blend(_ plane: [UInt8], _ cover: [UInt8], _ part: Part, over target: UnsafeMutablePointer<UInt8>, rowBytes: Int, zero: Int32) {
        plane.withUnsafeBufferPointer { plane in
            cover.withUnsafeBufferPointer { cover in
                guard let source = plane.baseAddress, let covers = cover.baseAddress else { return }
                for row in 0..<part.height {
                    let from = (part.from.y + row) * part.stride + part.from.x
                    let old = target + (part.to.y + row) * rowBytes + part.to.x, new = source + from, weight = covers + from
                    for x in 0..<part.width {
                        let under = (255 - Int32(weight[x])) &* (Int32(old[x]) &- zero)
                        old[x] = UInt8(truncatingIfNeeded: min(max(Int32(new[x]) &+ (under &* 257 &+ 32768) >> 16, 0), 255))
                    }
                }
            }
        }
    }
}

/// The two planes of a video frame while it is written.
nonisolated struct VideoPlanes {
    let width: Int
    let height: Int
    let luma: UnsafeMutablePointer<UInt8>
    let chroma: UnsafeMutablePointer<UInt8>
    let lumaRowBytes: Int
    let chromaRowBytes: Int

    /// The planes of a buffer that is locked for as long as they are used.
    init?(_ buffer: CVPixelBuffer) {
        guard CVPixelBufferGetPlaneCount(buffer) == 2, let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
              let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else { return nil }
        width = CVPixelBufferGetWidth(buffer)
        height = CVPixelBufferGetHeight(buffer)
        self.luma = luma.assumingMemoryBound(to: UInt8.self)
        self.chroma = chroma.assumingMemoryBound(to: UInt8.self)
        lumaRowBytes = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        chromaRowBytes = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
    }

    /// Fills everything with video's black.
    func clear() {
        memset(luma, 16, lumaRowBytes * height)
        memset(chroma, 128, chromaRowBytes * (height / 2))
    }

    /// Puts another frame into `box`, copied where it has that size and scaled where the window has just changed its own.
    func put(_ frame: VideoPlanes, x: Int, y: Int, width: Int, height: Int) {
        if frame.width == width, frame.height == height {
            for row in 0..<height { memcpy(luma + (y + row) * lumaRowBytes + x, frame.luma + row * frame.lumaRowBytes, width) }
            for row in 0..<height / 2 { memcpy(chroma + (y / 2 + row) * chromaRowBytes + x, frame.chroma + row * frame.chromaRowBytes, width) }
            return
        }
        var bright = frame.buffer(of: frame.luma, frame.width, frame.height, frame.lumaRowBytes)
        var brightTarget = buffer(of: luma + y * lumaRowBytes + x, width, height, lumaRowBytes)
        vImageScale_Planar8(&bright, &brightTarget, nil, vImage_Flags(kvImageNoFlags))
        var color = frame.buffer(of: frame.chroma, frame.width / 2, frame.height / 2, frame.chromaRowBytes)
        var colorTarget = buffer(of: chroma + y / 2 * chromaRowBytes + x, width / 2, height / 2, chromaRowBytes)
        vImageScale_CbCr8(&color, &colorTarget, nil, vImage_Flags(kvImageNoFlags))
    }

    /// Puts `rows` of a frame as wide as this one, both ends even, at the top.
    func put(rows: Range<Int>, of frame: VideoPlanes) {
        let first = rows.lowerBound
        for row in 0..<min(rows.count, height) {
            memcpy(luma + row * lumaRowBytes, frame.luma + (first + row) * frame.lumaRowBytes, min(width, frame.width))
        }
        for row in 0..<min(rows.count, height) / 2 {
            memcpy(chroma + row * chromaRowBytes, frame.chroma + (first / 2 + row) * frame.chromaRowBytes, min(width, frame.width))
        }
    }

    private func buffer(of plane: UnsafeMutablePointer<UInt8>, _ width: Int, _ height: Int, _ rowBytes: Int) -> vImage_Buffer {
        vImage_Buffer(data: plane, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: rowBytes)
    }
}
