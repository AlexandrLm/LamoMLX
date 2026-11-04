import Foundation
import MLXLMCommon

/// Configuration for `model_type: "lfm3_vl"` checkpoints.
///
/// The text backbone is described by the same ``LFM3Configuration`` the text-only
/// LFM3 models use; the wrapper adds the vision tower, the projector and the
/// placeholder token ids.
nonisolated struct LFM3VLConfiguration: Decodable, Sendable {
    struct VisionConfiguration: Decodable, Sendable {
        struct RopeParameters: Decodable, Sendable {
            let ropeType: String
            let ropeTheta: Float

            enum CodingKeys: String, CodingKey {
                case ropeType = "rope_type"
                case ropeTheta = "rope_theta"
            }

            init(ropeType: String, ropeTheta: Float) {
                self.ropeType = ropeType
                self.ropeTheta = ropeTheta
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                self.ropeType =
                    try container.decodeIfPresent(String.self, forKey: .ropeType) ?? "axial"
                self.ropeTheta =
                    try container.decodeIfPresent(Float.self, forKey: .ropeTheta) ?? 1_000_000
            }
        }

        let hiddenSize: Int
        let intermediateSize: Int
        let numHiddenLayers: Int
        let numAttentionHeads: Int
        let numKeyValueHeads: Int
        let layerTypes: [String]
        let patchSize: Int
        let temporalPatchSize: Int
        let inChannels: Int
        let spatialMergeSize: Int
        let convKernelSize: Int
        let normEps: Float
        let ropeParameters: RopeParameters

        enum CodingKeys: String, CodingKey {
            case hiddenSize = "hidden_size"
            case intermediateSize = "intermediate_size"
            case numHiddenLayers = "num_hidden_layers"
            case numAttentionHeads = "num_attention_heads"
            case numKeyValueHeads = "num_key_value_heads"
            case layerTypes = "layer_types"
            case patchSize = "patch_size"
            case temporalPatchSize = "temporal_patch_size"
            case inChannels = "in_channels"
            case spatialMergeSize = "spatial_merge_size"
            case convKernelSize = "conv_kernel_size"
            case normEps = "norm_eps"
            case ropeParameters = "rope_parameters"
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.hiddenSize = try container.decode(Int.self, forKey: .hiddenSize)
            self.intermediateSize = try container.decode(Int.self, forKey: .intermediateSize)
            self.numHiddenLayers = try container.decode(Int.self, forKey: .numHiddenLayers)
            self.numAttentionHeads = try container.decode(Int.self, forKey: .numAttentionHeads)
            self.numKeyValueHeads = try container.decode(Int.self, forKey: .numKeyValueHeads)
            self.patchSize = try container.decodeIfPresent(Int.self, forKey: .patchSize) ?? 16
            self.temporalPatchSize =
                try container.decodeIfPresent(Int.self, forKey: .temporalPatchSize) ?? 2
            self.inChannels = try container.decodeIfPresent(Int.self, forKey: .inChannels) ?? 3
            self.spatialMergeSize =
                try container.decodeIfPresent(Int.self, forKey: .spatialMergeSize) ?? 2
            self.convKernelSize =
                try container.decodeIfPresent(Int.self, forKey: .convKernelSize) ?? 3
            self.normEps = try container.decodeIfPresent(Float.self, forKey: .normEps) ?? 1e-5
            self.ropeParameters =
                try container.decodeIfPresent(RopeParameters.self, forKey: .ropeParameters)
                ?? .init(ropeType: "axial", ropeTheta: 1_000_000)

            let hiddenLayers = self.numHiddenLayers
            self.layerTypes =
                try container.decodeIfPresent([String].self, forKey: .layerTypes)
                ?? (0 ..< hiddenLayers).map { index in
                    index < 2 || index % 2 == 0 ? "conv" : "full_attention"
                }

            for (key, value) in [
                (CodingKeys.hiddenSize, hiddenSize), (.intermediateSize, intermediateSize),
                (.numHiddenLayers, hiddenLayers), (.numAttentionHeads, numAttentionHeads),
                (.numKeyValueHeads, numKeyValueHeads), (.patchSize, patchSize),
                (.temporalPatchSize, temporalPatchSize), (.inChannels, inChannels),
                (.spatialMergeSize, spatialMergeSize), (.convKernelSize, convKernelSize),
            ] where value <= 0 {
                throw DecodingError.dataCorruptedError(
                    forKey: key, in: container,
                    debugDescription: "\(key.stringValue) must be positive")
            }
            guard numAttentionHeads % numKeyValueHeads == 0 else {
                throw DecodingError.dataCorruptedError(
                    forKey: .numKeyValueHeads, in: container,
                    debugDescription: "num_attention_heads must be divisible by num_key_value_heads")
            }
            guard layerTypes.count == hiddenLayers else {
                throw DecodingError.dataCorruptedError(
                    forKey: .layerTypes, in: container,
                    debugDescription:
                        "layer_types has \(layerTypes.count) entries but num_hidden_layers is \(hiddenLayers)"
                )
            }
            guard layerTypes.allSatisfy({ $0 == "conv" || $0 == "full_attention" }) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .layerTypes, in: container,
                    debugDescription: "vision layer_types entries must be 'conv' or 'full_attention'"
                )
            }
            guard ropeParameters.ropeType == "axial", ropeParameters.ropeTheta > 0 else {
                throw DecodingError.dataCorruptedError(
                    forKey: .ropeParameters, in: container,
                    debugDescription: "LFM3-VL vision towers support axial RoPE with a positive theta"
                )
            }
            guard hiddenSize % numAttentionHeads == 0 else {
                throw DecodingError.dataCorruptedError(
                    forKey: .hiddenSize, in: container,
                    debugDescription: "hidden_size must be a multiple of num_attention_heads")
            }
        }

        var headDim: Int { hiddenSize / numAttentionHeads }
    }

    let visionConfig: VisionConfiguration
    let textConfig: LFM3Configuration
    let imageTokenId: Int
    let projectorHiddenAct: String
    let projectorHiddenSize: Int
    let projectorBias: Bool
    let projectorLayerNormEps: Float
    let downsampleFactor: Int

    enum CodingKeys: String, CodingKey {
        case visionConfig = "vision_config"
        case textConfig = "text_config"
        case imageTokenId = "image_token_id"
        case projectorHiddenAct = "projector_hidden_act"
        case projectorHiddenSize = "projector_hidden_size"
        case projectorBias = "projector_bias"
        case projectorLayerNormEps = "projector_layer_norm_eps"
        case downsampleFactor = "downsample_factor"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.visionConfig = try container.decode(VisionConfiguration.self, forKey: .visionConfig)
        self.textConfig = try container.decode(LFM3Configuration.self, forKey: .textConfig)
        self.imageTokenId = try container.decode(Int.self, forKey: .imageTokenId)
        self.projectorHiddenAct =
            try container.decodeIfPresent(String.self, forKey: .projectorHiddenAct) ?? "gelu"
        self.projectorHiddenSize =
            try container.decodeIfPresent(Int.self, forKey: .projectorHiddenSize) ?? 4096
        self.projectorBias =
            try container.decodeIfPresent(Bool.self, forKey: .projectorBias) ?? true
        self.projectorLayerNormEps =
            try container.decodeIfPresent(Float.self, forKey: .projectorLayerNormEps) ?? 1e-6
        self.downsampleFactor =
            try container.decodeIfPresent(Int.self, forKey: .downsampleFactor)
            ?? visionConfig.spatialMergeSize

        guard downsampleFactor == visionConfig.spatialMergeSize else {
            throw DecodingError.dataCorruptedError(
                forKey: .downsampleFactor, in: container,
                debugDescription:
                    "downsample_factor must match vision_config.spatial_merge_size")
        }
        guard downsampleFactor > 0 else {
            throw DecodingError.dataCorruptedError(
                forKey: .downsampleFactor, in: container,
                debugDescription: "downsample_factor must be positive")
        }
        guard projectorHiddenAct == "gelu" else {
            throw DecodingError.dataCorruptedError(
                forKey: .projectorHiddenAct, in: container,
                debugDescription: "Unsupported projector activation '\(projectorHiddenAct)'")
        }
        guard (0 ..< textConfig.vocabularySize).contains(imageTokenId) else {
            throw DecodingError.dataCorruptedError(
                forKey: .imageTokenId, in: container,
                debugDescription: "image_token_id must lie inside the vocabulary")
        }
    }
}
