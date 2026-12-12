import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A picked picture made the way Meerkat 1.8.0 stores one: upright, centre-cropped to a square,
/// at most 400×400 (never scaled up), JPEG. Meerkat then keeps it as it is, so what the page shows
/// is what the server holds. Doing it here also turns HEIC into JPEG, keeps the upload small, and
/// applies the EXIF orientation, which Meerkat's decoder ignores.
struct PhotoUpload: Hashable, Sendable {
    static let maxSide = 400
    static let thumbnailSide = 48

    /// Square, at most `maxSide` on a side.
    let photo: PhotoJPEG
    /// `thumbnailSide` square, as the contact list shows it until the next refresh brings Meerkat's.
    let thumbnailJPEG: Data

    /// Nil when ImageIO can't read `data` as a picture.
    init?(imageData data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else { return nil }
        // Decode only as many pixels as the crop needs: a 48-megapixel photo never sits in memory whole.
        let short = min(width, height)
        let long = max(width, height)
        let decodedLong = short > Self.maxSide ? (long * Self.maxSide + short - 1) / short : long
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: decodedLong,
        ]
        guard let upright = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let side = min(upright.width, upright.height)
        let square = CGRect(x: (upright.width - side) / 2, y: (upright.height - side) / 2, width: side, height: side)
        guard let cropped = upright.cropping(to: square),
              let photo = Self.jpeg(cropped, side: min(side, Self.maxSide)).flatMap(PhotoJPEG.init),
              let thumbnail = Self.jpeg(cropped, side: Self.thumbnailSide)
        else { return nil }
        self.photo = photo
        thumbnailJPEG = thumbnail
    }

    /// `image` drawn into a `side` square in sRGB over white, as JPEG at quality 0.9.
    private static func jpeg(_ image: CGImage, side: Int) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let frame = CGRect(x: 0, y: 0, width: side, height: side)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(frame)
        context.interpolationQuality = .high
        context.draw(image, in: frame)
        let data = NSMutableData()
        guard let scaled = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, scaled,
                                   [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
