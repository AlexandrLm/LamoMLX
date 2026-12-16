# CLAUDE.md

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

В Xcode это `Product → Test` (⌘U). Линтера нет; CI (`.github/workflows/ci.yml`) собирает macOS и iOS Simulator и гоняет `MarkdownParserTests` на macOS.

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

## Архитектура

Поток управления: SwiftUI Views → `ChatModel` (`@MainActor`, `@Observable`) → `InferenceEngineProtocol` → actor `InferenceEngine` → MLXLLM/MLXVLM.

### Слои

- **`LamoMLX/Chat/Views`** — экраны и их компоненты лежат рядом в фичевых папках: `Chat` (лента и композер), `Sidebar`, `Settings`, `Memory`, `Metrics`, `Benchmark`, `MiniApp`, `AgentWorkspace`. Общие каркасы и форматтеры — в `Common`, примитивы бренда — в `DesignSystem`, оболочка (`ContentView`, `DrawerShell`, диалоги) — в `Shell`. `ContentView` — корневой shell: на macOS сайдбар закреплён, на iOS выдвигается жестом; здесь же подключены CLI smoke-тесты и автоскролл.
- **`LamoMLX/Chat/Model`** — всё UI-состояние. `ChatModel.swift` хранит transcript, фазы, настройки, pending-состояния и `currentRunID`; поведение разнесено по расширениям: `+Settings` (отложенное применение параметров), `+Lifecycle` (загрузка/выгрузка/смена модели), `+Generation` (стриминг, stop/retry), `+History` (открытие/удаление/сохранение чатов), `+Preview` (DEBUG). Новые методы кладите в тематическое расширение, а не в базовый файл.
- **`LamoMLX/AgentRuntime`** — code mode как второй профиль единственного `InferenceEngine`, а не второй движок. Здесь `AgentMode`, `AgentRuntimeSession`/`AgentRuntimeProfile`, `AgentWorkspace` (staging-копия), `AgentFileToolSet`, `AgentRunContext` (бюджеты, read-ledger, wall-clock), `AgentPromptBuilder` (манифест без содержимого файлов) и `AgentRunResult` с коммитом/конфликтами. UI workspace — `Chat/Views/AgentWorkspace`, точка входа — папка в `MiniAppProjectBar`.
- **`LamoMLX/Memory`** — пассивный долговременный архив. `MemoryController` (`@MainActor @Observable`) — тонкий фасад для `ChatModel` и UI; чтение вынесено в `MemoryRetriever` (FTS5 + ровно один семантический канал), выбор канала — в `MemoryEmbeddingRouter`, запись векторов — в `MemoryIndexer`, планирование LLM-извлечения — в `MemoryExtractionScheduler`, снимок состояния — в `MemoryHealth`. Хранилище — GRDB `memory.sqlite`, FTS5, версионированные пространства эмбеддингов и `MemoryEmbeddingService` на `MLXEmbedders`; извлечение и privacy filter остаются отдельными слоями. Отдельно ведётся индекс прошлых диалогов (`conversation_chunks`, `chunk_embeddings`, `conversation_index_state`), который пишется без LLM на каждый успешный ход. Память всегда включена и в промпт не попадает; UI — `SettingsMemoryView`, `MemoryListView`, `MemoryDetailView`, `MemoryPrivacyView`.
- **`LamoMLX/Skills`** — встроенный каталог из 20 навыков (`SkillMetadata`/`SkillDefinition`) и actor `SkillDiscovery`. Поиск гибридный: семантический канал через общий `MemoryEmbeddingService` с порогом релевантности памяти (0.30) и keyword-канал с нормализацией, лёгким стеммингом и синонимами; без скачанной EmbeddingGemma 2 остаётся keyword-only, точное совпадение id/имени всегда первое, векторы документов кэшируются single-flight. Каталог не подключён к модели: инструменты `discover_skills`/`load_skill` удалены.
- **`LamoMLX/Inference/Engine`** — `InferenceEngine` (единственный владелец MLX-контейнера и `ChatSession`), протокол движка, события, настройки генерации, ходы диалога и энергопрофилирование. `PromptComposition` — единственный владелец сборки промпта: системная инструкция, схемы инструментов, история, вложения и граница внешних данных. Порядок фиксирован: стабильная сессия → история → вложения → прочитанная ссылка → вопрос последним, чтобы модель не искала запрос в середине данных. Его `breakdown` считает вклад каждого слоя в токенах и сверяет с окном контекста.
- **`LamoMLX/Inference/Models`** — каталог вариантов, проверка HF-кэша, загрузка весов и адаптеры Hugging Face.
- **`LamoMLX/Inference/Benchmark`** — набор заданий, скоринг и прогон бенчмарка.
- **`LamoMLX/Inference/Tools`** — реестр `AgentTools` и реализации `web_search`, `open_link`, `get_weather` на публичных HTTP-эндпоинтах без API-ключей, а также локальный `search_memory` по пассивному архиву. Если город не назван, `get_weather` берёт текущую геопозицию через `DeviceLocation` (CoreLocation, кэш на 10 минут).
- **`LamoMLX/Chat/Markdown`** — собственный блочный парсер, inline-разметка, incremental-кэш и рендер. Сборка мини-приложения из fence-блоков, песочница документа и файловая модель проекта живут в `LamoMLX/Chat/MiniApp`, их UI — в `Chat/Views/MiniApp`.

### Ключевые инварианты

- **MLX-состояние живёт только внутри actor `InferenceEngine`.** UI не трогает MLX-типы. Протокол, события и `ConversationTurn` не зависят от MLX — это позволяет подменять движок в preview, тестах и бенчмарке.
- `stream` отдаёт `AsyncThrowingStream<InferenceEvent>`; события: `.reasoning`, `.text`, `.info(InferenceInfo)` (скорость, prompt/generated токены и `stopReason`), `.tool(ToolActivity)`. `ChatModel.startGeneration` коалесцирует чанки раз в 40 мс и защищает состояние через `currentRunID`, чтобы завершившаяся старая задача не сбросила состояние новой. Прокрутку ведёт `ScrollPosition` + `onScrollGeometryChange` в `ContentView`: при старте ответа лента встаёт на начало ответа и удерживает его, пока пользователь не тронул прокрутку; явный возврат вниз снова следует за низом. `scrollTick` и `scrollTo` на каждый чанк не нужны.
- `InferenceEngine.load` идемпотентен: уже открытая сессия не перезагружается. `apply(settings:history:)` пересобирает `ChatSession` на тех же весах (новые параметры, KV-кэш и история) и бросает `.busy`, если идёт генерация. `unload()` обнуляет сессию и контейнер и обязательно вызывает `Memory.clearCache()` — без этого MLX не возвращает память GPU.
- **Stop кооперативный.** `ChatModel.stop()` только отменяет task; `isGenerating`/`isStopping` сбрасывает сама задача в `finishStreaming`. Не сбрасывайте эти флаги вручную из UI.
- **История** — JSON в `Application Support/LamoMLX/conversations.json`, запись после каждого хода. Открытый чат реплеится в новую `ChatSession` через `ConversationTurn`; reasoning в контекст не попадает (модельные шаблоны всё равно вырезают старые мысли). Старый одиночный `conversation.json` мигрируется один раз.
- **Память — пассивный архив.** История остаётся JSON; воспоминания, источники, векторы, фрагменты диалогов и очередь задач лежат в `memory.sqlite` через GRDB (`DatabaseMigrator`, FTS5, `DatabaseQueue`). Память всегда включена и никогда не добавляет блок в промпт: слоя памяти в `PromptComposition` больше нет. Удаление чата убирает его фрагменты, источники и факты, у которых после удаления не осталось источников. «Очистить всё» очищает базу памяти. Семантический канал — EmbeddingGemma 2; если она не скачана, `NaturalLanguageEmbedder` строит запасной индекс системными моделями по скриптам (Latin/Cyrillic/CJK), а без ассетов остаётся FTS5. При скачанной Gemma NL не используется вообще — даже когда веса выгружены.
- **Индекс диалогов пишется без LLM.** `ChatModel.finishStreaming` после успешного ответа вызывает `MemoryController.indexTurn`: последняя пара «пользователь + ассистент» сохраняется в `conversation_chunks`, FTS5 и `chunk_embeddings` (Gemma и NL-fallback). Backfill читает `ChatHistoryStore` и индексирует все чаты; курсор — `conversation_index_state.processed_count`.
- **Факты тоже только сохраняются.** `enqueueExtraction` после успешного ответа выделяет до пяти кандидатов в отдельной временной `ChatSession` через `complete(prompt:maxTokens:)`, отбрасывает чувствительные категории и пишет строки с эмбеддингами. Extraction не трогает основной transcript и не влияет на следующий промпт.
- **Поиск — единственное чтение памяти.** `MemoryController.search` делегирует в `MemoryRetriever`, который ищет факты и фрагменты диалогов вместе (FTS5 плюс косинус одного выбранного канала: Gemma, если она готова, иначе NL при отсутствии чекпойнта) и вызывается только инструментом `search_memory`. `MemoryEmbeddingRouter` не смешивает провайдеров, модели и размерности. `ChatModel` передаёт движку замыкание `MemorySearchProvider` только при доступной базе, поэтому `InferenceEngine` не открывает базу. Результаты попадают в промпт под маркером внешних данных; поиск не загружает Gemma во время генерации — если Gemma скачана, но не готова, отвечает keyword-канал; NL-fallback включается только при отсутствии чекпойнта. `MemorySearchDiagnostics` фиксирует режим, число кандидатов и выбранных результатов.
- **Эмбеддинги не смещаются.** Пространство задаётся `(provider, modelID, dim, version)`. Active-пространство переключается атомарно только после полной индексации активных воспоминаний; старые векторы остаются читаемыми до этого. NL-пространства живут по одному active на каждый скрипт-модель и никогда не смешиваются с Gemma. Вектор и документ хранят FNV-1a `content_hash`; после правки текста старый вектор исключается из чтения и попадает в missing, пока `MemoryIndexer` его не заменит. Пустой hash у старых строк считается валидным, поэтому миграция не запускает полную переиндексацию.
- **Приватность.** Автоизвлечение отбрасывает чувствительные категории (`MemoryPrivacyFilter`). Per-chat override и команды «Запомни/Забудь/Что ты помнишь/Очисти» удалены: управление памятью живёт в настройках, а доступ к архиву появится у отдельного инструмента.
- **Вложения.** `ChatAttachment` хранит текст/код, фото и PDF. `ChatAttachmentProcessor` (nonisolated) читает выбранный файл, извлекает текстовый слой PDF через PDFKit, рендерит страницы без текста в `ChatImage` для VL и распознаёт их через Vision OCR для текстовых вариантов; `ChatTextRecognizer` использует `RecognizeTextRequest` для фото (построчно) и `RecognizeDocumentsRequest` для страниц PDF (с абзацами и строками таблиц), явно задаёт ru/en и не скачивает веса. Для OCR страница рендерится до 2600 px, а не только в 2×. Текст/код принимают все варианты; фото (включая снимок с камеры на iOS) и PDF доступны всем — VL получает пиксели, текстовая модель — распознанный текст. Для OCR-фото `ChatAttachment.preview` хранит отдельную миниатюру только для чата и композера: в `visionImages` и промпт она не попадает, а блок вложения прямо говорит модели, что снимок был приложен, но доступен только его текст. Содержимое файлов добавляется к промпту как данные, а не в `ChatMessage.text`; бюджет текста задаёт `ChatModel.attachmentTextLimit(for:)`. `ChatImage.prepare` перекодирует вход в JPEG ≤ 1280 px с нормализованной EXIF-ориентацией. История хранит `StoredChatMessage.attachments`; старое поле `images` только декодируется и мигрирует в attachments при открытии. Лимиты — 4 файла и 4 vision-изображения/страницы на сообщение.
- **Настройки.** `GenerationSettings` хранится в UserDefaults (`generationSettings.v1`), всегда прогоняется через `sanitized()`. Пустой `systemPrompt` означает отсутствие system message. Изменения применяются к живой сессии без перезагрузки весов — после закрытия настроек или по окончании текущего ответа. Сетевые инструменты и авто-чтение ссылок хранятся отдельно (`networkToolsEnabled.v1`, `autoReadLinksEnabled.v1`), провайдер поиска — в `searchConfiguration.v1`; переключатели применяются к движку без перезагрузки модели.
- **Модели.** `ModelCatalog.variants` — статический список; `ModelLibrary` только проверяет HF-кэш и качает файлы. Полнота загрузки определяется наличием `config.json`, `tokenizer.json`, `tokenizer_config.json`, `model.safetensors` (для VL ещё `optiq_vision.safetensors`). Семейство в UI узнаётся по аватару издателя с Hugging Face (`HFAvatarBadge`, кэш на диске, без сети — цветная монограмма), своих иконок у семейств нет. `ModelFamily.author` по умолчанию берётся из `hfURL` (`huggingface.co/<author>/<model>`); задавайте его явно, только если карточка лежит у перезаливщика вроде `mlx-community`.
- **Инструменты.** Модель получает `ToolSpec` для `web_search`, `open_link`, `get_weather` и `search_memory`; движок ограничивает 10 вызовов на один ответ (4 поиска, 4 ссылки, 2 погоды, 2 памяти). Инструменты истории, документов, OCR, напоминаний и навыков, а также `AgentToolContext` удалены. `search_memory` получает провайдер через `InferenceEngine.stream(turn:images:memorySearch:)`; протокол имеет default-реализацию без провайдера для тестовых даблов, а недоступный провайдер возвращает обычное сообщение без обёртки внешних данных. Когда провайдер привязан, `PromptComposition` ставит перед вопросом `memoryToolHint`: искать архив только при запросах о прошлом, проектах, людях и предпочтениях, не спрашивая разрешения; приветствия, small talk и вопросы о самой модели поиск не вызывают (запрос без содержательных слов отсекается в `MemorySearchTool` ещё до базы). Содержимое памяти в промпт не попадает. Если в аргументах нет города, `get_weather` берёт текущую геопозицию (`DeviceLocation`, CoreLocation, фикс кэшируется на 10 минут, точность до километра); при отказе в доступе возвращает просьбу уточнить город. `AgentToolLoopGuard` запоминает сигнатуры вызовов в рамках ответа: повтор с теми же аргументами не ходит в сеть, получает первый результат и просьбу остановиться, а второй повтор отклоняется. URL из сообщения читается автоматически и добавляется к промпту как данные. Внешние результаты (`web_search`, `open_link`, `get_weather`, `search_memory`) помечаются `ContentTrust.externalData` и попадают в промпт только через `ToolDataBoundary` с одноразовым токеном; tool output не меняет system prompt, разрешения или политику выполнения. Найденные страницы сохраняются как `ToolSource` в `ToolActivity` и показываются под ответом.
- **Агентский code mode — профиль, не второй движок.** Флаг `AgentRuntimeSettings` (`agentRuntime.v1`, default true) и липкий `ChatModel.agentMode` (`chat`/`code`, сохраняется в `StoredConversation.agentMode`) выбирают профиль; переключатель режима живёт в панели мини-приложения и появляется вместе с валидным HTML. В code mode промпт получает манифест и вопрос последним, доступны только файловые инструменты (`list_files`, `read_file`, `search_files`, `write_file`, `patch_file`); `memoryToolHint` и авто-чтение ссылки отключены. Бюджет и read-before-write ведёт `AgentRunContext`, loop guard сетевых инструментов не применяется. Правки идут в staging и коммитятся только после успешного непустого ответа с `stopReason != .length`; ручные правки конфликтных путей сохраняются, `agentRunNotice` показывает причину, `agentUndo` хранит снимок до последнего коммита в памяти.
- **Бенчмарк** использует отдельный `InferenceEngine`, грузит и выгружает модели по одной. Suite 2.0 — 24 проверяемых задания по восьми категориям, затем прогрев, 3 замера короткого ответа и 2 на длинном контексте. Раннер считает медиану и p90 для TTFT и decode-скорости (decode без prefill), разброс, пик активной памяти, энергию и время загрузки. `BenchmarkSuite.version` нужно поднимать при изменении кейсов или протокола, иначе старые результаты станут несравнимы. Результаты хранятся в `benchmarks.json` с ключом «модель + устройство»: повторный запуск заменяет только эту модель на этом устройстве, а экран по умолчанию пропускает уже измеренные. Проверка ответов — `BenchmarkScoring`.
- **Markdown.** `MarkdownParseCache` перепарсивает только «живой хвост» после последней пустой строки вне code fence. Не вызывайте полный `MarkdownParser.parse` на каждом стриминговом обновлении.

### Зависимости

Пакеты закреплены точными версиями и ревизиями: `ml-explore/mlx-swift-lm @ dd8fa1f` (upstream `main`; продукты `MLXLLM`, `MLXLMCommon`, `MLXVLM`, `MLXEmbedders`; текстовая LFM3 уже в релизе 3.33.0, LFM3-VL пока только в `main`), `swift-transformers 1.4.0`, `swift-huggingface 1.0.2`, `mlx-swift 0.33.1`, `GRDB.swift 7.12.1`. Не обновляйте их «за компанию» — реализация LFM3 может сломаться. LFM3-VL (`lfm3_vl` и процессор `Lfm3VlProcessor`) берётся из upstream `MLXVLM` через `VLMModelFactory.shared`.

## Тесты

`MarkdownParserTests` использует **Swift Testing** (`import Testing`, `@Test`, `#expect`), а не XCTest. Тестовая цель хостится в приложении. Покрыты Markdown, `BenchmarkScoring` и инварианты suite, `GenerationSettings`, `ChatHistoryStore`, `ChatImage`, `ChatAttachment` (форматы, обрезка текста, PDF-страницы, OCR, prompt-блоки), а также память: `MemoryStore`, миграции и карантин, FTS5, пространства эмбеддингов, извлечение и privacy filter, дедупликация, индекс прошлых диалогов (chunk builder, FTS, embeddings, backfill), `MemoryController` и поиск, content hash и stale-векторы, `MemoryExtractionScheduler`, retrieval-диагностика и evaluation-набор `MemoryRetrievalEvaluationTests`, `NaturalLanguageEmbedder` (языковая маршрутизация, pooling, центровка, отдельные active-пространства), Skills: гибридное ранжирование с порогом, точное совпадение, стемминг, fallback без чекпойнта, single-flight кэш документов и повтор после сбоя, а также инварианты каталога и находимость каждого навыка, а также контракты схем и границы недоверенных данных (`ToolContractTests`, `ToolDataBoundaryTests`) и `AgentRuntime`: workspace/пути/лимиты, файловые инструменты, манифест, бюджеты и staging/commit, изменения и конфликты, режим и undo в `ChatModel`. MLX inference, реальная загрузка EmbeddingGemma и сетевые инструменты юнит-тестами не покрыты — для них есть smoke-тесты выше; embedding-ветка `--memory-smoke-test` выполняется только при уже скачанной модели.
