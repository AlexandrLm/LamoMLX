import Foundation
import Testing

@testable import LamoMLX

struct ModelCatalogTests {
    @Test func catalogHasTwoFamiliesWithSixQuantizationsEach() {
        #expect(ModelCatalog.families.map(\.title) == ["LFM3-1.7B", "LFM3-VL-2B"])
        #expect(ModelCatalog.families.allSatisfy { $0.variants.count == 6 })
        #expect(ModelCatalog.families.filter(\.supportsImages).count == 1)
        #expect(ModelCatalog.variants.count == 12)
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
                    "https://huggingface.co/LiquidAI/LFM3-VL-2B"
                ])

        for variant in ModelCatalog.variants {
            #expect(variant.hfURL.absoluteString == "https://huggingface.co/\(variant.id)")
        }
    }

    @Test func visionCheckpointsRequireTheImageProcessor() {
        let vision = ModelCatalog.families.first { $0.supportsImages }
        #expect(vision?.variants.allSatisfy { $0.extraRequiredFiles.contains("processor_config.json") } == true)

        #expect(ModelVariant.visionOptiQ4Bit.extraRequiredFiles.contains("optiq_vision.safetensors"))
        #expect(!ModelVariant.visionFourBit.extraRequiredFiles.contains("optiq_vision.safetensors"))
        #expect(ModelVariant.sixBit.extraRequiredFiles.isEmpty)
        #expect(ModelVariant.textBF16.extraRequiredFiles.isEmpty)
    }

    @Test func defaultVariantIsTheTextFourBitCheckpoint() {
        #expect(ModelCatalog.defaultVariant.id == "LiquidAI/LFM3-1.7B-MLX-4bit")
        #expect(ModelCatalog.family(for: ModelCatalog.defaultVariant)?.supportsImages == false)
    }
}
