import CoreImage
import Foundation
import MLX
import MLXLMCommon
import MLXVLM

/// Image-processor settings from `processor_config.json`.
nonisolated struct LFM3VLProcessorConfiguration: Decodable, Sendable {
    struct ImageProcessor: Decodable, Sendable {
        struct Size: Decodable, Sendable {
            let shortestEdge: Int
            let longestEdge: Int

            enum CodingKeys: String, CodingKey {
                case shortestEdge = "shortest_edge"
                case longestEdge = "longest_edge"
            }
        }

        let patchSize: Int
        let temporalPatchSize: Int
        let mergeSize: Int
        let size: Size
        let imageMean: [Float]
        let imageStd: [Float]

        enum CodingKeys: String, CodingKey {
            case patchSize = "patch_size"
            case temporalPatchSize = "temporal_patch_size"
            case mergeSize = "merge_size"
            case size
            case imageMean = "image_mean"
            case imageStd = "image_std"
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.patchSize = try container.decodeIfPresent(Int.self, forKey: .patchSize) ?? 16
            self.temporalPatchSize =
                try container.decodeIfPresent(Int.self, forKey: .temporalPatchSize) ?? 2
            self.mergeSize = try container.decodeIfPresent(Int.self, forKey: .mergeSize) ?? 2
            self.size =
                try container.decodeIfPresent(Size.self, forKey: .size)
                ?? Size(shortestEdge: 56 * 56, longestEdge: 28 * 28 * 1280)
            self.imageMean =
                try container.decodeIfPresent([Float].self, forKey: .imageMean) ?? [0.5, 0.5, 0.5]
            self.imageStd =
                try container.decodeIfPresent([Float].self, forKey: .imageStd) ?? [0.5, 0.5, 0.5]

            guard patchSize > 0, temporalPatchSize > 0, mergeSize > 0,
                size.shortestEdge > 0, size.longestEdge >= size.shortestEdge,
                imageMean.count == 3, imageStd.count == 3
            else {
                throw DecodingError.dataCorruptedError(
                    forKey: .size, in: container,
                    debugDescription: "Invalid LFM3-VL image processor configuration")
            }
        }

        // Explicit memberwise init for the fallback above.
        init(
            patchSize: Int, temporalPatchSize: Int, mergeSize: Int, size: Size,
            imageMean: [Float], imageStd: [Float]
        ) {
            self.patchSize = patchSize
            self.temporalPatchSize = temporalPatchSize
            self.mergeSize = mergeSize
            self.size = size
            self.imageMean = imageMean
            self.imageStd = imageStd
        }
    }

    let imageProcessor: ImageProcessor

    enum CodingKeys: String, CodingKey {
        case imageProcessor = "image_processor"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.imageProcessor = try container.decode(ImageProcessor.self, forKey: .imageProcessor)
    }
}

/// Converts chat messages and images into the tensors `LFM3VLModel` expects.
nonisolated struct LFM3VLProcessor: UserInputProcessor {
    let configuration: LFM3VLProcessorConfiguration
    let tokenizer: any Tokenizer
    /// Taken from the tokenizer's special tokens, which reproduce the checkpoint's
    /// `image_token_id`; a missing token means the prompt template cannot work.
    let imageTokenId: Int

    init(_ configuration: LFM3VLProcessorConfiguration, tokenizer: any Tokenizer) throws {
        self.configuration = configuration
        self.tokenizer = tokenizer
        guard let imageTokenId = tokenizer.convertTokenToId("<|image|>") else {
            throw VLMError.processing("The tokenizer has no <|image|> token")
        }
        self.imageTokenId = imageTokenId
    }

    func prepare(input: UserInput) async throws -> LMInput {
        let messages = LFM3VLMessageGenerator().generate(from: input)
        let tokens = try tokenizer.applyChatTemplate(
            messages: messages,
            tools: input.tools,
            additionalContext: input.additionalContext
        )

        guard !input.images.isEmpty else {
            return LMInput(tokens: MLXArray(tokens))
        }

        let imageProcessor = configuration.imageProcessor
        var patchRows: [MLXArray] = []
        var frames: [THW] = []

        for imageInput in input.images {
            let image = try imageInput.asCIImage()
            let (patches, height, width) = try preprocess(
                image: image, processing: input.processing)
            patchRows.append(patches)
            frames.append(
                THW(
                    1, height / imageProcessor.patchSize,
                    width / imageProcessor.patchSize))
        }

        let expanded = try Self.expandedPrompt(
            tokens,
            imageTokenId: imageTokenId,
            frames: frames,
            mergeSize: imageProcessor.mergeSize)

        // No padding and a single sequence, so the prompt needs no attention
        // mask. Omitting it also lets `ChatSession` append a text-only suffix to
        // the cached image turn instead of rebuilding the whole prompt.
        let prompt = MLXArray(expanded).expandedDimensions(axis: 0)
        return LMInput(
            text: .init(tokens: prompt),
            image: LMInput.ProcessedImage(
                pixels: patchRows.count == 1
                    ? patchRows[0] : concatenated(patchRows, axis: 0),
                frames: frames
            )
        )
    }

    /// Replaces each `<|image|>` marker with the number of image tokens its
    /// frame occupies, leaving every other token untouched.
    static func expandedPrompt(
        _ tokens: [Int],
        imageTokenId: Int,
        frames: [THW],
        mergeSize: Int
    ) throws -> [Int] {
        let placeholderCount = tokens.count { $0 == imageTokenId }
        guard placeholderCount == frames.count else {
            throw VLMError.processing(
                "The prompt has \(placeholderCount) image placeholders for \(frames.count) images"
            )
        }

        let mergeTokens = mergeSize * mergeSize
        var expanded: [Int] = []
        expanded.reserveCapacity(tokens.count)
        var imageIndex = 0
        for token in tokens {
            guard token == imageTokenId, imageIndex < frames.count else {
                expanded.append(token)
                continue
            }
            let frame = frames[imageIndex]
            guard frame.t == 1, frame.product > 0, frame.product % mergeTokens == 0 else {
                throw VLMError.processing(
                    "The image grid \(frame.h)x\(frame.w) is not divisible by \(mergeSize)x\(mergeSize)"
                )
            }
            expanded.append(contentsOf: repeatElement(token, count: frame.product / mergeTokens))
            imageIndex += 1
        }
        return expanded
    }

    // MARK: - Image processing

    private func preprocess(
        image: CIImage,
        processing: UserInput.Processing
    ) throws -> (pixels: MLXArray, height: Int, width: Int) {
        let imageProcessor = configuration.imageProcessor
        let resized = MediaProcessing.apply(image, processing: processing).toSRGB()

        let sourceHeight = Int(resized.extent.height.rounded())
        let sourceWidth = Int(resized.extent.width.rounded())
        guard sourceHeight > 0, sourceWidth > 0 else {
            throw VLMError.imageProcessingFailure("The image has no pixels")
        }

        let minPixels = processing.minPixels ?? imageProcessor.size.shortestEdge
        let maxPixels = processing.maxPixels ?? imageProcessor.size.longestEdge
        guard minPixels > 0, maxPixels >= minPixels else {
            throw VLMError.imageProcessingFailure(
                "Invalid pixel budget: min \(minPixels), max \(maxPixels)")
        }

        let (height, width) = try Self.smartResize(
            height: sourceHeight,
            width: sourceWidth,
            factor: imageProcessor.patchSize * imageProcessor.mergeSize,
            minPixels: minPixels,
            maxPixels: maxPixels
        )

        let mean = imageProcessor.imageMean
        let std = imageProcessor.imageStd
        let normalized = resized
            .resampled(to: CGSize(width: width, height: height), method: .bicubic)
            .normalized(
                mean: (CGFloat(mean[0]), CGFloat(mean[1]), CGFloat(mean[2])),
                std: (CGFloat(std[0]), CGFloat(std[1]), CGFloat(std[2]))
            )

        let array = MediaProcessing.asMLXArray(normalized)
        let patches = Self.patchify(
            array[0],
            height: height,
            width: width,
            patchSize: imageProcessor.patchSize,
            temporalPatchSize: imageProcessor.temporalPatchSize,
            mergeSize: imageProcessor.mergeSize
        )
        return (patches, height, width)
    }

    /// Resizes so both sides are multiples of `factor` and the pixel count is
    /// inside `[minPixels, maxPixels]`, keeping the aspect ratio.
    static func smartResize(
        height: Int, width: Int, factor: Int, minPixels: Int, maxPixels: Int
    ) throws -> (Int, Int) {
        guard height > 0, width > 0 else {
            throw VLMError.imageProcessingFailure("The image has no pixels")
        }
        let ratio = Double(max(height, width)) / Double(min(height, width))
        guard ratio <= 200 else {
            throw VLMError.imageProcessingFailure(
                "The image aspect ratio \(ratio) is larger than 200")
        }

        var resizedHeight =
            Int((Double(height) / Double(factor)).rounded(.toNearestOrEven)) * factor
        var resizedWidth =
            Int((Double(width) / Double(factor)).rounded(.toNearestOrEven)) * factor

        if resizedHeight * resizedWidth > maxPixels {
            let beta = sqrt(Double(height * width) / Double(maxPixels))
            resizedHeight = max(
                factor, Int(floor(Double(height) / beta / Double(factor))) * factor)
            resizedWidth = max(
                factor, Int(floor(Double(width) / beta / Double(factor))) * factor)
        } else if resizedHeight * resizedWidth < minPixels {
            let beta = sqrt(Double(minPixels) / Double(height * width))
            resizedHeight = max(
                factor, Int(ceil(Double(height) * beta / Double(factor))) * factor)
            resizedWidth = max(
                factor, Int(ceil(Double(width) * beta / Double(factor))) * factor)
        }

        guard resizedHeight > 0, resizedWidth > 0,
            resizedHeight % factor == 0, resizedWidth % factor == 0
        else {
            throw VLMError.imageProcessingFailure(
                "Could not resize the image to a \(factor)-pixel grid")
        }
        return (resizedHeight, resizedWidth)
    }

    /// Flattens the image into merge-block-major patch vectors of
    /// `channels * temporalPatchSize * patchSize ** 2`.
    static func patchify(
        _ image: MLXArray,
        height: Int,
        width: Int,
        patchSize: Int,
        temporalPatchSize: Int,
        mergeSize: Int
    ) -> MLXArray {
        let channels = image.dim(0)
        let gridHeight = height / patchSize
        let gridWidth = width / patchSize
        let blocksHeight = gridHeight / mergeSize
        let blocksWidth = gridWidth / mergeSize

        var patches = image
            .transposed(1, 2, 0)
            .reshaped(
                blocksHeight, mergeSize, patchSize,
                blocksWidth, mergeSize, patchSize, channels)
            .transposed(0, 3, 1, 4, 6, 2, 5)
            .expandedDimensions(axis: 5)

        patches = broadcast(
            patches,
            to: [
                blocksHeight, blocksWidth, mergeSize, mergeSize, channels,
                temporalPatchSize, patchSize, patchSize,
            ])

        return patches.reshaped(
            gridHeight * gridWidth, channels * temporalPatchSize * patchSize * patchSize)
    }
}

/// Emits image placeholders in the form the LFM3-VL chat template expects.
///
/// A plain string is used instead of structured content parts so the template
/// pass-through is independent of the Jinja engine's content-array support.
nonisolated struct LFM3VLMessageGenerator: MessageGenerator {
    func generate(message: Chat.Message) -> Message {
        guard !message.images.isEmpty else {
            return DefaultMessageGenerator().generate(message: message)
        }

        let placeholders = String(
            repeating: "<|vision_start|><|image|><|vision_end|>",
            count: message.images.count)
        // Keep the default generator's reasoning and tool metadata; only the
        // content differs, because images travel as text placeholders.
        var dictionary = DefaultMessageGenerator().generate(message: message)
        dictionary["content"] = placeholders + message.content
        return dictionary
    }
}
