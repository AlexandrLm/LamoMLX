import Foundation

/// Model metadata shared by the engine and the UI.
nonisolated enum ModelCatalog {
    /// Everything that can be downloaded.
    static let families: [ModelFamily] = [
        ModelFamily(
            id: ModelFamily.textID,
            title: "LFM3-1.7B",
            tagline: String(localized: "Текстовая модель для локальных агентов"),
            summary: String(localized: "Текстовая модель для локальных агентов и специализированных приложений на три-гибридной архитектуре: 13 свёрточных слоёв, 5 скользящих и 6 глобальных attention. Посттренинг под агентские сценарии и вызов инструментов, контекст 256K. В 4-bit занимает около 1 ГБ."),
            highlights: [
                String(localized: "Агентский посттренинг для Hermes Agent, Pi и OpenClaw: вызов инструментов и структурированный вывод."),
                String(localized: "16 языков, включая русский; словарь на 128 000 токенов."),
                String(localized: "Специализация под домен, формат и инструменты через fine-tuning на одной GPU."),
            ],
            caveat: String(localized: "Не рекомендуется для агентского кодинга и сложных многошаговых рассуждений."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: String(localized: "1,73B")),
                ModelFact(label: String(localized: "Архитектура"), value: String(localized: "24 слоя: 13 conv, 5 sliding, 6 global")),
                ModelFact(label: String(localized: "Языки"), value: String(localized: "16, включая русский")),
                ModelFact(label: String(localized: "Лицензия"), value: "LFM Open License v1.0"),
            ],
            parameters: String(localized: "1,73B"),
            context: "256K",
            capability: String(localized: "Текст"),
            hfURL: URL(string: "https://huggingface.co/LiquidAI/LFM3-1.7B")!,
            variants: [
                .fourBit, .optiQ4Bit, .fiveBit, .sixBit, .eightBit, .textBF16
            ]
        ),
        ModelFamily(
            id: ModelFamily.visionID,
            title: "LFM3-VL-2B",
            tagline: String(localized: "Понимает изображения и документы"),
            summary: String(localized: "Модель для локального понимания изображений: принимает текст и картинки в исходном разрешении. Языковая часть — LFM3, рядом собственный vision-энкодер на 164M параметров и проектор на 25M. Каждый блок 2×2 патча становится одним токеном."),
            highlights: [
                String(localized: "Видео модель тоже понимает, но в приложении его пока не прикрепить."),
                String(localized: "Thinking: рассуждает по шагам перед ответом, помогает со схемами, графиками и математикой."),
                String(localized: "Пространственное мышление: находит объекты и оценивает их расположение — основа для роботов."),
            ],
            caveat: String(localized: "Не рекомендуется для кодинга, многоходовых диалогов и сложных рассуждений."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: String(localized: "1,92B: 1,73B LM + 164M vision + 25M проектор")),
                ModelFact(label: "Vision", value: String(localized: "14 слоёв, патчи 16×16, 2D RoPE")),
                ModelFact(label: String(localized: "Вход"), value: String(localized: "Текст, изображения")),
                ModelFact(label: String(localized: "Лицензия"), value: "LFM Open License v1.0"),
            ],
            parameters: String(localized: "1,92B"),
            context: "128K",
            capability: String(localized: "Изображения"),
            hfURL: URL(string: "https://huggingface.co/LiquidAI/LFM3-VL-2B")!,
            variants: [
                .visionOptiQ4Bit, .visionFourBit, .visionFiveBit,
                .visionSixBit, .visionEightBit, .visionBF16
            ]
        ),
        ModelFamily(
            id: ModelFamily.qwen35FourBID,
            title: "Qwen3.5-4B",
            tagline: String(localized: "Мультимодальная модель с гибридным вниманием"),
            summary: String(localized: "Qwen3.5-4B отвечает на текст и изображения, поддерживает рассуждения и вызов инструментов. 32 слоя: 24 линейных Gated DeltaNet и 8 полных attention, контекст 262K. В 4-bit занимает около 3 ГБ."),
            highlights: [
                String(localized: "Гибридное внимание: линейные слои для длинного контекста и полные слои с RoPE."),
                String(localized: "Рассуждения, вызов инструментов и работа с изображениями."),
                String(localized: "Лицензия Apache 2.0, поддержка русского языка."),
            ],
            caveat: String(localized: "На телефоне 4-bit занимает около 3 ГБ; 8-bit лучше запускать на Mac."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: "4B"),
                ModelFact(label: String(localized: "Архитектура"), value: String(localized: "32 слоя: 24 linear attention, 8 full attention")),
                ModelFact(label: String(localized: "Вход"), value: String(localized: "Текст, изображения")),
                ModelFact(label: String(localized: "Лицензия"), value: "Apache 2.0"),
            ],
            parameters: "4B",
            context: "262K",
            capability: String(localized: "Текст и изображения"),
            hfURL: URL(string: "https://huggingface.co/Qwen/Qwen3.5-4B")!,
            variants: [
                .qwen35FourB4Bit, .qwen35FourB6Bit, .qwen35FourB8Bit
            ]
        ),
        ModelFamily(
            id: ModelFamily.qwen35TwoBID,
            title: "Qwen3.5-2B",
            tagline: String(localized: "Компактная мультимодальная модель Qwen3.5"),
            summary: String(localized: "Qwen3.5-2B — младшая модель линейки: 24 слоя, 18 линейных и 6 полных attention, контекст 262K. Понимает текст и изображения, рассуждает и вызывает инструменты. В 4-bit занимает около 1,7 ГБ."),
            highlights: [
                String(localized: "Гибридные слои Gated DeltaNet и полного внимания при контексте 262K."),
                String(localized: "Рассуждения, вызов инструментов и работа с изображениями."),
                String(localized: "Компактный размер: 4-bit около 1,7 ГБ."),
            ],
            caveat: String(localized: "8-bit занимает около 2,7 ГБ — для телефона тяжелее 4-bit."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: "2B"),
                ModelFact(label: String(localized: "Архитектура"), value: String(localized: "24 слоя: 18 linear attention, 6 full attention")),
                ModelFact(label: String(localized: "Вход"), value: String(localized: "Текст, изображения")),
                ModelFact(label: String(localized: "Лицензия"), value: "Apache 2.0"),
            ],
            parameters: "2B",
            context: "262K",
            capability: String(localized: "Текст и изображения"),
            hfURL: URL(string: "https://huggingface.co/Qwen/Qwen3.5-2B")!,
            variants: [
                .qwen35TwoB4Bit, .qwen35TwoB6Bit, .qwen35TwoB8Bit
            ]
        ),
        ModelFamily(
            id: ModelFamily.miniCPM5OneBID,
            title: "MiniCPM5-1B",
            tagline: String(localized: "Лёгкая текстовая модель для устройства"),
            summary: String(localized: "MiniCPM5-1B построена на архитектуре Llama: 24 слоя, GQA с двумя KV-головами, контекст 131K. Поддерживает рассуждения и вызов инструментов; 4-bit весит около 0,6 ГБ."),
            highlights: [
                String(localized: "Малый размер: 4-bit около 0,6 ГБ, подходит для iPhone."),
                String(localized: "Рассуждения и вызов инструментов через XML-формат function."),
                String(localized: "Контекст 131K и словарь 130 560 токенов."),
            ],
            caveat: String(localized: "Контекст ограничен 131K, а не 256K, как у LFM3."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: "1B"),
                ModelFact(label: String(localized: "Архитектура"), value: String(localized: "24 слоя Llama, 2 KV-головы")),
                ModelFact(label: String(localized: "Словарь"), value: String(localized: "130 560 токенов")),
                ModelFact(label: String(localized: "Лицензия"), value: "Apache 2.0"),
            ],
            parameters: "1B",
            context: "131K",
            capability: String(localized: "Текст"),
            hfURL: URL(string: "https://huggingface.co/openbmb/MiniCPM5-1B")!,
            variants: [
                .miniCPM5OneB4Bit, .miniCPM5OneB8Bit
            ]
        ),
        ModelFamily(
            id: ModelFamily.miniCPM5TwoBID,
            title: "MiniCPM5-2B",
            tagline: String(localized: "Старшая модель MiniCPM5 для локальных задач"),
            summary: String(localized: "MiniCPM5-2B — 42 слоя Llama с GQA и контекстом 131K. Рассуждения, вызов инструментов, Apache 2.0; 4-bit занимает около 1,4 ГБ."),
            highlights: [
                String(localized: "42 слоя Llama и контекст 131K."),
                String(localized: "Рассуждения и вызов инструментов через XML-формат function."),
                String(localized: "Лицензия Apache 2.0, поддержка русского языка."),
            ],
            caveat: String(localized: "На телефоне 8-bit занимает около 2,7 ГБ."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: "2B"),
                ModelFact(label: String(localized: "Архитектура"), value: String(localized: "42 слоя Llama, 2 KV-головы")),
                ModelFact(label: String(localized: "Словарь"), value: String(localized: "130 560 токенов")),
                ModelFact(label: String(localized: "Лицензия"), value: "Apache 2.0"),
            ],
            parameters: "2B",
            context: "131K",
            capability: String(localized: "Текст"),
            hfURL: URL(string: "https://huggingface.co/openbmb/MiniCPM5-2B")!,
            variants: [
                .miniCPM5TwoB4Bit, .miniCPM5TwoB8Bit
            ]
        ),
        ModelFamily(
            id: ModelFamily.sparkFourBID,
            title: "Spark-X2.6-4B",
            tagline: String(localized: "Модель с окном 1M и скользящим вниманием"),
            summary: String(localized: "Spark-X2.6-4B — 36 слоёв с чередованием: 27 слоёв со скользящим окном 512 и 9 полных слоёв внимания. Выходное гейтирование по головам, частичный RoPE 0.25, контекст до 1M, рассуждения и вызов инструментов."),
            highlights: [
                String(localized: "Гибридное внимание: скользящее окно 512 на большинстве слоёв снижает размер KV-кэша."),
                String(localized: "Частичный RoPE 0.25 на полных слоях и отдельная база 10 000 для скользящих."),
                String(localized: "Рассуждения и GLM4-совместимый вызов инструментов, Apache 2.0."),
            ],
            caveat: String(localized: "Окно 1M означает до 1 048 576 позиций, но KV-кэш всё равно ограничен настройками контекста."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: "4B"),
                ModelFact(label: String(localized: "Архитектура"), value: String(localized: "36 слоёв: 27 sliding 512 + 9 full")),
                ModelFact(label: String(localized: "Словарь"), value: String(localized: "131 072 токена")),
                ModelFact(label: String(localized: "Лицензия"), value: "Apache 2.0"),
            ],
            parameters: "4B",
            context: "1M",
            capability: String(localized: "Текст"),
            hfURL: URL(string: "https://huggingface.co/XHToken/Spark-X2.6-4B")!,
            variants: [
                .sparkFourBOptiQ4Bit, .sparkFourB4Bit, .sparkFourB6Bit, .sparkFourB8Bit
            ]
        ),
        ModelFamily(
            id: ModelFamily.sparkOnePointSevenBID,
            title: "Spark-X2.6-1.7B",
            tagline: String(localized: "Компактный Spark-X2.6 с окном 1M"),
            summary: String(localized: "Spark-X2.6-1.7B — 28 слоёв: 21 скользящий с окном 512 и 7 полных. Гейтирование выхода по головам, частичный RoPE 0.25, контекст до 1M. 4-bit весит около 1 ГБ."),
            highlights: [
                String(localized: "Компактная версия гибридной архитектуры Spark-X2.6."),
                String(localized: "Рассуждения и GLM4-совместимый вызов инструментов."),
                String(localized: "Лицензия Apache 2.0, поддержка русского языка."),
            ],
            caveat: String(localized: "На телефоне длинный контекст быстро расходует память под KV-кэш."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: "1.7B"),
                ModelFact(label: String(localized: "Архитектура"), value: String(localized: "28 слоёв: 21 sliding 512 + 7 full")),
                ModelFact(label: String(localized: "Словарь"), value: String(localized: "131 072 токена")),
                ModelFact(label: String(localized: "Лицензия"), value: "Apache 2.0"),
            ],
            parameters: "1.7B",
            context: "1M",
            capability: String(localized: "Текст"),
            hfURL: URL(string: "https://huggingface.co/XHToken/Spark-X2.6-1.7B")!,
            variants: [
                .sparkOnePointSevenB4Bit, .sparkOnePointSevenB6Bit, .sparkOnePointSevenB8Bit
            ]
        ),
        ModelFamily(
            id: ModelFamily.nanbeigeThreeBID,
            title: "Nanbeige4.3-3B",
            tagline: String(localized: "Петлевая агентская модель с контекстом 512K"),
            summary: String(localized: "Nanbeige4.3-3B — компактная агентская модель на петлевой (Looped) архитектуре: 22 слоя применяются дважды, всего 44 KV-кэша и 3B не-эмбеддинговых параметров. Контекст 512K, рассуждения, вызов инструментов в XML и лицензия Apache 2.0."),
            highlights: [
                String(localized: "Петлевой трансформер: 22 слоя с общими весами, два прохода на токен и отдельный KV-кэш на каждый проход."),
                String(localized: "Агентские сценарии: вызов инструментов в XML, кодинг, работа с документами и длинные многошаговые задачи."),
                String(localized: "Контекст 512K, режим без рассуждений и дистилляция от Nanbeige4.3-33B."),
            ],
            caveat: String(localized: "Официальные языки — английский и китайский; русский не заявлен. Петлевая архитектура удваивает KV-кэш: 4-bit весит около 3,2 ГБ."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: String(localized: "3B без эмбеддингов (4,17B весов)")),
                ModelFact(label: String(localized: "Архитектура"), value: String(localized: "22 слоя × 2 прохода (Looped), 8 KV-голов, head_dim 128")),
                ModelFact(label: String(localized: "Контекст"), value: "512K"),
                ModelFact(label: String(localized: "Лицензия"), value: "Apache 2.0"),
            ],
            parameters: "3B",
            context: "512K",
            capability: String(localized: "Текст"),
            hfURL: URL(string: "https://huggingface.co/Nanbeige/Nanbeige4.3-3B")!,
            variants: [
                .nanbeigeThreeB4Bit, .nanbeigeThreeB6Bit, .nanbeigeThreeB8Bit
            ]
        )
    ]

    static let variants: [ModelVariant] = families.flatMap(\.variants)

    /// The model built into the system. It is kept apart from `families`:
    /// there is nothing to download, delete or measure, and not every device
    /// has it (`SystemModel.isOffered`).
    static let systemFamily = ModelFamily(
        id: ModelFamily.appleID,
        title: "Apple",
        author: "Apple",
        tagline: String(localized: "Отвечает сразу, без скачивания"),
        summary: String(
            localized:
                "Модель Apple Intelligence уже есть на устройстве: её скачивает и обновляет система. Она отвечает без интернета и понимает изображения."
        ),
        highlights: [
            String(localized: "Не занимает ни память приложения, ни место среди скачанных моделей."),
            String(localized: "Умеет искать в сети и читать страницы, если вы включили сеть."),
            String(localized: "Переписка с ней тоже остаётся на устройстве."),
        ],
        caveat: String(
            localized:
                "Не рассуждает перед ответом и не пишет мини-приложения в режиме агента. Apple ограничивает темы, на которые она отвечает."
        ),
        facts: [],
        parameters: "",
        context: "",
        capability: String(localized: "Текст и изображения"),
        hfURL: URL(string: "https://developer.apple.com/documentation/foundationmodels")!,
        variants: [.system]
    )

    /// Any model by its id, the system one included.
    static func variant(withID id: String?) -> ModelVariant? {
        id == ModelVariant.system.id ? .system : variants.first { $0.id == id }
    }

    /// Distinct sampling recommendations; used to recognize untouched
    /// settings from another model when the active checkpoint changes.
    static let recommendedSamplings: [ModelSamplingPreset] = {
        var presets: [ModelSamplingPreset] = []
        for family in families {
            for variant in family.variants
            where !presets.contains(variant.recommendedSampling) {
                presets.append(variant.recommendedSampling)
            }
        }
        presets.append(ModelVariant.system.recommendedSampling)
        return presets
    }()

    /// What runs when nothing was ever chosen.
    static let defaultVariant = ModelVariant.fourBit

    /// The first model to suggest. 4-bit loses 6–9 points on GSM8K and IFEval
    /// against the original, 6-bit loses nothing and needs 0.3 GB more
    /// (`Benchmarks/SUMMARY.md`), so it goes to devices with 8 GB, which
    /// report a little less.
    static func suggestedVariant(
        physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory)
    ) -> ModelVariant {
        physicalMemory >= 7 << 30 ? .sixBit : .fourBit
    }

    /// Default KV-cache capacity. Text checkpoints support 256K positions and
    /// LFM3-VL supports 128K; users can raise this in Settings on devices with
    /// enough memory.
    static let defaultContextTokens = 8192
    static let systemPrompt = String(
        localized: "Ты — полезный ассистент. Отвечай на языке пользователя. Отвечай кратко и по делу.")
    /// Model-facing default for checkpoints that understand English better
    /// than Russian. Kept in English on purpose: it is sent to the model.
    static let englishSystemPrompt =
        "You are a helpful assistant. Answer in the user's language. Be concise and accurate."

    static func defaultSystemPrompt(for variant: ModelVariant?) -> String {
        variant?.prefersEnglishInstructions == true ? englishSystemPrompt : systemPrompt
    }

    static func isDefaultSystemPrompt(_ prompt: String) -> Bool {
        prompt == systemPrompt || prompt == englishSystemPrompt
    }

    static func family(for variant: ModelVariant) -> ModelFamily? {
        variant.isSystem ? systemFamily : families.first { $0.id == variant.familyID }
    }
}
