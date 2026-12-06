import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Turns pasteboard image data into what Tuck stores: PNG for normal
/// screenshots, HEIC (scaled down if needed) when an image is over the
/// per-image limit.
public enum ImageStore {
    public struct Prepared {
        public let data: Data
        public let ext: String
        public let width: Int
        public let height: Int
        public let shrunk: Bool
    }

    public enum Outcome {
        case keep(Prepared)
        case skip(reason: String)
    }

    public static func prepare(_ input: Data, maxBytes: Int64, oversized: StorageLimits.OversizedImage) -> Outcome {
        guard let src = CGImageSourceCreateWithData(input as CFData, nil),
              let type = CGImageSourceGetType(src) as String?,
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { return .skip(reason: "unreadable image") }

        // TIFF from the pasteboard is uncompressed; store it as PNG instead.
        var data = input
        var ext = UTType(type)?.preferredFilenameExtension ?? "png"
        if type == UTType.tiff.identifier || type == "com.apple.pict" {
            guard let png = encode(img, as: UTType.png, quality: nil) else { return .skip(reason: "could not encode") }
            data = png
            ext = "png"
        }
        if maxBytes <= 0 || Int64(data.count) <= maxBytes {
            return .keep(Prepared(data: data, ext: ext, width: img.width, height: img.height, shrunk: false))
        }
        if oversized == .skip {
            return .skip(reason: "image is \(ByteFormat.string(Int64(data.count))), over the \(ByteFormat.string(maxBytes)) limit")
        }
        // Re-encode as HEIC, then scale down until it fits.
        let heic = UTType.heic
        var current = img
        for _ in 0..<10 {
            if let out = encode(current, as: heic, quality: 0.78) ?? encode(current, as: .jpeg, quality: 0.8),
               Int64(out.count) <= maxBytes {
                let e = out.starts(with: [0xFF, 0xD8]) ? "jpg" : "heic"
                return .keep(Prepared(data: out, ext: e, width: current.width, height: current.height, shrunk: true))
            }
            guard let smaller = scale(current, by: 0.75) else { break }
            current = smaller
        }
        return .skip(reason: "image could not be made small enough")
    }

    public static func encode(_ img: CGImage, as type: UTType, quality: Double?) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        var props: [CFString: Any] = [:]
        if let quality { props[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    static func scale(_ img: CGImage, by f: Double) -> CGImage? {
        let w = max(1, Int(Double(img.width) * f)), h = max(1, Int(Double(img.height) * f))
        guard w > 16, h > 16 else { return nil }
        let space = img.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}
