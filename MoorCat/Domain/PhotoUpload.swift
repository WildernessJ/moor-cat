import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A picked picture before the crop screen: its bytes, its upright size in pixels, and an upright
/// preview small enough to move around on screen.
struct PickedPhoto: Hashable, Sendable, Identifiable {
    static let previewSide = 2048

    let data: Data
    let width: Int
    let height: Int
    let preview: CGImage

    /// Each pick decodes its own preview.
    var id: ObjectIdentifier { ObjectIdentifier(preview) }

    /// Nil when ImageIO can't read `data` as a picture.
    init?(data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let storedWidth = properties[kCGImagePropertyPixelWidth] as? Int,
              let storedHeight = properties[kCGImagePropertyPixelHeight] as? Int,
              storedWidth > 0, storedHeight > 0,
              let preview = upright(source, longSide: Self.previewSide)
        else { return nil }
        // Orientations 5 to 8 turn the picture a quarter, so its upright width is its stored height.
        let turned = (5...8).contains(properties[kCGImagePropertyOrientation] as? Int ?? 1)
        self.data = data
        width = turned ? storedHeight : storedWidth
        height = turned ? storedWidth : storedHeight
        self.preview = preview
    }
}

/// The square of a picture the user keeps, in the upright picture's pixels. Zoom 1 is the largest
/// square, as wide as the picture's short side; zooming in never goes below `PhotoUpload.maxSide`
/// source pixels, so the upload is never scaled up from a smaller crop. Every change keeps the
/// square inside the picture.
struct PhotoCrop: Hashable, Sendable {
    let width: Int
    let height: Int
    private var zoom = 1.0
    /// The square's centre, in pixels from the top left.
    private var centre: CGPoint

    /// The centred square at zoom 1.
    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        centre = CGPoint(x: Double(width) / 2, y: Double(height) / 2)
    }

    private var maxZoom: Double { max(1, Double(min(width, height)) / Double(PhotoUpload.maxSide)) }

    /// In the upright picture's pixels, from the top left.
    var square: CGRect {
        let side = Double(min(width, height)) / zoom
        return CGRect(x: centre.x - side / 2, y: centre.y - side / 2, width: side, height: side)
    }

    /// Moves the picture under the square by `translation`, a fraction of the square's side: a drag
    /// to the right by the whole square shows the square to the left of this one.
    mutating func pan(by translation: CGSize) {
        let side = square.width
        centre.x -= translation.width * side
        centre.y -= translation.height * side
        keepInside()
    }

    /// Scales the picture by `factor` about the square's centre.
    mutating func zoom(by factor: Double) {
        zoom = min(max(zoom * factor, 1), maxZoom)
        keepInside()
    }

    private mutating func keepInside() {
        let half = square.width / 2
        centre.x = min(max(centre.x, half), Double(width) - half)
        centre.y = min(max(centre.y, half), Double(height) - half)
    }
}

/// A picked picture made the way Meerkat 1.8.0 stores one: upright, cropped to the square the user
/// chose, at most 400×400 (never scaled up), JPEG. Meerkat then keeps it as it is, so what the page
/// shows is what the server holds. Doing it here also turns HEIC into JPEG, keeps the upload small,
/// and applies the EXIF orientation, which Meerkat's decoder ignores.
struct PhotoUpload: Hashable, Sendable {
    static let maxSide = 400
    static let thumbnailSide = 48

    /// Square, at most `maxSide` on a side.
    let photo: PhotoJPEG
    /// `thumbnailSide` square, as the contact list shows it until the next refresh brings Meerkat's.
    let thumbnailJPEG: Data

    /// `crop` is made for this picture's upright size. Nil when ImageIO can't read `data` as a picture.
    init?(imageData data: Data, crop: PhotoCrop) {
        // Decode only as many pixels as the crop needs: a 48-megapixel photo never sits in memory whole.
        let square = crop.square
        let scale = min(1, Double(Self.maxSide) / square.width)
        let long = max(crop.width, crop.height)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let upright = upright(source, longSide: Int((Double(long) * scale).rounded(.up)))
        else { return nil }
        let toDecoded = Double(max(upright.width, upright.height)) / Double(long)
        let side = min(Int((square.width * toDecoded).rounded()), upright.width, upright.height)
        let x = min(max(Int((square.minX * toDecoded).rounded()), 0), upright.width - side)
        let y = min(max(Int((square.minY * toDecoded).rounded()), 0), upright.height - side)
        guard let cropped = upright.cropping(to: CGRect(x: x, y: y, width: side, height: side)),
              let photo = jpeg(cropped, width: min(side, Self.maxSide), height: min(side, Self.maxSide)).flatMap({ PhotoJPEG($0) }),
              let thumbnail = jpeg(cropped, width: Self.thumbnailSide, height: Self.thumbnailSide)
        else { return nil }
        self.photo = photo
        thumbnailJPEG = thumbnail
    }
}

extension PhotoJPEG {
    /// Meerkat 2.0 scales a longer image of a note or an activity down to this.
    static let maxItemImageSide = 1600

    /// A picked picture made the way Meerkat 2.0 stores an item's image: whole, upright, at most
    /// `maxItemImageSide` on its longer side (never scaled up). As for `PhotoUpload`, Meerkat's
    /// decoder ignores the EXIF orientation. Nil when ImageIO can't read `picture`.
    init?(itemImage picture: Data) {
        guard let source = CGImageSourceCreateWithData(picture as CFData, nil),
              let upright = upright(source, longSide: Self.maxItemImageSide),
              let data = jpeg(upright, width: upright.width, height: upright.height)
        else { return nil }
        self.init(data)
    }

    /// The picture for the screen, its longer side at most `longSide` pixels (never scaled up).
    func decoded(longSide: Int) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { upright($0, longSide: longSide) }
    }
}

/// `image` drawn at `width`×`height` in sRGB over white, as JPEG at quality 0.9.
private func jpeg(_ image: CGImage, width: Int, height: Int) -> Data? {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return nil }
    let frame = CGRect(x: 0, y: 0, width: width, height: height)
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(frame)
    context.interpolationQuality = .high
    context.draw(image, in: frame)
    let data = NSMutableData()
    guard let scaled = context.makeImage(),
          let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, scaled, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return data as Data
}

/// The picture turned upright, its long side at most `longSide` pixels (never scaled up).
private func upright(_ source: CGImageSource, longSide: Int) -> CGImage? {
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: longSide,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
}
