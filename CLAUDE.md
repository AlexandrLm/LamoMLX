# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## О проекте

LamoMLX — нативное SwiftUI-приложение для iOS 27 и macOS 27 (Xcode 27), которое запускает небольшие LLM локально через MLX Swift. Каталог — девять семейств и ~30 MLX-квантизаций: LFM3 1.7B, LFM3-VL 2B, Qwen3.5-4B/2B (текст и изображения), MiniCPM5-1B/2B, Spark-X2.6-4B/1.7B, Nanbeige4.3-3B. Серверного бэкенда нет: веса скачиваются с Hugging Face в кэш, inference и история чатов остаются на устройстве. Пользовательские строки и README — на русском, комментарии в коде — на английском. UI-строки лежат в `LamoMLX/Resources/Localizable.xcstrings` (source `ru`, перевод `en`), строки Info.plist — в `InfoPlist.xcstrings`. Все служебные строки, которые видит только модель (описания инструментов, схемы, границы данных, служебные промпты), — тоже на английском; системная инструкция может быть на языке пользователя.

Главное ограничение: **iOS Simulator не поддерживает Metal-функции, нужные MLX.** Приложение можно собрать и запустить под симулятор для проверки UI, но загрузка модели завершится ошибкой. Реальная проверка inference — только macOS или физическое iOS-устройство.

## Команды

Сборка (macOS):

```bash
xcodebuild build \
  -project LamoMLX.xcodeproj \
  -scheme LamoMLX \
  -destination 'platform=macOS'
```

Все тесты (единственная тестовая цель называется `MarkdownParserTests`, но покрывает весь проект):

```bash
xcodebuild test \
  -project LamoMLX.xcodeproj \
  -scheme LamoMLX \
  -destination 'platform=macOS' \
  -only-testing:MarkdownParserTests
```

Один тест (Swift Testing; идентификатор — `Target/Suite/test()`, скобки обязательны):

```bash
xcodebuild test \
  -project LamoMLX.xcodeproj \
  -scheme LamoMLX \
  -destination 'platform=macOS' \
  -only-testing:'MarkdownParserTests/MarkdownParserTests/unterminatedFenceIsCode()'
```

Линтера нет. CI (`.github/workflows/ci.yml`, self-hosted runner с Xcode 27) собирает macOS и `generic/platform=iOS Simulator` и гоняет `MarkdownParserTests` на macOS.

### Smoke-тесты и бенчмарки из собранного приложения

Флаги разбираются в `LamoMLX/App/MyApp.swift`, код — в `LamoMLX/Diagnostics`. Smoke-тесты есть только в DEBUG и сами вызывают `exit()`:

```bash
# текст: загрузка модели и два последовательных ответа
LamoMLX.app/Contents/MacOS/LamoMLX --smoke-test

# сетевые инструменты без загрузки модели
LamoMLX.app/Contents/MacOS/LamoMLX --tools-smoke-test

# VL: ответ по картинке и текстовый вопрос по истории
LAMOMLX_VL_MODEL_DIR=/path/to/LFM3-VL-2B-OptiQ-4bit \
  LamoMLX.app/Contents/MacOS/LamoMLX --vl-smoke-test

# длинный чат: окно 4K заполняется до сжатия, затем вопрос о фактах из первого сообщения
LAMOMLX_VARIANT_ID=mlx-community/Qwen3.5-2B-4bit \
  LamoMLX.app/Contents/MacOS/LamoMLX --chat-context-smoke-test

# блокнот: индексация Markdown и PDF, ответы целиком и по фрагментам,
# переиспользование префикса, проверка цитат и «нет в источниках»
LAMOMLX_VARIANT_ID=mlx-community/Qwen3.5-2B-4bit \
  LamoMLX.app/Contents/MacOS/LamoMLX --notebook-smoke-test
```

`--notebook-smoke-test` не скачивает модель: если её нет в кэше, тест печатает список скачанных и выходит с кодом 2. `LAMOMLX_NOTEBOOK_ONLY=<n>` оставляет один вопрос, `LAMOMLX_NOTEBOOK_RAW=1` печатает сырой ответ, `LAMOMLX_NOTEBOOK_INGEST=/path/file.pdf` только индексирует файл без модели и раз в полсекунды печатает footprint процесса (проверка памяти на больших документах). Приложение в песочнице видит только свой кэш Hugging Face; чтобы проверить модели из `~/.cache/huggingface`, соберите диагностическую копию в отдельную DerivedData с `ENABLE_APP_SANDBOX=NO` и `CODE_SIGN_ENTITLEMENTS`, указывающим на копию `Config/LamoMLX.entitlements` без ключа `app-sandbox`, и запустите её с `HF_HUB_CACHE=~/.cache/huggingface/hub`.

В DEBUG вариант модели выбирается через `LAMOMLX_VARIANT_ID` (например, `LiquidAI/LFM3-1.7B-MLX-8bit`); параметры smoke-генерации — `LAMOMLX_SMOKE_*` (`LAMOMLX_SMOKE_THINKING=0` выключает рассуждения). `LAMOMLX_DRAFT_ID=<репозиторий ускорителя>` включает ускоритель в `--smoke-test` и `--chat-context-smoke-test`.

Замеры производительности и parity-check работают и в Release (`Diagnostics/PerfBench`):

```bash
LamoMLX.app/Contents/MacOS/LamoMLX --perf-bench - < perf-config.json   # sandbox: конфиг через stdin
LamoMLX.app/Contents/MacOS/LamoMLX --parity-check - --out swift.jsonl --max-tokens 512 < parity_prompts.jsonl
```

Ускорители LFM3 (спекулятивное декодирование) замеряет `--draft-bench`, тоже в Release: скорость без ускорителя до и после, токены за проход, задержка, пик памяти; `checkLogits` проверяет, что каждый токен — лучший по мнению самой модели, `chat` вместо `prompts` гоняет настоящую сессию с остановкой ответа. Поля конфига — `DraftBenchConfig`. Замер сам отключает App Nap и сон: без этого процесс без окна через полминуты работает вдвое медленнее. У `--perf-bench` такой защиты нет.

```bash
LamoMLX.app/Contents/MacOS/LamoMLX --draft-bench - < draft-config.json
```

На iOS конфиг передаётся аргументом схемы или через `LAMOMLX_PERF_CONFIG`. Веса во время замера не скачиваются; результаты — в `Documents/PerfRuns/<run_id>/`. Замеры на Debug-сборке (`-Onone`) в разы медленнее — для цифр собирайте Release.

### Benchmarks (Python)

`Benchmarks/eval` — отдельный Python-проект (`uv`, пакет `lamobench`) для оценки качества чекпойнтов через `mlx-lm` на Mac; протокол, датасеты и parity с Swift описаны в `Benchmarks/README.md`, открытые задачи — в `TODO_BENCHMARKS.md`.

```bash
cd Benchmarks/eval && uv sync && uv run pytest
```

Ревизии моделей и датасетов закреплены в `Benchmarks/eval/configs/*.yaml`; `results/raw/` не коммитится.

## Архитектура

Поток управления: SwiftUI Views → `ChatModel` (`@MainActor`, `@Observable`) → `InferenceEngineProtocol` → actor `InferenceEngine` → MLXLLM/MLXVLM.

### Слои

- **`LamoMLX/Chat/Views`** — экраны и их компоненты лежат рядом в фичевых папках: `Chat` (лента и композер), `Sidebar`, `Settings`, `Metrics`, `MiniApp`, `AgentWorkspace`, `Notebook`. Общие каркасы и форматтеры — в `Common`, примитивы бренда — в `DesignSystem`, оболочка (`ContentView`, `DrawerShell`, диалоги) — в `Shell`. `ContentView` — корневой shell: на macOS сайдбар закреплён, на iOS выдвигается жестом; здесь же подключены CLI smoke-тесты и автоскролл.
- **`LamoMLX/Chat/Model`** — всё UI-состояние. `ChatModel.swift` хранит transcript, фазы, настройки, pending-состояния и `currentRunID`; поведение разнесено по `Extensions/`: `+Settings` (отложенное применение параметров), `+Lifecycle` (загрузка/выгрузка/смена модели), `+Generation` (стриминг, stop/retry), `+History` (открытие/удаление/сохранение чатов), `+MiniApp`, `+Preview` (DEBUG). Новые методы кладите в тематическое расширение, а не в базовый файл.
- **`LamoMLX/AgentRuntime`** — code mode как второй профиль единственного `InferenceEngine`, а не второй движок. `AgentRuntimeProfile` (режим, настройки, сессия), `Workspace/AgentWorkspace` (staging-копия), `Tools/` (файловые инструменты), `Coordination/AgentRunContext` (бюджеты, read-ledger, wall-clock) и `AgentRunResult` с коммитом/конфликтами, `AgentPromptBuilder` (манифест без содержимого файлов), `AgentRunPolicy`. UI workspace — `Chat/Views/AgentWorkspace`, точка входа — папка в `MiniAppProjectBar`.
- **`LamoMLX/Notebook`** — режим «блокнот по документам» (аналог NotebookLM, всё на устройстве). `NotebookController` (`@MainActor @Observable`) — фасад для UI; модель он берёт у `ChatModel`, сам не загружает. `Storage/` — `notebooks.sqlite` (GRDB: блокноты, источники, страницы, блоки, разделы, чанки + FTS5 `chunks_fts` с `lamo_ru_en`, векторы по пространствам эмбеддингов, сообщения, заметки). `Ingestion/` — очередь `NotebookIngestor` (по одному источнику, возобновляется после перезапуска): экстракторы PDF (текстовый слой со шрифтами и рамками строк, Vision OCR страниц без текста), Markdown/текст/HTML/RTF/DOCX, веб-страниц и картинок → `TextCleaner` (колонтитулы, номера страниц) → `StructureBuilder` (разделы по заголовкам и оглавлению PDF) → `Chunker` (~320 токенов, таблицы отдельно) → FTS сразу, векторы следом. `Retrieval/` — `QueryAnalyzer` (намерение, follow-up), `HybridRetriever` (FTS + векторы → RRF → опциональный reranker), `ContextAssembler`. `Answering/` — `NotebookModelProfile`/`NotebookBudget` (параметры под каждое семейство и окно по памяти и скорости prefill), `NotebookPromptBuilder`, `NotebookAnswerer` (режимы: источники целиком в стабильном префиксе, найденные фрагменты, обзор по конспектам или map-reduce, навигация по странице/главе, «нет в источниках» без модели), `CitationVerifier` (проверка, перенос и перенумерация `[n]`, цитата-предложение, запасные фрагменты) и `AnswerCleanup` (лишний `</think>`, скопированные заголовки фрагментов). `Enrichment/NotebookEnricher` — конспекты разделов и путеводитель источника через `complete(UtilityRequest)` в фоне (на iPhone только на зарядке). `Models/` — опциональные `RerankerService` (Qwen3-Reranker-0.6B, `MLXRerankers`) и `DocumentOCREngine` (OvisOCR3 на `MLXVLM`, «Распознать точнее»): ревизии закреплены, скачивание только по кнопке. Ответ блокнота идёт через `InferenceEngine.stream(grounded:)`: отдельная `ChatSession` форкается на каждый ход и переиспользует KV-префикс; перед ходом блокнота KV-кэш чата выгружается в историю, перед ходом чата сессия блокнота сбрасывается. `enable_thinking` в grounded-режиме передаётся всегда явно: у LFM3 шаблон по умолчанию включает рассуждения. UI — `Chat/Views/Notebook`, вход — секция «Блокноты» в сайдбаре. Записи `sources` обновляются только upsert-ом: `INSERT OR REPLACE` удалил бы строку и каскадом стёр её индекс.
- **`LamoMLX/Retrieval`** — общие примитивы локального поиска, на которых стоит блокнот: `TextEmbeddingService` (EmbeddingGemma 2 на `MLXEmbedders`, ленивая загрузка, без неявного скачивания), `NaturalLanguageEmbedder` (запасные системные эмбеддинги по скриптам), `VectorCodec`/`ContentHash`, FTS5-токенизатор `LamoTokenizer` с `RussianStemmer`, `Stopwords`/`TextTokens` и `RankFusion` (RRF).
- **`LamoMLX/Voice`** — голосовой режим «звонок»: отдельный экран (`VoiceCallView`) из кнопки `waveform` в тулбаре. `VoiceRecognizer` слушает микрофон через Nemotron 3.5 ASR Streaming Multilingual 0.6B (`StreamingNemotronMultilingualAsrManager` из `FluidAudio` 0.18.7, CoreML/ANE, `FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML`, tier `multilingual/2240ms`): ~665 МБ (≈ 634 МиБ) скачиваются при первом звонке с прогрессом в `Application Support/LamoMLX/Voice/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML/multilingual/2240ms` и исключены из резервных копий; звук с микрофона ресемплится в 16 кГц mono Float32, RMS-VAD (порог 0.015, pre-roll 0.5 с) завершает реплику после 0.9 с тишины через `finish()`, частичный текст приходит из callback каждые 2240 мс, `reset()` и `setLanguage` вызываются на каждую реплику. `VoiceSpeaker` озвучивает ответ через Supertonic 3 на CoreML/ANE через `FluidAudio` 0.18.7 (`FluidInference/supertonic-3-coreml`, 31 язык, голос F1, 44.1 кГц, вариант VectorEstimator `ane-int6`; ~217 МБ весов OpenRAIL-M скачиваются при первом звонке с прогрессом в `Application Support/LamoMLX/Voice/supertonic-3` и исключены из резервных копий; при нехватке места, сети или ошибке синтеза остаётся запасной `AVSpeechSynthesizer`, протокол `VoiceSpeaking`). `VoiceCallController` ведёт цикл слушаю → думаю → говорю → слушаю и берёт движок у `ChatModel`: для голоса выбирается установленная LFM3-1.7B (`VoiceModelSelector`), а прежняя модель чата возвращается после звонка. Генерация идёт через `engine.stream(voice:)` в отдельной `voiceSession` с отдельным английским промптом `VoicePrompt` (1–2 коротких предложения, без разметки, `enable_thinking: false`, окно 4096, до 200 токенов), историей из последних 6 обменов и сетевыми инструментами `web_search`/`open_link`/`get_weather`, когда включены сетевые инструменты (`VoiceRequest.toolsEnabled` входит в ключ сессии; диспетчер общий с чатом — `InferenceEngine.networkToolDispatch`, лимиты `AgentToolPolicy` и `AgentToolLoopGuard`) — транскрипт и KV-кэш чата она не трогает. Перебивание: общий `VoiceAudioEngine` держит один `AVAudioEngine` с включённым voice processing (вход и `AVAudioPlayerNode` для TTS на одном движке, аудиосессия iOS `.playAndRecord` + `.voiceChat` + `.defaultToSpeaker`), поэтому эхо ответа вычитается из микрофона; `VoiceRecognizer` слушает и во время `thinking`/`speaking`, а после ~65 мс речи выше порога RMS вызывает `onSpeechStarted` до запуска Nemotron — контроллер отменяет генерацию/озвучку, сохраняет текущий захват и показывает «Слушаю» без потери первых слов. Кнопка «Перебить» (`VoiceCallController.interrupt()`) работает всегда; если voice processing недоступен или голос системный, автоматическое перебивание во время `speaking` отключается (микрофон останавливают перед озвучкой), а после неё включается обычное слушание. На iOS нужны `NSMicrophoneUsageDescription` и аудиосессия `.playAndRecord` с `.defaultToSpeaker` (режим `.voiceChat`), на macOS — `com.apple.security.device.audio-input`. Язык общения выбирается на экране настроек «Голос» (`SettingsVoiceView`, ключ `voiceLanguage.v1`: `nil` — как в системе, иначе код из `VoiceLanguage` — 31 язык Supertonic 3). Он задаёт тег распознавания (`prepare(languageCode:progress:)`, маппинг 31 кода в prompt tags Nemotron через `VoiceRecognizer.promptTag(for:)`/`resolvedLanguageTag`, для «как в системе» — язык устройства, иначе `en-US`), строку языка в промпте (`VoicePrompt.instructions(language:now:)`) и тег языка синтеза. На экране настроек карточка «Распознавание речи» показывает статус загрузки Nemotron. В симуляторе iOS Neural Engine недоступен, реальная проверка распознавания и синтеза — только на устройстве или Mac.
- **`LamoMLX/Inference/Engine`** — `InferenceEngine` (единственный владелец MLX-контейнера и `ChatSession`; `+Loading`, `+Generation`, `+Perf`), протокол движка, события, настройки генерации, ходы диалога, энергопрофилирование и `PreviewInferenceEngine`. `PromptComposition` — единственный владелец сборки промпта: системная инструкция, схемы инструментов, история, вложения и граница внешних данных. Порядок фиксирован: стабильная сессия → история → вложения → прочитанная ссылка → вопрос последним, чтобы модель не искала запрос в середине данных. Его `breakdown` считает вклад каждого слоя в токенах и сверяет с окном контекста.
- **`LamoMLX/Inference/Models`** — каталог (`ModelCatalog` в `ModelVariant.swift`), вспомогательные модели блокнота (`CompanionModel`: EmbeddingGemma 2, Qwen3-Reranker, OvisOCR3), проверка HF-кэша, очередь загрузок и удаление (`ModelLibrary`), место на диске и журнал использования (`ModelStorage`, `ModelUsageLog`), адаптеры Hugging Face. `ModelRuntimeSupport.registerIfNeeded()` до загрузки регистрирует то, чего нет в upstream: собственную архитектуру `spark2_5` (`Spark25Model.swift`) и chat conventions MiniCPM5 (у неё архитектура `llama`, но свои теги вызова инструментов и `<think>`).
- **`LamoMLX/Inference/Speculative`** — ускорители LFM3-1.7B: DSpark (6 черновых токенов) и DFlash2 (15), каждый в 4, 6 и 8 bit, ревизии закреплены в `DraftModel`. `LFM3Drafter` — порт драфтера на `MTPDrafterModel`, `LFM3DraftTarget` — обёртка над уже загруженной `LFM3Model` (те же веса): отдаёт промежуточные слои драфтеру, хранит его контекст дополнительными KV-кэшами в кэше самой модели (поэтому откат и история общие) и сама применяет repetition penalty ко всем строкам сразу. У сессии с ускорителем `repetitionPenalty` и `maxKVSize` равны nil: штатный процессор заставил бы проверять черновик по одному токену.
- **`LamoMLX/Inference/Tools`** — реестр `AgentTools`, лимиты в `AgentToolPolicy`, сетевые проверки в `NetworkSafety`, реализации `web_search`, `open_link`, `get_weather` на публичных HTTP-эндпоинтах без API-ключей.
- **`LamoMLX/Chat/Markdown`** — собственный блочный парсер, inline-разметка, incremental-кэш и рендер. Сборка мини-приложения из fence-блоков, песочница документа и файловая модель проекта живут в `LamoMLX/Chat/MiniApp`, их UI — в `Chat/Views/MiniApp`.

### Ключевые инварианты

- **MLX-состояние живёт только внутри actor `InferenceEngine`.** UI не трогает MLX-типы. Протокол, события и `ConversationTurn` не зависят от MLX — это позволяет подменять движок в preview и тестах.
- `stream` отдаёт `AsyncThrowingStream<InferenceEvent>`; события: `.reasoning`, `.text`, `.info(InferenceInfo)` (скорость, prompt/generated токены и `stopReason`), `.tool(ToolActivity)`. `ChatModel+Generation` коалесцирует чанки раз в 40 мс (80 мс для длинных ответов) и защищает состояние через `currentRunID`, чтобы завершившаяся старая задача не сбросила состояние новой. Прокрутку ведёт `ScrollPosition` + `onScrollGeometryChange` в `ContentView`: при старте ответа лента встаёт на начало ответа и удерживает его, пока пользователь не тронул прокрутку; явный возврат вниз снова следует за низом. `scrollTo` на каждый чанк не нужен.
- `InferenceEngine.load` идемпотентен: уже открытая сессия не перезагружается. `apply(settings:history:)` пересобирает `ChatSession` на тех же весах (новые параметры, KV-кэш и история) и бросает `.busy`, если идёт генерация. `unload()` обнуляет сессию и контейнер и обязательно вызывает `Memory.clearCache()` — без этого MLX не возвращает память GPU. Буферный кэш MLX общий для всех моделей и ограничен `MLXMemoryPolicy` (20 МБ на iOS, 1 ГБ на Mac); вызывайте `MLXMemoryPolicy.apply()` перед загрузкой любой новой MLX-модели. Без лимита индексация большого скана через EmbeddingGemma оставляла ~16 ГБ кэша.
- **Stop кооперативный.** `ChatModel.stop()` только отменяет task; `isGenerating`/`isStopping` сбрасывает сама задача в `finishStreaming`. Не сбрасывайте эти флаги вручную из UI.
- **История** — JSON в `Application Support/LamoMLX/conversations.json`, запись после каждого хода. Открытый чат реплеится в новую `ChatSession` через `ConversationTurn`; reasoning в контекст не попадает. Старый одиночный `conversation.json` мигрируется один раз. Название нового чата временное (`titleIsProvisional`): после первого ответа модель пишет короткое через `complete(UtilityRequest)`; прерванная попытка повторяется после следующего ответа, ручное переименование её отменяет.
- **Окно контекста чата.** `maxKVSize` даёт вращающийся KV-кэш, который при переполнении молча вытесняет начало — вместе с системным промптом. Поэтому чат сжимает себя сам (`ChatContextPlanner`, `ChatModel+Context`): перед ходом, если история + вопрос + резерв ответа превысят 85% окна, ранние ходы целиком (граница всегда на сообщении пользователя) уходят в пересказ, а остаток укладывается в 55%. Пересказ пишет та же модель (англ. задача в конце промпта, язык пересказа задан явно), он добавляется в системное сообщение через `sessionSettings`, хранимые настройки не меняются. `contextStartID`/`contextSummary` сохраняются с чатом. Любая пересборка сессии идёт через `sessionSettings(_:)` и `modelTurns(from:)` — не вызывайте `engine.apply/load` с полной историей напрямую. Оценка токенов калибруется по `InferenceInfo` (cached + prompt + generated) завершённого хода без инструментов. Проверка на реальной модели: `--chat-context-smoke-test`.
- **Сжатие длинного контекста.** Только для семейств с тяжёлым KV-кэшем (`ModelGeometry.benefitsFromKVCompression`: ≥ 20 КБ fp16 на токен в слоях полного внимания — MiniCPM5, Qwen3.5-4B, Spark-X2.6-4B, Nanbeige4.3; у LFM3, Qwen3.5-2B и Spark-1.7B экономия — десятки МБ, не стоит замедления decode). Флаг `GenerationSettings.compressLongContext` (по умолчанию true, переключатель виден только у этих семейств). Движок даёт TurboQuant `turbo8v3` с `compressionStart` = `KVCompression.startTokens` (4096): короткие чаты остаются fp16 и на полной скорости. Без `maxKVSize`/`capacity` — иначе MLX создаст несжимаемый `RotatingKVCache`; окно держит `ChatContextPlanner`. Проверка памяти (`GenerationMemoryBudget`) остаётся по fp16: пересобранная сессия делает prefill истории в fp16 и при конвертации держит обе копии. Блокнот и служебные запросы не сжимаются. Проверка на модели: `--chat-context-smoke-test` печатает реальный кэш после каждого хода (`LAMOMLX_CONTEXT_TOKENS=8192`, `LAMOMLX_KV_COMPRESSION=0` — fp16 для сравнения).
- **Правка и продолжение.** `beginEditing` возвращает сообщение пользователя в композер; отправка удаляет его и всё после и пересобирает сессию. `continueAnswer` дописывает ответ, оборванный по `.length`, в то же сообщение (служебный запрос в транскрипт не попадает, поэтому после него `sessionDirty`). Лишний `</think>` в ответе (LFM3 с выключенными рассуждениями) переносит текст до тега в reasoning (`moveStrayReasoning`).
- **Системная инструкция** непустого промпта заканчивается строкой `Current date: …` (английский, `PromptComposition.dateLine`).
- **Памяти нет.** Прежний пассивный архив (`LamoMLX/Memory`, инструмент `search_memory`, каталог `Skills`) удалён; `ChatModel.init` вызывает `ChatHistoryStore.removeLegacyMemoryArchive()`, который стирает оставшиеся `memory.sqlite*` и ключи `memorySettings.v1`/`memoryFlags.v1`. Не возвращайте инструмент, который модель сама решает вызывать для чтения архива: маленькие модели плохо выбирают момент вызова.
- **Вложения.** `ChatAttachment` хранит текст/код, фото и PDF. `ChatAttachmentProcessor` (nonisolated) читает файл, извлекает текстовый слой PDF через PDFKit, рендерит страницы без текста в `ChatImage` для vision-моделей и распознаёт их через Vision OCR (`ChatTextRecognizer`, ru/en, без скачивания весов; страница рендерится до 2600 px) для текстовых. Vision-модель получает пиксели, текстовая — распознанный текст; для OCR-фото `ChatAttachment.preview` — миниатюра только для UI, в промпт не идёт, а блок вложения прямо говорит модели, что доступен только текст. Содержимое файлов добавляется к промпту как данные, а не в `ChatMessage.text`; бюджет — `ChatModel.attachmentTextLimit(for:)`. `ChatImage.prepare` перекодирует в JPEG ≤ 1280 px с нормализованной EXIF-ориентацией. Старое поле `images` в истории только декодируется и мигрирует в `attachments`. Лимиты — 4 файла и 4 vision-изображения/страницы на сообщение.
- **Настройки.** `GenerationSettings` хранится в UserDefaults (`generationSettings.v1`), всегда прогоняется через `sanitized()`. Пустой `systemPrompt` означает отсутствие system message. Параметры генерации свои у каждого семейства (`FamilySettingsStore`, `generationSettings.byFamily.v1`): при смене семейства `applyVariant` сохраняет параметры старого и берёт сохранённые или рекомендованные для нового, системный промпт общий. `thinkingEnabled` (по умолчанию true, старые записи без ключа декодируются как true) уходит в шаблон через `ModelVariant.chatTemplateContext(thinking:)`; выключение всегда передаётся явно `enable_thinking: false`. Изменения применяются к живой сессии без перезагрузки весов — после закрытия настроек или по окончании текущего ответа. Сетевые инструменты и авто-чтение ссылок — отдельные ключи (`networkToolsEnabled.v1`, `autoReadLinksEnabled.v1`), провайдер поиска — `searchConfiguration.v1`; переключатели применяются к движку без перезагрузки модели.
- **Модели.** `ModelCatalog.variants` — статический список, собранный из семейств; `ModelLibrary` проверяет HF-кэш, качает файлы и удаляет их. Чат-модели и вспомогательные модели качаются через одну очередь (`DownloadTarget`, по одной за раз, отмена любой), перед стартом проверяется свободное место с запасом `ModelStorage.reserveBytes`; та же проверка стоит перед скачиванием первым сообщением в чате. Размер на диске — реальный (`allocatedBytes`, симлинки снапшотов не считаются). Удаляйте активную модель через `ChatModel.removeVariant`: он выгружает её и переключает чат на `fallbackVariant` (то же семейство → рекомендованная → самая маленькая). Вспомогательные модели скачиваются только по кнопке; их состояние слушает `NotebookController` через `library.observeCompanions` и после скачивания или удаления EmbeddingGemma пересчитывает векторы (`NotebookIngestor.refreshVectors`). Экран «Хранилище» (`Settings/Storage`) и «Блокноты» в настройках — единые точки управления. Полнота загрузки — наличие `config.json`, `tokenizer.json`, `tokenizer_config.json`, `model.safetensors` (для LFM3-VL ещё `optiq_vision.safetensors`). Окно контекста и оценка KV-кэша зависят от архитектуры семейства и не превышают обученный лимит. Семейство в UI узнаётся по аватару издателя с Hugging Face (`HFAvatarBadge`, кэш на диске, без сети — монограмма), своих иконок нет. `ModelFamily.author` по умолчанию берётся из `hfURL`; задавайте его явно, только если карточка лежит у перезаливщика вроде `mlx-community`.
- **Ускорители.** Выбор хранится по семействам (`DraftSelection`, `draftModels.v1`) и попадает в движок только через `sessionSettings` (`GenerationSettings.draftModelID` не сохраняется). Скачивание — по кнопке в карточке «Ускорение» на странице семейства, через общую очередь (`DownloadTarget.draft`); скачанный ускоритель включается сам. Ускоритель меняет только скорость: ошибка загрузки или нехватка памяти не ломает чат, а видна в `draftState()` и в карточке. Черновики всегда берут argmax, длина блока адаптивная — фиксированный блок на свободном тексте медленнее обычной генерации. С ускорителем работает сессия чата (и code mode, у него та же сессия); блокнот, звонок и служебные запросы идут через базовый контейнер.
- **Инструменты.** Модель получает `ToolSpec` для `web_search`, `open_link` и `get_weather`; `AgentToolPolicy` ограничивает 10 вызовов на ответ (4 поиска, 4 ссылки, 2 погоды). Без города `get_weather` берёт геопозицию через `DeviceLocation` (CoreLocation, кэш 10 минут), при отказе просит уточнить город. `AgentToolLoopGuard` запоминает сигнатуры вызовов в рамках ответа: повтор с теми же аргументами не ходит в сеть и получает первый результат с просьбой остановиться, второй повтор отклоняется. URL из сообщения читается автоматически и добавляется к промпту как данные. Внешние результаты помечаются `ContentTrust.externalData` и попадают в промпт только через `ToolDataBoundary` с одноразовым токеном; tool output не меняет system prompt, разрешения или политику выполнения. Найденные страницы сохраняются как `ToolSource` в `ToolActivity` и показываются под ответом.
- **Code mode — профиль, не второй движок.** Флаг `AgentRuntimeSettings` (`agentRuntime.v1`, default true) и липкий `ChatModel.agentMode` (`chat`/`code`, сохраняется в `StoredConversation.agentMode`) выбирают профиль; переключатель появляется в панели мини-приложения вместе с валидным HTML. В code mode промпт получает манифест и вопрос последним, доступны только файловые инструменты (`list_files`, `read_file`, `search_files`, `write_file`, `patch_file`); авто-чтение ссылки отключено, loop guard сетевых инструментов не применяется. Бюджет и read-before-write ведёт `AgentRunContext`. Правки идут в staging и коммитятся только после успешного непустого ответа с `stopReason != .length`; ручные правки конфликтных путей сохраняются, `agentRunNotice` показывает причину, `agentUndo` хранит снимок до последнего коммита в памяти.
- **Markdown.** `MarkdownParseCache` перепарсивает только «живой хвост» после последней пустой строки вне code fence. Не вызывайте полный `MarkdownParser.parse` на каждом стриминговом обновлении.

### Зависимости

Пакеты закреплены точными версиями и ревизиями: `ml-explore/mlx-swift-lm @ dd8fa1f` (upstream `main`; продукты `MLXLLM`, `MLXLMCommon`, `MLXVLM`, `MLXEmbedders`, `MLXRerankers`; LFM3-VL — `lfm3_vl`/`Lfm3VlProcessor` — пока есть только в `main`), `swift-transformers 1.4.0`, `swift-huggingface 1.0.2`, `mlx-swift 0.33.1`, `GRDB.swift 7.12.1`, `FluidAudio 0.18.7` (продукт `FluidAudio`, Apache 2.0; TTS Supertonic 3 на CoreML, веса `FluidInference/supertonic-3-coreml` под OpenRAIL-M; ASR Nemotron 3.5 Streaming Multilingual 0.6B на CoreML, веса `FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML`). Не обновляйте их «за компанию» — реализации моделей могут сломаться.

## Тесты

Тестовая цель `MarkdownParserTests` (папки по слоям: `AgentRuntime`, `Chat`, `Inference`, `Markdown`, `Notebook`, `Retrieval`) использует **Swift Testing** (`import Testing`, `@Test`, `#expect`), а не XCTest, и хостится в приложении. MLX inference, реальная загрузка EmbeddingGemma, reranker и OvisOCR3 и сетевые инструменты юнит-тестами не покрыты — для inference, блокнота и инструментов есть smoke-тесты выше.
