import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A JPEG attachment stored with a chat message. Images are downscaled and
/// orientation-normalized on the way in, so both the transcript and the
/// vision encoder see the same pixels after a relaunch.
nonisolated struct ChatImage: Identifiable, Equatable, Sendable {
    let id: UUID
    let data: Data
    /// Pixel dimensions of the encoded image. Optional so conversations saved
    /// before this metadata was added continue to decode.
    var pixelWidth: Int?
    var pixelHeight: Int?

    init(
        id: UUID = UUID(),
        data: Data,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil
    ) {
        self.id = id
        self.data = data
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    /// The bytes behind an id never change, so comparing them would only read
    /// the files of a whole chat back from disk on every save.
    static func == (lhs: ChatImage, rhs: ChatImage) -> Bool {
        lhs.id == rhs.id && lhs.data.count == rhs.data.count
            && lhs.pixelWidth == rhs.pixelWidth && lhs.pixelHeight == rhs.pixelHeight
    }

    var aspectRatio: CGFloat? {
        guard let pixelWidth, let pixelHeight,
            pixelWidth > 0, pixelHeight > 0
        else { return nil }
        return CGFloat(pixelWidth) / CGFloat(pixelHeight)
    }

    /// Re-encodes image data to an upright, reasonably sized JPEG.
    static func prepare(_ data: Data, maxPixelSize: Int = 1280) -> ChatImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0, thumbnailOptions as CFDictionary)
        else { return nil }

        let output = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }

        CGImageDestinationAddImage(
            destination, image,
            [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }

        return ChatImage(
            data: output as Data,
            pixelWidth: image.width,
            pixelHeight: image.height)
    }

    /// Encodes an already-rendered page or photo. The image is scaled down
    /// before JPEG encoding so a PDF page does not keep a print-resolution
    /// bitmap in memory and in the chat history.
    static func prepare(_ image: CGImage, maxPixelSize: Int = 1280) -> ChatImage? {
        let longest = max(image.width, image.height)
        guard longest > 0 else { return nil }

        let scale = min(1, CGFloat(maxPixelSize) / CGFloat(longest))
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))

        guard
            let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let scaled = context.makeImage() else { return nil }

        let output = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(
            destination, scaled,
            [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return ChatImage(
            data: output as Data,
            pixelWidth: width,
            pixelHeight: height)
    }

    /// Decodes a stored JPEG into a bitmap for OCR. Orientation was already
    /// normalized when the image entered the app, so no transform is needed.
    static func cgImage(from data: Data, maxPixelSize: Int = 2_000) -> CGImage? {
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0, options as CFDictionary)
    }
}
