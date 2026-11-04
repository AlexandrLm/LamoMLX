import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A JPEG attachment stored with a chat message. Images are downscaled and
/// orientation-normalized on the way in, so both the transcript and the
/// vision encoder see the same pixels after a relaunch.
nonisolated struct ChatImage: Identifiable, Equatable, Sendable {
    let id: UUID
    let data: Data

    init(id: UUID = UUID(), data: Data) {
        self.id = id
        self.data = data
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

        return ChatImage(data: output as Data)
    }
}
