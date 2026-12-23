import CoreGraphics
import Foundation
import ImageIO
import Testing

@testable import LamoMLX

struct ChatImageTests {
    @Test func catalogContainsTheVisionCheckpoint() {
        let variant = ModelCatalog.variants.first { $0.supportsImages }
        #expect(variant?.id == "mlx-community/LFM3-VL-2B-OptiQ-4bit")
    }

    @Test func preparedImageIsDownscaled() throws {
        let source = try makePNG(width: 800, height: 400)
        let prepared = try #require(ChatImage.prepare(source, maxPixelSize: 128))

        let imageSource = try #require(
            CGImageSourceCreateWithData(prepared.data as CFData, nil))
        let properties = try #require(
            CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil)
                as? [CFString: Any])
        let width = try #require(properties[kCGImagePropertyPixelWidth] as? Int)
        let height = try #require(properties[kCGImagePropertyPixelHeight] as? Int)

        #expect(width == 128)
        #expect(height == 64)
        #expect(prepared.pixelWidth == 128)
        #expect(prepared.pixelHeight == 64)
        #expect(prepared.aspectRatio == 2)
    }

    @Test func olderImagesDecodeWithoutPixelSize() throws {
        let json = #"{"id":"00000000-0000-0000-0000-000000000000","data":"AQID"}"#
        let image = try JSONDecoder().decode(ChatImage.self, from: Data(json.utf8))

        #expect(image.pixelWidth == nil)
        #expect(image.pixelHeight == nil)
        #expect(image.aspectRatio == nil)
    }

    @Test func oldMessagesDecodeWithoutImages() throws {
        let data = try #require(
            #"{"role":"user","text":"Привет","reasoning":""}"#.data(using: .utf8))
        let message = try JSONDecoder().decode(StoredChatMessage.self, from: data)

        #expect(message.images == nil)
    }

    @Test func imagesRoundTripThroughHistory() throws {
        let message = StoredChatMessage(
            role: "user", text: "Смотри", reasoning: "", images: [Data([1, 2, 3])])
        let data = try JSONEncoder().encode(message)
        let decoded = try JSONDecoder().decode(StoredChatMessage.self, from: data)

        #expect(decoded == message)
    }

    @MainActor
    @Test func imageOnlyTurnsReachTheEngine() throws {
        let image = ChatImage(data: Data([1, 2, 3]))
        let turns = ChatModel.conversationTurns(from: [
            ChatMessage(role: .user, text: "", attachments: [.image(image)])
        ])

        #expect(turns.count == 1)
        let turn = try #require(turns.first)
        #expect(turn.text.isEmpty)
        #expect(turn.images == [image.data])
    }

    /// A text checkpoint attaches a photo asynchronously through OCR, so the
    /// composer keeps no pixels at all. Only the vision checkpoint stores the
    /// prepared image synchronously.
    @MainActor
    @Test func visionVariantKeepsImagePixels() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LamoMLXImageTests-\(UUID().uuidString)", isDirectory: true)
        let model = ChatModel(
            engine: PreviewInferenceEngine(),
            historyStore: ChatHistoryStore(directory: directory),
            defaults: .scratch())
        let png = try makePNG(width: 64, height: 64)

        model.variant = .visionOptiQ4Bit
        model.attachImage(png)

        #expect(model.pendingAttachments.count == 1)
        let attachment = try #require(model.pendingAttachments.first)
        #expect(attachment.kind == .image)
        #expect(attachment.images.count == 1)

        model.removePendingAttachment(attachment.id)
        #expect(model.pendingAttachments.isEmpty)
    }

    private func makePNG(width: Int, height: Int) throws -> Data {
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let image = try #require(context.makeImage())
        let output = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }
}
