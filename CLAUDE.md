# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## О проекте

LamoMLX — нативное SwiftUI-приложение для iOS 27 и macOS 27 (Xcode 27), которое запускает небольшие LLM локально через MLX Swift. Каталог — девять семейств и ~30 MLX-квантизаций: LFM3 1.7B, LFM3-VL 2B, Qwen3.5-4B/2B (текст и изображения), MiniCPM5-1B/2B, Spark-X2.6-4B/1.7B, Nanbeige4.3-3B. Серверного бэкенда нет: веса скачиваются с Hugging Face в кэш, inference и история чатов остаются на устройстве. Пользовательские строки и README — на русском, комментарии в коде — на английском. UI-строки лежат в `LamoMLX/Resources/Localizable.xcstrings` (source `ru`, перевод `en`), строки Info.plist — в `InfoPlist.xcstrings`. Все служебные строки, которые видит только модель (описания инструментов, схемы, границы данных, промпты извлечения памяти), — тоже на английском; системная инструкция может быть на языке пользователя.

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

# память: SQLite/FTS5/очередь; эмбеддинги проверяются, если модель уже в кэше
LamoMLX.app/Contents/MacOS/LamoMLX --memory-smoke-test
# только скачать EmbeddingGemma
LamoMLX.app/Contents/MacOS/LamoMLX --memory-download-smoke
```

В DEBUG вариант модели выбирается через `LAMOMLX_VARIANT_ID` (например, `LiquidAI/LFM3-1.7B-MLX-8bit`); параметры smoke-генерации — `LAMOMLX_SMOKE_*`.

Замеры производительности и parity-check работают и в Release (`Diagnostics/PerfBench`):

```bash
LamoMLX.app/Contents/MacOS/LamoMLX --perf-bench - < perf-config.json   # sandbox: конфиг через stdin
LamoMLX.app/Contents/MacOS/LamoMLX --parity-check - --out swift.jsonl --max-tokens 512 < parity_prompts.jsonl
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

- **`LamoMLX/Chat/Views`** — экраны и их компоненты лежат рядом в фичевых папках: `Chat` (лента и композер), `Sidebar`, `Settings`, `Metrics`, `MiniApp`, `AgentWorkspace`. Общие каркасы и форматтеры — в `Common`, примитивы бренда — в `DesignSystem`, оболочка (`ContentView`, `DrawerShell`, диалоги) — в `Shell`. `ContentView` — корневой shell: на macOS сайдбар закреплён, на iOS выдвигается жестом; здесь же подключены CLI smoke-тесты и автоскролл.
- **`LamoMLX/Chat/Model`** — всё UI-состояние. `ChatModel.swift` хранит transcript, фазы, настройки, pending-состояния и `currentRunID`; поведение разнесено по `Extensions/`: `+Settings` (отложенное применение параметров), `+Lifecycle` (загрузка/выгрузка/смена модели), `+Generation` (стриминг, stop/retry), `+History` (открытие/удаление/сохранение чатов), `+MiniApp`, `+Preview` (DEBUG). Новые методы кладите в тематическое расширение, а не в базовый файл.
- **`LamoMLX/AgentRuntime`** — code mode как второй профиль единственного `InferenceEngine`, а не второй движок. `AgentRuntimeProfile` (режим, настройки, сессия), `Workspace/AgentWorkspace` (staging-копия), `Tools/` (файловые инструменты), `Coordination/AgentRunContext` (бюджеты, read-ledger, wall-clock) и `AgentRunResult` с коммитом/конфликтами, `AgentPromptBuilder` (манифест без содержимого файлов), `AgentRunPolicy`. UI workspace — `Chat/Views/AgentWorkspace`, точка входа — папка в `MiniAppProjectBar`.
- **`LamoMLX/Memory`** — пассивный долговременный архив. `MemoryController` (`@MainActor @Observable`, расширения по темам) — тонкий фасад для `ChatModel` и UI; чтение — `Retrieval/MemoryRetriever` (FTS5 + ровно один семантический канал), выбор канала — `MemoryEmbeddingRouter`, запись векторов — `Indexing/MemoryIndexer`, планирование LLM-извлечения — `Extraction/MemoryExtractionScheduler`. Хранилище — GRDB `memory.sqlite` (`Storage/`), FTS5, версионированные пространства эмбеддингов и `MemoryEmbeddingService` на `MLXEmbedders`. Отдельно ведётся индекс прошлых диалогов (`conversation_chunks`, `chunk_embeddings`, `conversation_index_state`), который пишется без LLM на каждый успешный ход.
- **`LamoMLX/Skills`** — встроенный каталог навыков и actor `SkillDiscovery` (гибридный поиск: семантический канал через общий `MemoryEmbeddingService` с порогом 0.30 и keyword-канал со стеммингом и синонимами; без EmbeddingGemma — keyword-only). Каталог не подключён к модели: инструментов `discover_skills`/`load_skill` нет.
- **`LamoMLX/Inference/Engine`** — `InferenceEngine` (единственный владелец MLX-контейнера и `ChatSession`; `+Loading`, `+Generation`, `+Perf`), протокол движка, события, настройки генерации, ходы диалога, энергопрофилирование и `PreviewInferenceEngine`. `PromptComposition` — единственный владелец сборки промпта: системная инструкция, схемы инструментов, история, вложения и граница внешних данных. Порядок фиксирован: стабильная сессия → история → вложения → прочитанная ссылка → вопрос последним, чтобы модель не искала запрос в середине данных. Его `breakdown` считает вклад каждого слоя в токенах и сверяет с окном контекста.
- **`LamoMLX/Inference/Models`** — каталог (`ModelCatalog` в `ModelVariant.swift`), проверка HF-кэша и загрузка (`ModelLibrary`), адаптеры Hugging Face. `ModelRuntimeSupport.registerIfNeeded()` до загрузки регистрирует то, чего нет в upstream: собственную архитектуру `spark2_5` (`Spark25Model.swift`) и chat conventions MiniCPM5 (у неё архитектура `llama`, но свои теги вызова инструментов и `<think>`).
- **`LamoMLX/Inference/Tools`** — реестр `AgentTools`, лимиты в `AgentToolPolicy`, сетевые проверки в `NetworkSafety`, реализации `web_search`, `open_link`, `get_weather` на публичных HTTP-эндпоинтах без API-ключей, а также локальный `search_memory` по пассивному архиву.
- **`LamoMLX/Chat/Markdown`** — собственный блочный парсер, inline-разметка, incremental-кэш и рендер. Сборка мини-приложения из fence-блоков, песочница документа и файловая модель проекта живут в `LamoMLX/Chat/MiniApp`, их UI — в `Chat/Views/MiniApp`.

### Ключевые инварианты

- **MLX-состояние живёт только внутри actor `InferenceEngine`.** UI не трогает MLX-типы. Протокол, события и `ConversationTurn` не зависят от MLX — это позволяет подменять движок в preview и тестах.
- `stream` отдаёт `AsyncThrowingStream<InferenceEvent>`; события: `.reasoning`, `.text`, `.info(InferenceInfo)` (скорость, prompt/generated токены и `stopReason`), `.tool(ToolActivity)`. `ChatModel+Generation` коалесцирует чанки раз в 40 мс (80 мс для длинных ответов) и защищает состояние через `currentRunID`, чтобы завершившаяся старая задача не сбросила состояние новой. Прокрутку ведёт `ScrollPosition` + `onScrollGeometryChange` в `ContentView`: при старте ответа лента встаёт на начало ответа и удерживает его, пока пользователь не тронул прокрутку; явный возврат вниз снова следует за низом. `scrollTo` на каждый чанк не нужен.
- `InferenceEngine.load` идемпотентен: уже открытая сессия не перезагружается. `apply(settings:history:)` пересобирает `ChatSession` на тех же весах (новые параметры, KV-кэш и история) и бросает `.busy`, если идёт генерация. `unload()` обнуляет сессию и контейнер и обязательно вызывает `Memory.clearCache()` — без этого MLX не возвращает память GPU.
- **Stop кооперативный.** `ChatModel.stop()` только отменяет task; `isGenerating`/`isStopping` сбрасывает сама задача в `finishStreaming`. Не сбрасывайте эти флаги вручную из UI.
- **История** — JSON в `Application Support/LamoMLX/conversations.json`, запись после каждого хода. Открытый чат реплеится в новую `ChatSession` через `ConversationTurn`; reasoning в контекст не попадает. Старый одиночный `conversation.json` мигрируется один раз.
- **Память — пассивный архив, в промпт не попадает.** Слоя памяти в `PromptComposition` нет. Удаление чата убирает его фрагменты, источники и факты без оставшихся источников; «Очистить всё» очищает базу памяти. Семантический канал — EmbeddingGemma 2; если она не скачана, `NaturalLanguageEmbedder` строит запасной индекс системными моделями по скриптам (Latin/Cyrillic/CJK), а без ассетов остаётся FTS5. При скачанной Gemma NL не используется вообще — даже когда веса выгружены.
- **Запись памяти.** После успешного ответа `finishStreaming` вызывает `MemoryController.indexTurn` (последняя пара «пользователь + ассистент» → `conversation_chunks`, FTS5, `chunk_embeddings`) и `enqueueExtraction` (до пяти фактов в отдельной временной `ChatSession` через `complete(prompt:maxTokens:)`, чувствительные категории отбрасывает `MemoryPrivacyFilter`). Extraction не трогает основной transcript. Backfill индекса читает `ChatHistoryStore`; курсор — `conversation_index_state.processed_count`.
- **Чтение памяти — только инструмент `search_memory`.** `MemoryController.search` → `MemoryRetriever`: факты и фрагменты вместе, FTS5 плюс косинус одного канала (Gemma, если готова, иначе NL при отсутствии чекпойнта). `MemoryEmbeddingRouter` не смешивает провайдеров, модели и размерности. `ChatModel` передаёт движку замыкание `MemorySearchProvider` только при доступной базе, поэтому `InferenceEngine` базу не открывает. Поиск не загружает Gemma во время генерации: если она скачана, но не готова, отвечает keyword-канал. `MemorySearchDiagnostics` фиксирует режим и число кандидатов.
- **Эмбеддинги не смещаются.** Пространство задаётся `(provider, modelID, dim, version)`. Active-пространство переключается атомарно только после полной индексации активных воспоминаний; старые векторы читаемы до этого. NL-пространства — по одному active на скрипт-модель, никогда не смешиваются с Gemma. Вектор и документ хранят FNV-1a `content_hash`; после правки текста старый вектор исключается из чтения, пока `MemoryIndexer` его не заменит. Пустой hash у старых строк считается валидным, чтобы миграция не запускала полную переиндексацию.
- **Вложения.** `ChatAttachment` хранит текст/код, фото и PDF. `ChatAttachmentProcessor` (nonisolated) читает файл, извлекает текстовый слой PDF через PDFKit, рендерит страницы без текста в `ChatImage` для vision-моделей и распознаёт их через Vision OCR (`ChatTextRecognizer`, ru/en, без скачивания весов; страница рендерится до 2600 px) для текстовых. Vision-модель получает пиксели, текстовая — распознанный текст; для OCR-фото `ChatAttachment.preview` — миниатюра только для UI, в промпт не идёт, а блок вложения прямо говорит модели, что доступен только текст. Содержимое файлов добавляется к промпту как данные, а не в `ChatMessage.text`; бюджет — `ChatModel.attachmentTextLimit(for:)`. `ChatImage.prepare` перекодирует в JPEG ≤ 1280 px с нормализованной EXIF-ориентацией. Старое поле `images` в истории только декодируется и мигрирует в `attachments`. Лимиты — 4 файла и 4 vision-изображения/страницы на сообщение.
- **Настройки.** `GenerationSettings` хранится в UserDefaults (`generationSettings.v1`), всегда прогоняется через `sanitized()`. Пустой `systemPrompt` означает отсутствие system message. Изменения применяются к живой сессии без перезагрузки весов — после закрытия настроек или по окончании текущего ответа. Сетевые инструменты и авто-чтение ссылок — отдельные ключи (`networkToolsEnabled.v1`, `autoReadLinksEnabled.v1`), провайдер поиска — `searchConfiguration.v1`; переключатели применяются к движку без перезагрузки модели.
- **Модели.** `ModelCatalog.variants` — статический список, собранный из семейств; `ModelLibrary` только проверяет HF-кэш и качает файлы. Полнота загрузки — наличие `config.json`, `tokenizer.json`, `tokenizer_config.json`, `model.safetensors` (для LFM3-VL ещё `optiq_vision.safetensors`). Окно контекста и оценка KV-кэша зависят от архитектуры семейства и не превышают обученный лимит. Семейство в UI узнаётся по аватару издателя с Hugging Face (`HFAvatarBadge`, кэш на диске, без сети — монограмма), своих иконок нет. `ModelFamily.author` по умолчанию берётся из `hfURL`; задавайте его явно, только если карточка лежит у перезаливщика вроде `mlx-community`.
- **Инструменты.** Модель получает `ToolSpec` для `web_search`, `open_link`, `get_weather` и `search_memory`; `AgentToolPolicy` ограничивает 10 вызовов на ответ (4 поиска, 4 ссылки, 2 погоды, 2 памяти). `search_memory` получает провайдер через `InferenceEngine.stream(turn:images:memorySearch:)`; у протокола есть default-реализация без провайдера для тестовых даблов. Запрос без содержательных слов отсекается в `MemorySearchTool` ещё до базы. Без города `get_weather` берёт геопозицию через `DeviceLocation` (CoreLocation, кэш 10 минут), при отказе просит уточнить город. `AgentToolLoopGuard` запоминает сигнатуры вызовов в рамках ответа: повтор с теми же аргументами не ходит в сеть и получает первый результат с просьбой остановиться, второй повтор отклоняется. URL из сообщения читается автоматически и добавляется к промпту как данные. Внешние результаты помечаются `ContentTrust.externalData` и попадают в промпт только через `ToolDataBoundary` с одноразовым токеном; tool output не меняет system prompt, разрешения или политику выполнения. Найденные страницы сохраняются как `ToolSource` в `ToolActivity` и показываются под ответом.
- **Code mode — профиль, не второй движок.** Флаг `AgentRuntimeSettings` (`agentRuntime.v1`, default true) и липкий `ChatModel.agentMode` (`chat`/`code`, сохраняется в `StoredConversation.agentMode`) выбирают профиль; переключатель появляется в панели мини-приложения вместе с валидным HTML. В code mode промпт получает манифест и вопрос последним, доступны только файловые инструменты (`list_files`, `read_file`, `search_files`, `write_file`, `patch_file`); авто-чтение ссылки отключено, loop guard сетевых инструментов не применяется. Бюджет и read-before-write ведёт `AgentRunContext`. Правки идут в staging и коммитятся только после успешного непустого ответа с `stopReason != .length`; ручные правки конфликтных путей сохраняются, `agentRunNotice` показывает причину, `agentUndo` хранит снимок до последнего коммита в памяти.
- **Markdown.** `MarkdownParseCache` перепарсивает только «живой хвост» после последней пустой строки вне code fence. Не вызывайте полный `MarkdownParser.parse` на каждом стриминговом обновлении.

### Зависимости

Пакеты закреплены точными версиями и ревизиями: `ml-explore/mlx-swift-lm @ dd8fa1f` (upstream `main`; продукты `MLXLLM`, `MLXLMCommon`, `MLXVLM`, `MLXEmbedders`; LFM3-VL — `lfm3_vl`/`Lfm3VlProcessor` — пока есть только в `main`), `swift-transformers 1.4.0`, `swift-huggingface 1.0.2`, `mlx-swift 0.33.1`, `GRDB.swift 7.12.1`. Не обновляйте их «за компанию» — реализации моделей могут сломаться.

## Тесты

Тестовая цель `MarkdownParserTests` (папки по слоям: `AgentRuntime`, `Chat`, `Inference`, `Markdown`, `Memory`, `Skills`) использует **Swift Testing** (`import Testing`, `@Test`, `#expect`), а не XCTest, и хостится в приложении. MLX inference, реальная загрузка EmbeddingGemma и сетевые инструменты юнит-тестами не покрыты — для них есть smoke-тесты выше; embedding-ветка `--memory-smoke-test` выполняется только при уже скачанной модели.
