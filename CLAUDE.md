# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## О проекте

LamoMLX — нативное SwiftUI-приложение для iOS 27, которое запускает LFM3 1.7B и LFM3-VL 2B локально через MLX Swift. Серверного бэкенда нет: веса скачиваются с Hugging Face в кэш, inference и история чатов остаются на устройстве. Пользовательские строки и README — на русском, комментарии в коде — на английском. UI-строки лежат в `LamoMLX/Resources/Localizable.xcstrings` (source `ru`, перевод `en`), строки Info.plist — в `InfoPlist.xcstrings`. Все служебные строки, которые видит только модель (описания инструментов, схемы, границы данных, промпты извлечения памяти и навыков), — тоже на английском; системная инструкция может быть на языке пользователя.

Главное ограничение: **iOS Simulator не поддерживает Metal-функции, нужные MLX.** Приложение можно собрать и запустить под симулятор для проверки UI, но загрузка модели завершится ошибкой. Реальная проверка inference — только macOS или физическое iOS-устройство.

## Команды

Сборка (macOS):

```bash
xcodebuild build \
  -project LamoMLX.xcodeproj \
  -scheme LamoMLX \
  -destination 'platform=macOS'
```

Все тесты:

```bash
xcodebuild test \
  -project LamoMLX.xcodeproj \
  -scheme LamoMLX \
  -destination 'platform=macOS' \
  -only-testing:MarkdownParserTests
```

Один тест (Swift Testing; идентификатор включает `()`):

```bash
xcodebuild test \
  -project LamoMLX.xcodeproj \
  -scheme LamoMLX \
  -destination 'platform=macOS' \
  -only-testing:'MarkdownParserTests/MarkdownParserTests/unterminatedFenceIsCode()'
```

В Xcode это `Product → Test` (⌘U). Линтера и CI в репозитории нет.

DEBUG smoke-тесты запускаются из собранного приложения, сами вызывают `exit()` и проверяют то, что не покрыто юнит-тестами:

```bash
# текст: загрузка модели и два последовательных ответа
LamoMLX.app/Contents/MacOS/LamoMLX --smoke-test

# сетевые инструменты без загрузки модели
LamoMLX.app/Contents/MacOS/LamoMLX --tools-smoke-test

# VL: ответ по картинке и текстовый вопрос по истории
LAMOMLX_VL_MODEL_DIR=/path/to/LFM3-VL-2B-OptiQ-4bit \
  LamoMLX.app/Contents/MacOS/LamoMLX --vl-smoke-test

# память: SQLite/FTS5/очередь; эмбеддинги проверяются, если модель уже в кэше
LamoMLX.app/Contents/MacOS/LamoMLX --memory-smoke-test
```

В DEBUG также можно выбрать вариант модели через `LAMOMLX_VARIANT_ID` (например, `LiquidAI/LFM3-1.7B-MLX-8bit`). Код smoke-тестов живёт в `LamoMLX/Diagnostics`.

`todo.md` — живой аудит-бэклог проекта; перед крупным рефакторингом стоит свериться с ним.

## Архитектура

Поток управления: SwiftUI Views → `ChatModel` (`@MainActor`, `@Observable`) → `InferenceEngineProtocol` → actor `InferenceEngine` → MLXLLM/MLXVLM.

### Слои

- **`LamoMLX/Chat/Views`** — экраны (чат, сайдбар, метрики, бенчмарк) и переиспользуемые компоненты; настройки лежат в `Views/Settings`, память — в `Views/Memory`, общие каркасы — в `Views/Components/Common`. `ContentView` — корневой shell: на macOS сайдбар закреплён, на iOS выдвигается жестом; здесь же подключены CLI smoke-тесты и автоскролл.
- **`LamoMLX/Chat/Model`** — всё UI-состояние. `ChatModel.swift` хранит transcript, фазы, настройки, pending-состояния и `currentRunID`; поведение разнесено по расширениям: `+Settings` (отложенное применение параметров), `+Lifecycle` (загрузка/выгрузка/смена модели), `+Generation` (стриминг, stop/retry), `+History` (открытие/удаление/сохранение чатов), `+Preview` (DEBUG). Новые методы кладите в тематическое расширение, а не в базовый файл.
- **`LamoMLX/Memory`** — опциональная долговременная память: `MemoryController` (`@MainActor @Observable`), GRDB-хранилище `memory.sqlite`, FTS5, пространства эмбеддингов, `MemoryEmbeddingService` на `MLXEmbedders`, NaturalLanguage fallback, retrieval/ранжирование, извлечение и privacy filter. Отдельно ведётся индекс прошлых диалогов (`conversation_chunks`, `chunk_embeddings`, `conversation_index_state`), который пишется без LLM на каждый успешный ход. Память выключена по умолчанию; UI — `SettingsMemoryView`, `MemoryListView`, `MemoryDetailView`, `MemoryPrivacyView`.
- **`LamoMLX/Skills`** — встроенный каталог `SkillMetadata`/`SkillDefinition` и actor `SkillDiscovery`. Поиск семантический через общий `MemoryEmbeddingService`, если EmbeddingGemma 2 уже скачана (независимо от переключателя памяти), иначе keyword-only. Полные инструкции отдаются только `load_skill`.
- **`LamoMLX/Inference/Engine`** — `InferenceEngine` (единственный владелец MLX-контейнера и `ChatSession`), протокол движка, события, настройки генерации, ходы диалога и энергопрофилирование. `PromptComposition` — единственный владелец сборки промпта: системная инструкция, схемы инструментов, часы, история, вложения, блок памяти и граница внешних данных. Порядок фиксирован: стабильная сессия → история → часы → память → вложения → прочитанная ссылка → вопрос последним, чтобы модель не искала запрос в середине данных. Его `breakdown` считает вклад каждого слоя в токенах и сверяет с окном контекста.
- **`LamoMLX/Inference/Models`** — каталог вариантов, проверка HF-кэша, загрузка весов и адаптеры Hugging Face.
- **`LamoMLX/Inference/Benchmark`** — набор заданий, скоринг и прогон бенчмарка.
- **`LamoMLX/Inference/Vision`** — локальная реализация LFM3-VL: конфигурация, vision tower, проектор, image processor и `LFM3VLFactory` — отдельный `VLMModelFactory` с `model_type: "lfm3_vl"`. Текстовая часть переиспользует `LFM3Model`, поэтому генерация ведёт себя одинаково с текстовыми чекпойнтами.
- **`LamoMLX/Inference/Tools`** — реестр `AgentTools` и реализации `web_search`, `open_link`, `get_weather` на публичных HTTP-эндпоинтах без API-ключей, а также локальные `query_own_history`, `memory_write` (предложение сохранить/забыть факт с подтверждением пользователя), `discover_skills` и `load_skill` (сначала метаданные, затем инструкции одного навыка). Если город не назван, `get_weather` берёт текущую геопозицию через `DeviceLocation` (CoreLocation, кэш на 10 минут).
- **`LamoMLX/Chat/Markdown`** — собственный блочный парсер, inline-разметка, incremental-кэш и рендер.

### Ключевые инварианты

- **MLX-состояние живёт только внутри actor `InferenceEngine`.** UI не трогает MLX-типы. Протокол, события и `ConversationTurn` не зависят от MLX — это позволяет подменять движок в preview, тестах и бенчмарке.
- `stream` отдаёт `AsyncThrowingStream<InferenceEvent>`; события: `.reasoning`, `.text`, `.info(InferenceInfo)` (скорость, prompt/generated токены и `stopReason`), `.tool(ToolActivity)`. `ChatModel.startGeneration` коалесцирует чанки раз в 40 мс и защищает состояние через `currentRunID`, чтобы завершившаяся старая задача не сбросила состояние новой. Прокрутку ведёт `ScrollPosition` + `onScrollGeometryChange` в `ContentView`: при старте ответа лента встаёт на начало ответа и удерживает его, пока пользователь не тронул прокрутку; явный возврат вниз снова следует за низом. `scrollTick` и `scrollTo` на каждый чанк не нужны.
- `InferenceEngine.load` идемпотентен: уже открытая сессия не перезагружается. `apply(settings:history:)` пересобирает `ChatSession` на тех же весах (новые параметры, KV-кэш и история) и бросает `.busy`, если идёт генерация. `unload()` обнуляет сессию и контейнер и обязательно вызывает `Memory.clearCache()` — без этого MLX не возвращает память GPU.
- **Stop кооперативный.** `ChatModel.stop()` только отменяет task; `isGenerating`/`isStopping` сбрасывает сама задача в `finishStreaming`. Не сбрасывайте эти флаги вручную из UI.
- **История** — JSON в `Application Support/LamoMLX/conversations.json`, запись после каждого хода. Открытый чат реплеится в новую `ChatSession` через `ConversationTurn`; reasoning в контекст не попадает (модельные шаблоны всё равно вырезают старые мысли). Старый одиночный `conversation.json` мигрируется один раз.
- **Память — отдельный слой.** История остаётся JSON; воспоминания, источники, векторы, фрагменты диалогов и очередь задач лежат в `memory.sqlite` через GRDB (`DatabaseMigrator`, FTS5, `DatabaseQueue`). Удаление чата убирает его фрагменты, источники и осиротевшие воспоминания; «Очистить всё» не трогает `conversations.json`.
- **Индекс диалогов пишется без LLM.** `ChatModel.finishStreaming` после успешного ответа вызывает `MemoryController.indexTurn`: последняя пара «пользователь + ассистент» сохраняется в `conversation_chunks`, FTS5 и `chunk_embeddings`. Автоизвлечение фактов — отдельный канал и может быть выключено; короткая сессия всё равно остаётся в памяти. Backfill читает `ChatHistoryStore` и индексирует только чаты, где память разрешена; курсор — `conversation_index_state.processed_count`.
- **Прошлые диалоги в промпте.** `contextBlock` собирает два блока: факты (`MemoryContextBuilder`) и релевантные фрагменты других чатов (`ConversationContextBuilder`). Текущий чат исключается — его transcript уже в `ChatSession`. Блоки не сохраняются в сообщения.
- **Эмбеддинги не смешиваются.** Пространство задаётся `(provider, modelID, dim, version)`; NL-пространства отдельные для каждого языка. Active-пространство переключается атомарно только после полной индексации активных воспоминаний; старые векторы остаются читаемыми до этого. Векторы NaturalLanguage никогда не используются для дедупликации.
- **Память prompt-local.** Найденный блок добавляется к тексту промпта в `startGeneration` и не попадает в `ChatMessage.text`, историю или модель. Извлечение — после успешного ответа, в отдельной временной `ChatSession` через `complete(prompt:maxTokens:)`; оно не должно трогать основной transcript.
- **Приватность.** Автоизвлечение отбрасывает чувствительные категории (`MemoryPrivacyFilter`), явная команда «Запомни» требует подтверждения для чувствительного текста. Per-chat override — `StoredConversation.memoryEnabled`; `nil` означает глобальную настройку.
- **Вложения.** `ChatAttachment` хранит текст/код, фото и PDF. `ChatAttachmentProcessor` (nonisolated) читает выбранный файл, извлекает текстовый слой PDF через PDFKit и рендерит страницы без текста в `ChatImage`; текст/код принимают все варианты, фото (включая снимок с камеры на iOS), PDF — только VL. Содержимое файлов добавляется к промпту как данные, а не в `ChatMessage.text`; бюджет текста задаёт `ChatModel.attachmentTextLimit(for:)`. `ChatImage.prepare` перекодирует вход в JPEG ≤ 1280 px с нормализованной EXIF-ориентацией. История хранит `StoredChatMessage.attachments`; старое поле `images` только декодируется и мигрирует в attachments при открытии. Лимиты — 4 файла и 4 vision-изображения/страницы на сообщение.
- **Настройки.** `GenerationSettings` хранится в UserDefaults (`generationSettings.v1`), всегда прогоняется через `sanitized()`. Пустой `systemPrompt` означает отсутствие system message. Изменения применяются к живой сессии без перезагрузки весов — после закрытия настроек или по окончании текущего ответа. Сетевые инструменты и авто-чтение ссылок хранятся отдельно (`networkToolsEnabled.v1`, `autoReadLinksEnabled.v1`), провайдер поиска — в `searchConfiguration.v1`; переключатели применяются к движку без перезагрузки модели.
- **Модели.** `ModelCatalog.variants` — статический список; `ModelLibrary` только проверяет HF-кэш и качает файлы. Полнота загрузки определяется наличием `config.json`, `tokenizer.json`, `tokenizer_config.json`, `model.safetensors` (для VL ещё `optiq_vision.safetensors`).
- **Инструменты.** Модель получает `ToolSpec`; движок ограничивает 10 вызовов на один ответ (4 поиска, 4 ссылки, 2 погоды, 4 запроса к истории, 2 изменения памяти, 2 поиска навыков, 2 загрузки навыка). `query_own_history` работает офлайн: ищет только по чатам с включённой памятью и `indexHistory`, исключает текущий чат, ранжирует keyword-only и возвращает короткие фрагменты с названием/датой под маркером данных. `memory_write` ничего не меняет сам: модель предлагает сохранить или забыть факт, `MemoryController` паркует предложение, а запись/удаление выполняются только после подтверждения пользователя. `discover_skills` возвращает только метаданные каталога и использует уже скачанный EmbeddingGemma 2 даже при выключенной памяти; `load_skill` отдаёт инструкции ровно одного выбранного навыка. Провайдеры памяти и `SkillDiscovery` передаются в `InferenceEngine.stream` через `AgentToolContext`; движок не читает базу памяти и не загружает веса эмбеддингов сам. Если в аргументах нет города, `get_weather` берёт текущую геопозицию (`DeviceLocation`, CoreLocation, фикс кэшируется на 10 минут, точность до километра); при отказе в доступе возвращает просьбу уточнить город. К каждому промпту `InferenceEngine` добавляет строку `PromptClock` с текущей датой, временем и часовым поясом — системная инструкция собирается один раз и устаревает. `AgentToolLoopGuard` запоминает сигнатуры вызовов в рамках ответа: повтор с теми же аргументами не ходит в сеть, получает первый результат и просьбу остановиться, а второй повтор отклоняется. URL из сообщения читается автоматически и добавляется к промпту как данные. Внешние результаты (`web_search`, `open_link`, `get_weather`, `query_own_history`) помечаются `ContentTrust.externalData` и попадают в промпт только через `ToolDataBoundary` с одноразовым токеном; tool output не меняет system prompt, разрешения или политику выполнения. Найденные страницы сохраняются как `ToolSource` в `ToolActivity` и показываются под ответом.
- **Бенчмарк** использует отдельный `InferenceEngine`, грузит и выгружает модели по одной. Suite 2.0 — 24 проверяемых задания по восьми категориям, затем прогрев, 3 замера короткого ответа и 2 на длинном контексте. Раннер считает медиану и p90 для TTFT и decode-скорости (decode без prefill), разброс, пик активной памяти, энергию и время загрузки. `BenchmarkSuite.version` нужно поднимать при изменении кейсов или протокола, иначе старые результаты станут несравнимы. Результаты хранятся в `benchmarks.json` с ключом «модель + устройство»: повторный запуск заменяет только эту модель на этом устройстве, а экран по умолчанию пропускает уже измеренные. Проверка ответов — `BenchmarkScoring`.
- **Markdown.** `MarkdownParseCache` перепарсивает только «живой хвост» после последней пустой строки вне code fence. Не вызывайте полный `MarkdownParser.parse` на каждом стриминговом обновлении.

### Зависимости

Пакеты зафиксированы на конкретных ревизиях, потому что поддержка LFM3 ещё не вошла в релизы: `alvarogarciapiz/mlx-swift-lm @ ac7e54a` (продукты `MLXLLM`, `MLXLMCommon`, `MLXVLM`, `MLXEmbedders`), `swift-transformers @ 93e4db6`, `swift-huggingface 1.0.0`, `mlx-swift 0.33.0`, `GRDB.swift 7.12.0`. Не обновляйте их «за компанию» — реализация LFM3 может сломаться.

## Тесты

`MarkdownParserTests` использует **Swift Testing** (`import Testing`, `@Test`, `#expect`), а не XCTest. Тестовая цель хостится в приложении. Покрыты Markdown, `BenchmarkScoring` и инварианты suite, `GenerationSettings`, `ChatHistoryStore`, `ChatImage`, `ChatAttachment` (форматы, обрезка текста, PDF-страницы, prompt-блоки), а также память: `MemoryStore`, миграции и карантин, FTS5, пространства эмбеддингов, извлечение и privacy filter, дедупликация, ранжирование, context budget, индекс прошлых диалогов (chunk builder, FTS, embeddings, backfill), `MemoryController`, Skills: keyword/semantic ranking, fallback без чекпойнта, кэш документов и двухфазные tools, а также контракты схем и границы недоверенных данных (`ToolContractTests`, `ToolDataBoundaryTests`). MLX inference, реальная загрузка EmbeddingGemma и сетевые инструменты юнит-тестами не покрыты — для них есть smoke-тесты выше; embedding-ветка `--memory-smoke-test` выполняется только при уже скачанной модели.
