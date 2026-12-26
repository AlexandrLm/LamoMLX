import Foundation

nonisolated extension ModelVariant {
    // MARK: Built into the system

    static let system = ModelVariant(
        id: "apple.system-language-model",
        familyID: ModelFamily.appleID,
        bits: 0,
        title: "Apple",
        shortTitle: String(localized: "Встроенная"),
        note: String(localized: "Ничего скачивать не нужно"),
        weightsBytes: 0,
        supportsImages: true,
        geometry: .none
    )

    // MARK: LFM3-1.7B

    static let fourBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-4bit",
        familyID: ModelFamily.textID,
        bits: 4,
        title: "LFM3-1.7B · 4-bit",
        shortTitle: "4-bit",
        note: String(localized: "Базовый вариант"),
        weightsBytes: 973_083_386,
        isRecommended: true,
        revision: "91f34088d6946482cbcae11b85d4657093618c34"
    )

    static let optiQ4Bit = ModelVariant(
        id: "mlx-community/LFM3-1.7B-OptiQ-4bit",
        familyID: ModelFamily.textID,
        bits: 4,
        title: "LFM3-1.7B · OptiQ 4-bit",
        shortTitle: "OptiQ 4-bit",
        note: String(localized: "Смешанная точность"),
        weightsBytes: 1_341_304_990,
        isOptiQ: true,
        revision: "82d0e45972a9343db2ab5534b257b2d6fb3edd46"
    )

    static let fiveBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-5bit",
        familyID: ModelFamily.textID,
        bits: 5,
        title: "LFM3-1.7B · 5-bit",
        shortTitle: "5-bit",
        note: String(localized: "Точнее 4-bit"),
        weightsBytes: 1_189_135_385,
        revision: "abaec11c2cb1054185008b34e0448be626bb0b99"
    )

    static let sixBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-6bit",
        familyID: ModelFamily.textID,
        bits: 6,
        title: "LFM3-1.7B · 6-bit",
        shortTitle: "6-bit",
        note: String(localized: "Выше точность"),
        weightsBytes: 1_405_187_179,
        revision: "7e92df02a197ab86eca60819c432994a16347b2b"
    )

    static let eightBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-8bit",
        familyID: ModelFamily.textID,
        bits: 8,
        title: "LFM3-1.7B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        weightsBytes: 1_837_290_805,
        revision: "4d6d94c9c2c2f249f1f740f4f08e071b0dbfe099"
    )

    static let textBF16 = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-bf16",
        familyID: ModelFamily.textID,
        bits: 16,
        title: "LFM3-1.7B · BF16",
        shortTitle: "BF16",
        note: String(localized: "Референс, много памяти"),
        weightsBytes: 3_457_639_585,
        revision: "52041852d5b5c59bfe120c075d2744ab97959d91"
    )

    // MARK: LFM3-VL-2B

    static let visionOptiQ4Bit = ModelVariant(
        id: "mlx-community/LFM3-VL-2B-OptiQ-4bit",
        familyID: ModelFamily.visionID,
        bits: 4,
        title: "LFM3-VL-2B · OptiQ 4-bit",
        shortTitle: "OptiQ 4-bit",
        note: String(localized: "Смешанная точность"),
        weightsBytes: 1_689_158_174,
        supportsImages: true,
        isRecommended: true,
        isOptiQ: true,
        revision: "7319a2eeba21b1e6f58468a5c91183a780319e31",
        extraRequiredFiles: ["processor_config.json", "optiq_vision.safetensors"],
        maxContextTokens: 131_072
    )

    static let visionFourBit = ModelVariant(
        id: "LiquidAI/LFM3-VL-2B-MLX-4bit",
        familyID: ModelFamily.visionID,
        bits: 4,
        title: "LFM3-VL-2B · 4-bit",
        shortTitle: "4-bit",
        note: String(localized: "Компактный вариант"),
        weightsBytes: 1_590_959_088,
        supportsImages: true,
        revision: "d0d7edaf1b462161720898e46687c6fdaae6caee",
        extraRequiredFiles: ["processor_config.json"],
        maxContextTokens: 131_072
    )

    static let visionFiveBit = ModelVariant(
        id: "LiquidAI/LFM3-VL-2B-MLX-5bit",
        familyID: ModelFamily.visionID,
        bits: 5,
        title: "LFM3-VL-2B · 5-bit",
        shortTitle: "5-bit",
        note: String(localized: "Точнее 4-bit"),
        weightsBytes: 1_567_912_704,
        supportsImages: true,
        revision: "a533a106dda473d565d84b8a6ee19f502d6dbf95",
        extraRequiredFiles: ["processor_config.json"],
        maxContextTokens: 131_072
    )

    static let visionSixBit = ModelVariant(
        id: "LiquidAI/LFM3-VL-2B-MLX-6bit",
        familyID: ModelFamily.visionID,
        bits: 6,
        title: "LFM3-VL-2B · 6-bit",
        shortTitle: "6-bit",
        note: String(localized: "Выше точность"),
        weightsBytes: 1_783_964_482,
        supportsImages: true,
        revision: "dc1e22c62368e1ca6187eccda650a55819797906",
        extraRequiredFiles: ["processor_config.json"],
        maxContextTokens: 131_072
    )

    static let visionEightBit = ModelVariant(
        id: "LiquidAI/LFM3-VL-2B-MLX-8bit",
        familyID: ModelFamily.visionID,
        bits: 8,
        title: "LFM3-VL-2B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        weightsBytes: 2_216_068_156,
        supportsImages: true,
        revision: "6990b981e8235d1a41a3aa3c50b3402631659abb",
        extraRequiredFiles: ["processor_config.json"],
        maxContextTokens: 131_072
    )

    static let visionBF16 = ModelVariant(
        id: "LiquidAI/LFM3-VL-2B-MLX-bf16",
        familyID: ModelFamily.visionID,
        bits: 16,
        title: "LFM3-VL-2B · BF16",
        shortTitle: "BF16",
        note: String(localized: "Референс, много памяти"),
        weightsBytes: 3_836_416_886,
        supportsImages: true,
        revision: "e4b38de5f5930b0461a42ba52335f77a938979f2",
        extraRequiredFiles: ["processor_config.json"],
        maxContextTokens: 131_072
    )

    // MARK: Qwen3.5-4B

    static let qwen35FourB4Bit = ModelVariant(
        id: "mlx-community/Qwen3.5-4B-4bit",
        familyID: ModelFamily.qwen35FourBID,
        bits: 4,
        title: "Qwen3.5-4B · 4-bit",
        shortTitle: "4-bit",
        note: String(localized: "Базовый вариант"),
        weightsBytes: 3_034_000_000,
        supportsImages: true,
        isRecommended: true,
        revision: "0e7ffd5c629ef7719d4cbc04069232580bfa9d9c",
        extraRequiredFiles: ["processor_config.json", "preprocessor_config.json"],
        geometry: .qwen35FourB
    )

    static let qwen35FourB6Bit = ModelVariant(
        id: "mlx-community/Qwen3.5-4B-6bit",
        familyID: ModelFamily.qwen35FourBID,
        bits: 6,
        title: "Qwen3.5-4B · 6-bit",
        shortTitle: "6-bit",
        note: String(localized: "Выше точность"),
        weightsBytes: 4_085_000_000,
        supportsImages: true,
        revision: "fbb1092aa9daef007603ea9273cd24c225a409f1",
        extraRequiredFiles: ["processor_config.json", "preprocessor_config.json"],
        geometry: .qwen35FourB
    )

    static let qwen35FourB8Bit = ModelVariant(
        id: "mlx-community/Qwen3.5-4B-8bit",
        familyID: ModelFamily.qwen35FourBID,
        bits: 8,
        title: "Qwen3.5-4B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        weightsBytes: 5_137_000_000,
        supportsImages: true,
        revision: "1704583a86670ba531b7f2c92530a2f725cfd45b",
        extraRequiredFiles: ["processor_config.json", "preprocessor_config.json"],
        geometry: .qwen35FourB
    )

    // MARK: Qwen3.5-2B

    static let qwen35TwoB4Bit = ModelVariant(
        id: "mlx-community/Qwen3.5-2B-4bit",
        familyID: ModelFamily.qwen35TwoBID,
        bits: 4,
        title: "Qwen3.5-2B · 4-bit",
        shortTitle: "4-bit",
        note: String(localized: "Базовый вариант"),
        weightsBytes: 1_722_000_000,
        supportsImages: true,
        isRecommended: true,
        revision: "674aaa7240b91e8012fcad5d791b7dfe5ba90207",
        extraRequiredFiles: ["processor_config.json", "preprocessor_config.json"],
        geometry: .qwen35TwoB
    )

    static let qwen35TwoB6Bit = ModelVariant(
        id: "mlx-community/Qwen3.5-2B-6bit",
        familyID: ModelFamily.qwen35TwoBID,
        bits: 6,
        title: "Qwen3.5-2B · 6-bit",
        shortTitle: "6-bit",
        note: String(localized: "Выше точность"),
        weightsBytes: 2_193_000_000,
        supportsImages: true,
        revision: "ba2bcf03dd5b502646de7e32b003cf538f2ca4d6",
        extraRequiredFiles: ["processor_config.json", "preprocessor_config.json"],
        geometry: .qwen35TwoB
    )

    static let qwen35TwoB8Bit = ModelVariant(
        id: "mlx-community/Qwen3.5-2B-8bit",
        familyID: ModelFamily.qwen35TwoBID,
        bits: 8,
        title: "Qwen3.5-2B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        weightsBytes: 2_663_000_000,
        supportsImages: true,
        revision: "562fb8ea19bbe7565a3ddf5b7d49899ea2c88d2b",
        extraRequiredFiles: ["processor_config.json", "preprocessor_config.json"],
        geometry: .qwen35TwoB
    )

    // MARK: MiniCPM5-1B

    static let miniCPM5OneB4Bit = ModelVariant(
        id: "openbmb/MiniCPM5-1B-MLX",
        familyID: ModelFamily.miniCPM5OneBID,
        bits: 4,
        title: "MiniCPM5-1B · 4-bit",
        shortTitle: "4-bit",
        note: String(localized: "Базовый вариант"),
        weightsBytes: 608_000_000,
        isRecommended: true,
        revision: "c973e24a2c77861038301f4e27d1b34a5931fc91",
        geometry: .miniCPM5OneB,
        maxContextTokens: 131_072
    )

    static let miniCPM5OneB8Bit = ModelVariant(
        id: "mlx-community/MiniCPM5-1B-8bit",
        familyID: ModelFamily.miniCPM5OneBID,
        bits: 8,
        title: "MiniCPM5-1B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        weightsBytes: 1_148_000_000,
        revision: "3d164befdfbe496a9e280704c42bcb34ebde9443",
        geometry: .miniCPM5OneB,
        maxContextTokens: 131_072
    )

    // MARK: MiniCPM5-2B

    static let miniCPM5TwoB4Bit = ModelVariant(
        id: "openbmb/MiniCPM5-2B-MLX",
        familyID: ModelFamily.miniCPM5TwoBID,
        bits: 4,
        title: "MiniCPM5-2B · 4-bit",
        shortTitle: "4-bit",
        note: String(localized: "Базовый вариант"),
        weightsBytes: 1_416_000_000,
        isRecommended: true,
        revision: "c8c072dbfbc5ce9c8faf3fbff9665b86fdc29c62",
        geometry: .miniCPM5TwoB,
        maxContextTokens: 131_072
    )

    static let miniCPM5TwoB8Bit = ModelVariant(
        id: "mlx-community/MiniCPM5-2B-8bit",
        familyID: ModelFamily.miniCPM5TwoBID,
        bits: 8,
        title: "MiniCPM5-2B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        weightsBytes: 2_674_000_000,
        revision: "2d20e8e672ce892d50f7265bfd3fc9b59b718f2a",
        geometry: .miniCPM5TwoB,
        maxContextTokens: 131_072
    )

    // MARK: Spark-X2.6-4B

    static let sparkFourBOptiQ4Bit = ModelVariant(
        id: "mlx-community/Spark-X2.6-4B-OptiQ-4bit",
        familyID: ModelFamily.sparkFourBID,
        bits: 4,
        title: "Spark-X2.6-4B · OptiQ 4-bit",
        shortTitle: "OptiQ 4-bit",
        note: String(localized: "Смешанная точность"),
        weightsBytes: 3_040_000_000,
        isOptiQ: true,
        revision: "6d83e911abefcbbb9c7c595e6517264f36db03dd",
        geometry: .sparkFourB,
        maxContextTokens: 1_048_576
    )

    static let sparkFourB4Bit = ModelVariant(
        id: "abenzerps/Spark-X2.6-4B-MLX-4bit",
        familyID: ModelFamily.sparkFourBID,
        bits: 4,
        title: "Spark-X2.6-4B · 4-bit",
        shortTitle: "4-bit",
        note: String(localized: "Базовый вариант"),
        weightsBytes: 2_316_000_000,
        isRecommended: true,
        revision: "253181296bd0c643880b0f64daa0049a42148d4a",
        geometry: .sparkFourB,
        maxContextTokens: 1_048_576
    )

    static let sparkFourB6Bit = ModelVariant(
        id: "abenzerps/Spark-X2.6-4B-MLX-6bit",
        familyID: ModelFamily.sparkFourBID,
        bits: 6,
        title: "Spark-X2.6-4B · 6-bit",
        shortTitle: "6-bit",
        note: String(localized: "Выше точность"),
        weightsBytes: 3_343_000_000,
        revision: "fa87cc418da5137cd21136e7ef41de055ead4ff2",
        geometry: .sparkFourB,
        maxContextTokens: 1_048_576
    )

    static let sparkFourB8Bit = ModelVariant(
        id: "abenzerps/Spark-X2.6-4B-MLX-8bit",
        familyID: ModelFamily.sparkFourBID,
        bits: 8,
        title: "Spark-X2.6-4B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        weightsBytes: 4_371_000_000,
        revision: "c82f9fceef5e5aba1dac60d5710dac631e24e519",
        geometry: .sparkFourB,
        maxContextTokens: 1_048_576
    )

    // MARK: Spark-X2.6-1.7B

    static let sparkOnePointSevenB4Bit = ModelVariant(
        id: "Oscilla/Spark-X2.6-1.7B-4bit-mlx",
        familyID: ModelFamily.sparkOnePointSevenBID,
        bits: 4,
        title: "Spark-X2.6-1.7B · 4-bit",
        shortTitle: "4-bit",
        note: String(localized: "Базовый вариант"),
        weightsBytes: 961_000_000,
        isRecommended: true,
        revision: "0892e8bd13955b70c9e52183af661ba3833c62d3",
        geometry: .sparkOnePointSevenB,
        maxContextTokens: 1_048_576
    )

    static let sparkOnePointSevenB6Bit = ModelVariant(
        id: "alexLam03/Spark-X2.6-1.7B-6bit-mlx",
        familyID: ModelFamily.sparkOnePointSevenBID,
        bits: 6,
        title: "Spark-X2.6-1.7B · 6-bit",
        shortTitle: "6-bit",
        note: String(localized: "Выше точность"),
        weightsBytes: 1_387_673_908,
        revision: "ad63f1a7399fe2893cbbd9f4c1f4f6c5b59ef2c5",
        geometry: .sparkOnePointSevenB,
        maxContextTokens: 1_048_576
    )

    static let sparkOnePointSevenB8Bit = ModelVariant(
        id: "alexLam03/Spark-X2.6-1.7B-8bit-mlx",
        familyID: ModelFamily.sparkOnePointSevenBID,
        bits: 8,
        title: "Spark-X2.6-1.7B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        weightsBytes: 1_814_559_330,
        revision: "0447838c24d81ed3c0150ac47437d49f3a482b5f",
        geometry: .sparkOnePointSevenB,
        maxContextTokens: 1_048_576
    )

    // MARK: Nanbeige4.3-3B

    static let nanbeigeThreeB4Bit = ModelVariant(
        id: "barozp/Nanbeige4.3-3B-MLX-4bit",
        familyID: ModelFamily.nanbeigeThreeBID,
        bits: 4,
        title: "Nanbeige4.3-3B · 4-bit",
        shortTitle: "4-bit",
        note: String(localized: "QAT-конверсия INT4"),
        weightsBytes: 3_183_958_864,
        isRecommended: true,
        revision: "f7affb30904f89c90c3ec23e0412761af680acde",
        geometry: .nanbeigeThreeB,
        maxContextTokens: 524_288
    )

    static let nanbeigeThreeB6Bit = ModelVariant(
        id: "Kagandi/Nanbeige4.3-3B-oQ6",
        familyID: ModelFamily.nanbeigeThreeBID,
        bits: 6,
        title: "Nanbeige4.3-3B · 6-bit",
        shortTitle: "6-bit",
        note: String(localized: "Смешанная точность oQ"),
        weightsBytes: 3_491_994_554,
        revision: "54fe62dfa540b0bafe1dfba768c41f2a03f8fd66",
        geometry: .nanbeigeThreeB,
        maxContextTokens: 524_288
    )

    static let nanbeigeThreeB8Bit = ModelVariant(
        id: "barozp/Nanbeige4.3-3B-MLX-8bit",
        familyID: ModelFamily.nanbeigeThreeBID,
        bits: 8,
        title: "Nanbeige4.3-3B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        weightsBytes: 4_606_071_538,
        revision: "4ebb86aafcc08972156ba8e7610d9ad0714dbd2e",
        geometry: .nanbeigeThreeB,
        maxContextTokens: 524_288
    )
}
