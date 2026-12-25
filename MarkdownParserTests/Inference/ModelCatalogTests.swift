import Foundation
import Testing

@testable import LamoMLX

struct ModelCatalogTests {
    @Test func catalogCoversAllSupportedFamilies() {
        #expect(
            ModelCatalog.families.map(\.title) == [
                "LFM3-1.7B", "LFM3-VL-2B", "Qwen3.5-4B", "Qwen3.5-2B",
                "MiniCPM5-1B", "MiniCPM5-2B", "Spark-X2.6-4B", "Spark-X2.6-1.7B",
                "Nanbeige4.3-3B",
            ])
        #expect(ModelCatalog.families.prefix(2).allSatisfy { $0.variants.count == 6 })
        #expect(ModelCatalog.families.filter(\.supportsImages).count == 3)
        #expect(ModelCatalog.variants.count == 32)
    }

    /// Lists show the size of a model apart from its name.
    @Test func everyTitleSplitsIntoNameAndSize() throws {
        for family in ModelCatalog.families {
            let size = try #require(family.nameParts.size, "\(family.title)")
            #expect("\(family.nameParts.name)-\(size)" == family.title)
        }
        #expect(ModelCatalog.families.map(\.nameParts.size).contains("1.7B"))
    }

    @Test func variantsBelongToTheirFamily() {
        for family in ModelCatalog.families {
            for variant in family.variants {
                #expect(variant.familyID == family.id)
                #expect(variant.supportsImages == family.supportsImages)
            }
        }
    }

    @Test func repositoryIdentifiersAreUnique() {
        let ids = ModelCatalog.variants.map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    @Test func precisionsCoverThePublishedCheckpoints() throws {
        let text = ["4-bit", "OptiQ 4-bit", "5-bit", "6-bit", "8-bit", "BF16"]
        let vision = ["OptiQ 4-bit", "4-bit", "5-bit", "6-bit", "8-bit", "BF16"]

        let textFamily = try #require(ModelCatalog.families.first)
        let visionFamily = try #require(ModelCatalog.families.dropFirst().first)
        #expect(textFamily.variants.map(\.shortTitle) == text)
        #expect(visionFamily.variants.map(\.shortTitle) == vision)
    }

    @Test func everyVariantLinksBackToHuggingFace() {
        #expect(
            ModelCatalog.families.map(\.hfURL.absoluteString)
                == [
                    "https://huggingface.co/LiquidAI/LFM3-1.7B",
                    "https://huggingface.co/LiquidAI/LFM3-VL-2B",
                    "https://huggingface.co/Qwen/Qwen3.5-4B",
                    "https://huggingface.co/Qwen/Qwen3.5-2B",
                    "https://huggingface.co/openbmb/MiniCPM5-1B",
                    "https://huggingface.co/openbmb/MiniCPM5-2B",
                    "https://huggingface.co/XHToken/Spark-X2.6-4B",
                    "https://huggingface.co/XHToken/Spark-X2.6-1.7B",
                    "https://huggingface.co/Nanbeige/Nanbeige4.3-3B",
                ])

        for variant in ModelCatalog.variants {
            #expect(variant.hfURL.absoluteString == "https://huggingface.co/\(variant.id)")
        }
    }

    @Test func visionCheckpointsRequireTheImageProcessor() {
        let lfmVision = ModelVariant.visionOptiQ4Bit
        #expect(lfmVision.extraRequiredFiles.contains("processor_config.json"))
        #expect(ModelVariant.visionOptiQ4Bit.extraRequiredFiles.contains("optiq_vision.safetensors"))
        #expect(!ModelVariant.visionFourBit.extraRequiredFiles.contains("optiq_vision.safetensors"))
        #expect(ModelVariant.sixBit.extraRequiredFiles.isEmpty)
        #expect(ModelVariant.textBF16.extraRequiredFiles.isEmpty)

        let qwenVision = ModelCatalog.variants.filter {
            $0.familyID == ModelFamily.qwen35FourBID || $0.familyID == ModelFamily.qwen35TwoBID
        }
        #expect(!qwenVision.isEmpty)
        #expect(qwenVision.allSatisfy { $0.supportsImages })
        #expect(
            qwenVision.allSatisfy {
                $0.extraRequiredFiles.contains("processor_config.json")
                    && $0.extraRequiredFiles.contains("preprocessor_config.json")
            })
    }

    @Test func newFamiliesMatchTheirCheckpoints() throws {
        let qwen4B = try #require(ModelCatalog.family(for: ModelVariant.qwen35FourB4Bit))
        #expect(qwen4B.variants.map(\.id) == [
            "mlx-community/Qwen3.5-4B-4bit",
            "mlx-community/Qwen3.5-4B-6bit",
            "mlx-community/Qwen3.5-4B-8bit",
        ])
        #expect(qwen4B.capability == String(localized: "Текст и изображения"))

        let qwen2B = try #require(ModelCatalog.family(for: ModelVariant.qwen35TwoB4Bit))
        #expect(qwen2B.variants.map(\.id) == [
            "mlx-community/Qwen3.5-2B-4bit",
            "mlx-community/Qwen3.5-2B-6bit",
            "mlx-community/Qwen3.5-2B-8bit",
        ])

        let mini1B = try #require(ModelCatalog.family(for: ModelVariant.miniCPM5OneB4Bit))
        #expect(mini1B.variants.map(\.id) == [
            "openbmb/MiniCPM5-1B-MLX", "mlx-community/MiniCPM5-1B-8bit",
        ])
        let mini2B = try #require(ModelCatalog.family(for: ModelVariant.miniCPM5TwoB4Bit))
        #expect(mini2B.variants.map(\.id) == [
            "openbmb/MiniCPM5-2B-MLX", "mlx-community/MiniCPM5-2B-8bit",
        ])
        #expect(mini1B.context == "131K")
        #expect(mini2B.context == "131K")

        let spark4B = try #require(ModelCatalog.family(for: ModelVariant.sparkFourB4Bit))
        #expect(spark4B.variants.map(\.id) == [
            "mlx-community/Spark-X2.6-4B-OptiQ-4bit",
            "abenzerps/Spark-X2.6-4B-MLX-4bit",
            "abenzerps/Spark-X2.6-4B-MLX-6bit",
            "abenzerps/Spark-X2.6-4B-MLX-8bit",
        ])
        let spark1_7B = try #require(ModelCatalog.family(for: ModelVariant.sparkOnePointSevenB4Bit))
        #expect(spark1_7B.variants.map(\.id) == [
            "Oscilla/Spark-X2.6-1.7B-4bit-mlx",
            "alexLam03/Spark-X2.6-1.7B-6bit-mlx",
            "alexLam03/Spark-X2.6-1.7B-8bit-mlx",
        ])
        #expect(ModelVariant.sparkOnePointSevenB6Bit.bits == 6)
        #expect(ModelVariant.sparkOnePointSevenB8Bit.bits == 8)
        #expect(spark4B.context == "1M")
        #expect(spark1_7B.context == "1M")

        let nanbeige = try #require(ModelCatalog.family(for: ModelVariant.nanbeigeThreeB4Bit))
        #expect(nanbeige.variants.map(\.id) == [
            "barozp/Nanbeige4.3-3B-MLX-4bit",
            "Kagandi/Nanbeige4.3-3B-oQ6",
            "barozp/Nanbeige4.3-3B-MLX-8bit",
        ])
        #expect(nanbeige.context == "512K")
        #expect(nanbeige.author == "Nanbeige")
        #expect(nanbeige.parameters == "3B")
        #expect(ModelVariant.nanbeigeThreeB4Bit.isRecommended)
        #expect(ModelVariant.nanbeigeThreeB6Bit.bits == 6)
        #expect(ModelVariant.nanbeigeThreeB8Bit.bits == 8)
        #expect(
            nanbeige.variants.allSatisfy {
                $0.geometry == .nanbeigeThreeB && $0.maxContextTokens == 524_288
            })
    }

    @Test func contextPresetsRespectTheTrainedWindow() {
        let huge = 1 << 40
        #expect(GenerationSettings.contextOptions.first == 2_048)
        #expect(ModelVariant.qwen35FourB4Bit.contextOptions.contains(262_144))
        #expect(!ModelVariant.miniCPM5OneB4Bit.contextOptions.contains(262_144))
        #expect(ModelVariant.miniCPM5OneB4Bit.contextOptions.last == 131_072)
        #expect(ModelVariant.sparkFourB4Bit.contextOptions.contains(262_144))
        #expect(ModelVariant.nanbeigeThreeB4Bit.contextOptions.contains(524_288))
        #expect(!ModelVariant.nanbeigeThreeB4Bit.contextOptions.contains(1_048_576))
        #expect(ModelVariant.nanbeigeThreeB4Bit.contextOptions.last == 524_288)
        #expect(
            ModelVariant.miniCPM5TwoB4Bit.clampedContextTokens(
                262_144, physicalMemory: huge) == 131_072)
        #expect(
            ModelVariant.qwen35TwoB4Bit.clampedContextTokens(
                262_144, physicalMemory: huge) == 262_144)
        #expect(ModelVariant.sparkFourB4Bit.contextOptions.last == 1_048_576)
        #expect(
            ModelVariant.sparkFourB4Bit.clampedContextTokens(
                1_048_576, physicalMemory: huge) == 1_048_576)
    }

    @Test func lfmVisionUsesThe128KWindow() {
        let vision = ModelCatalog.variants.filter {
            $0.familyID == ModelFamily.visionID
        }
        #expect(vision.count == 6)
        #expect(
            vision.allSatisfy {
                $0.maxContextTokens == 131_072 && $0.contextOptions.last == 131_072
            })
        #expect(ModelVariant.fourBit.maxContextTokens == 262_144)
    }

    /// The library identifies a family by its publisher's avatar, so every
    /// family must resolve a publisher without hand-written artwork.
    @Test func everyFamilyHasAPublisherFromItsModelCard() {
        for family in ModelCatalog.families {
            #expect(!family.author.isEmpty)
            #expect(family.author == ModelFamily.owner(of: family.hfURL))
        }
    }

    @Test func publisherIsTheFirstPathComponentOfTheModelURL() throws {
        let url = try #require(URL(string: "https://huggingface.co/Qwen/Qwen3-4B"))
        #expect(ModelFamily.owner(of: url) == "Qwen")

        let orgOnly = try #require(URL(string: "https://huggingface.co/Qwen"))
        #expect(ModelFamily.owner(of: orgOnly) == nil)
    }

    @Test func explicitPublisherOverridesTheModelURL() throws {
        let url = try #require(URL(string: "https://huggingface.co/mlx-community/Some-Model-4bit"))
        let family = ModelFamily(
            id: "test",
            title: "Test",
            author: "google",
            tagline: "",
            summary: "",
            highlights: [],
            caveat: nil,
            facts: [],
            parameters: "1B",
            context: "8K",
            capability: "Text",
            hfURL: url,
            variants: []
        )
        #expect(family.author == "google")
    }

    @Test func avatarHueIsStableAndCaseInsensitive() {
        #expect(HFAvatarBadge.hue(for: "LiquidAI") == HFAvatarBadge.hue(for: "liquidai"))
        #expect((0..<1).contains(HFAvatarBadge.hue(for: "google")))
    }

    @Test func defaultVariantIsTheTextFourBitCheckpoint() {
        #expect(ModelCatalog.defaultVariant.id == "LiquidAI/LFM3-1.7B-MLX-4bit")
        #expect(ModelCatalog.family(for: ModelCatalog.defaultVariant)?.supportsImages == false)
    }

    @Test func devicesWithMoreMemoryAreOfferedTheMoreAccurateModel() {
        // An iPhone with 8 GB reports about 7.4.
        #expect(ModelCatalog.suggestedVariant(physicalMemory: 7_900_000_000).id == ModelVariant.sixBit.id)
        #expect(ModelCatalog.suggestedVariant(physicalMemory: 6 << 30).id == ModelVariant.fourBit.id)
        #expect(ModelVariant.sixBit.fitsInMemory(
            contextTokens: ModelCatalog.defaultContextTokens, physicalMemory: 7_900_000_000))
    }
}
