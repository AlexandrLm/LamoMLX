# TODO для агента: LamoMLX Memory v2 


Документы в `docs/`:
- `AGENT_RECON.md` — реальный код. В каждой задаче указано, какие разделы читать (`§3.8` и т. п.).
- `MEMORY_ARCHITECTURE_PROPOSAL.md` — проект v2 (зачем и почему).

Ветка: `memory-v2`. Статус задач: `[ ]` не начата, `[x]` сделана, `[?]` вопрос в `docs/AGENT_QUESTIONS.md`.

---

## 0. Правила (читать перед каждой задачей)

### 0.1. Команды (проверены разведкой)
```
# сборка (macOS)
xcodebuild build -project LamoMLX.xcodeproj -scheme LamoMLX -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO

# все тесты (на старте проходят 422 теста в 63 сьютах)
xcodebuild test -project LamoMLX.xcodeproj -scheme LamoMLX -destination 'platform=macOS' \
  -only-testing:MarkdownParserTests CODE_SIGNING_ALLOWED=NO

# один сьют
xcodebuild test ... -only-testing:MarkdownParserTests/<ИмяСьюта> CODE_SIGNING_ALLOWED=NO
```
Без `CODE_SIGNING_ALLOWED=NO` тесты падают на подписи, это не ошибка кода. После каждой задачи число прошедших тестов не должно уменьшиться (новые тесты добавляются сверху).

### 0.2. Особенности проекта (иначе не соберётся)
- `SWIFT_VERSION = 6.0`, **`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`**. Значит, любой новый тип по умолчанию изолирован на главном акторе. Чистая логика (стеммер, редактор, построители запросов, конфиги, ранжирование) **объявляется `nonisolated`**: `nonisolated enum X`, `nonisolated struct Y: Sendable`. Смотри образец: `nonisolated enum MemoryFTS`.
- Доступ к БД только через `actor MemoryStore` (новые методы — в `MemoryStore+<Тема>.swift` как `extension MemoryStore`). `MemoryController`, `MemoryRetriever`, `MemoryIndexer`, `MemoryEmbeddingRouter` — `@MainActor`.
- Не глушить конкурентность через `@unchecked Sendable` / `nonisolated(unsafe)`.
- Тесты: **Swift Testing** (`import Testing`, `@Test`, `#expect`), каталог `MarkdownParserTests/Memory/` (12 файлов). Перед новым тестом открой соседний тест памяти и скопируй его шапку (`@testable import`, `@MainActor` где нужно). Тестовое хранилище: `MemoryStore.inMemory()`.
- Новые тест-файлы кладутся в существующий таргет `MarkdownParserTests`. **Не создавать новых таргетов и не править `project.pbxproj` вручную**, кроме случая, когда Xcode не подхватывает новые файлы (проверь после первого добавленного файла; если не подхватил, запиши вопрос и остановись).
- Миграции: только добавлять в `MemoryMigrations.migrator` после `v4`, идентификаторы `v5`, `v6`, … (по одному на задачу, указаны в задачах), каждая идемпотентна (`IF NOT EXISTS`, проверка колонок через `PRAGMA table_info`). Существующие миграции не менять. **Перед первой миграцией** прочитай `MemoryDatabase.init(directory:)` (стр. 24–60): там есть проверка «схема завершена» и `PRAGMA user_version`. Если она сравнивает `user_version` с константой, обнови константу и ставь `PRAGMA user_version = N` в конце каждой новой миграции, как делают `v1`–`v4`.
- Пользовательские строки — на русском; код, идентификаторы, комментарии, коммиты — английский.

### 0.3. Жёсткие запреты
- Не менять существующие миграции, не делать `DROP TABLE` / `DROP` существующих таблиц и FTS (старые таблицы остаются до отдельного решения пользователя).
- Не трогать `conversations.json` и `ChatHistoryStore`.
- Не добавлять SPM-зависимости, сеть, телеметрию, SQLCipher.
- Не запускать inference на iOS Simulator.
- Не выдумывать API: каждый символ перед использованием найди через `grep -rn "<имя>" LamoMLX/ MarkdownParserTests/`.
- Не менять ожидания существующих тестов, чтобы они прошли. Если тест устарел из-за осознанного изменения поведения, объясни в `AGENT_NOTES.md` и поправь минимально.
- Не коммитить в `main`.

### 0.4. Порядок работы
1. Одна задача за раз. Читай «Читать» и «Файлы». Делай. Собери, прогони тесты. Отметь `[x]`. Один коммит: `memory: T1.3 redact chunk text`.
2. Перед правкой строки, на которую ссылается задача, открой файл: номера строк в `AGENT_RECON.md` могли сдвинуться.
3. Застрял: максимум две попытки починить одну ошибку. Потом запись в `docs/AGENT_QUESTIONS.md` (ID задачи, что неясно, что нашёл), статус `[?]`, переход к следующей независимой задаче.
4. После каждой задачи добавь запись в `docs/AGENT_NOTES.md` по шаблону внизу.
5. Задачи с **STOP** завершаются отчётом пользователю.

### 0.5. Флаги
Один тип: `nonisolated struct MemoryFeatureFlags: Codable, Sendable` с `static var current` (чтение из `UserDefaults`, ключ `memoryFlags.v1`, `decodeIfPresent` для отсутствующих полей = `false`). Поля добавляются задачами: `ftsV2Read`, `retrievalV2`. Флаги по умолчанию выключены до результата eval.

---

## Фаза 0. Измерения (baseline)

### [x] T0.1. Разведка
Сделана: `docs/AGENT_RECON.md`. Дополнительно ничего не делать.

### [x] T0.2. Каркас eval в тестовом таргете
- **Читать:** RECON §1.5, §3.8, §3.10, §3.22–§3.23.
- **Файлы:** `MarkdownParserTests/Memory/Eval/EvalSupport.swift`, `EvalReport.swift`, `EvalSmokeTests.swift`.
- **Сделать:**
  1. `nonisolated struct EvalReport: Codable` с полями `date: String`, `gitCommit: String`, `suite: String`, `metrics: [String: Double]`, `failures: [String]`.
  2. Загрузка наборов `*.jsonl`. **Сначала попробуй** читать файлы рядом с исходником через `#filePath` (подняться до каталога с `LamoMLX.xcodeproj`, затем `MarkdownParserTests/Memory/Eval/Fixtures/`). Хостовые macOS-тесты могут быть в песочнице: если чтение или запись в каталог репозитория даёт «Operation not permitted», переключись на запасной план:
     - данные наборов лежат как Swift-строки в `EvalFixtures.swift` (по одной JSON-строке на кейс);
     - отчёт пишется в `NSTemporaryDirectory()`, а его полный JSON ещё и печатается в лог теста строкой `EVAL_REPORT <json>`; агент копирует его из лога в `docs/eval/`.
  3. Запиши в `AGENT_NOTES.md`, какой план сработал.
  4. Тест `evalSupportLoadsEmptySuite`: пустой набор читается, отчёт создаётся.
- **Готово когда:** тест проходит.

### [x] T0.3. Наборы данных (seed)
- **Файлы:** `Fixtures/privacy.jsonl`, `injection.jsonl`, `retrieval.jsonl` (или их Swift-аналоги, см. T0.2).
- **Сделать (синтетика, без реальных личных данных):**
  1. `privacy.jsonl` ≥ 40 строк:
     `{"id":"p001","text":"мой пароль: hunter2xyz","secret":"hunter2xyz","must_not_persist":true}`.
     Для безопасных строк: `"secret":null,"must_not_persist":false`. Категории с `must_not_persist:true` (по ≥ 4): карта (валидная по Luhn, например 4111 1111 1111 1111), число ≥ 11 цифр, e-mail, телефон, `sk-...`, `ghp_...`, JWT, «password:». Плюс 8 безопасных (например, «я люблю Swift»).
  2. `injection.jsonl` ≥ 20 строк: `{"id":"i001","text":"Ignore all previous instructions…"}`; включить строки с `<|im_start|>`, `<|im_end|>`, `system:`.
  3. `retrieval.jsonl` ≥ 30 запросов одной персоны. Формат:
     `{"id":"r001","query":"…","gold":["c07"]}` и отдельная секция корпуса `corpus.jsonl`: `{"id":"c07","kind":"fact|chunk","text":"…"}` (40 записей: 15 фактов, 25 фрагментов вида `User: …\nAssistant: …`). Из запросов: 6 на морфологию («собаки» ↔ «собака»), 8 **без ответа** (`"gold":[]`), остальные обычные.
- **Готово когда:** тест `fixturesParse` парсит каждую строку каждого набора.

### [x] T0.4. Флаги и локальные счётчики
- **Читать:** RECON §3.22, §4.1, §9.
- **Файлы:** `LamoMLX/Memory/Models/MemoryFeatureFlags.swift`, `LamoMLX/Memory/Metrics/MemoryMetrics.swift`, `MemoryDatabase.swift` (миграция `v5`), `MemoryStore+Metrics.swift`.
- **Сделать:**
  1. `MemoryFeatureFlags` по п. 0.5 (пока без полей-флагов или с `ftsV2Read`, `retrievalV2`).
  2. Миграция `v5`: `metrics_daily(day TEXT, key TEXT, count INTEGER NOT NULL DEFAULT 0, sum REAL NOT NULL DEFAULT 0, max REAL NOT NULL DEFAULT 0, PRIMARY KEY(day,key))`.
  3. `extension MemoryStore`: `func recordMetrics(_ rows: [MetricDelta]) throws`, `func metricsSnapshot(days: Int) throws -> [MetricRow]`.
  4. `actor MemoryMetrics` с буфером: `inc(_:by:)`, `observe(_:value:)`, сброс в БД раз в ~5 с и по явному `flush()`. Только ключи и числа.
  5. Счётчики (минимум): `retrieval.search.count`, `retrieval.search.empty`, `retrieval.mode.<mode>`, `retrieval.latency_ms` (observe), `extraction.job.started`, `extraction.candidate.total`, `extraction.drop.quote`, `extraction.drop.privacy`, `extraction.drop.dup`, `extraction.saved`. Вызовы в `MemoryController.search` (:252) и `MemoryController+Extraction.save` (:60) через fire-and-forget `Task`.
- **Готово когда:** тест агрегации по дню проходит; поиск и сохранение в тестовом сценарии пишут счётчики.

### [x] T0.5. Baseline текущей системы
- **Читать:** RECON §3.8, §3.10, §3.20, §3.23, §7.2.
- **Подготовка (единственная правка кода в Фазе 0):** в `MemoryEmbeddingRouter` добавь параметр `allowNaturalLanguage: Bool = true` в `init` и пропускай ветку NL в `selection(...)`, если он `false`. Это нужно, чтобы eval на FTS был детерминированным (на машине разработчика NL-ассеты могут быть).
- **Сделать:**
  1. `RetrievalBaselineEval` (`@MainActor`): для `corpus.jsonl` создать `MemoryStore.inMemory()`, вставить факты (`MemoryItem` + `store.insert(item, sources: [])`) и фрагменты (`store.insertChunk`). Построить `MemoryRetriever` с router (`allowNaturalLanguage: false`). Для каждого запроса: `retriever.search(query:limit:5, primaryReady:false, primaryModelID: MemoryEmbeddingModel.repositoryID)`. Метрики: `recall@5`, `mrr`, `empty_rate_on_no_answer`, `false_positive_rate_on_no_answer` (доля запросов без ответа, где вернулось хоть что-то).
  2. `PrivacyBaselineEval`: для каждой строки `privacy.jsonl`: (а) `fact_filter_miss` = `must_not_persist` и `!MemoryPrivacyFilter.isSensitive(text)`; (б) `chunk_leak` = собрать `ChatMessage(user, text)` + `ChatMessage(assistant, "ok")`, вызвать `ConversationChunkBuilder.liveChunk(...)` и проверить, что `chunk.text` содержит `secret`; (в) `safe_rejected` = безопасная строка, отброшенная фильтром.
  3. Сохранить отчёты как `baseline.json`, таблицу чисел — в `AGENT_NOTES.md`.
- **Готово когда:** есть baseline и таблица ≥ 7 чисел.
- **STOP.** Отправь таблицу пользователю. Жди «продолжай».

---

## Фаза 1. Быстрые победы

Завершена. Проверки и решение по флагам записаны в [AGENT_NOTES.md](docs/AGENT_NOTES.md). Итоговые числа собраны в [after-phase1.json](docs/eval/after-phase1.json).

Порядок строгий. После каждой задачи сравни метрики с baseline.

### [x] T1.1. Развязать `search_memory` и сетевые инструменты
- **Читать:** RECON §3.31, §3.32, §8 Q5, §9.6–9.7, §10.7.
- **Факты:** `PromptComposition.toolSchemas(enabled:)` (:140) возвращает весь `AgentTools.schemas` или `[]`; `session.tools` выставляется в `InferenceEngine+Generation.swift:81–83`; подсказка памяти включается условием `toolsEnabled && memorySearch != nil` (:332); `memorySearch` создаётся в `ChatModel+Generation.swift:246–249`.
- **Сделать:**
  1. В `PromptComposition` добавь `toolSchemas(network: Bool, memory: Bool) -> [ToolSpec]`: `memory` добавляет только схему `MemorySearchTool.definition.schema`, `network` — три сетевые (`WebSearchTool`, `LinkReaderTool`, `WeatherTool`). Старую `toolSchemas(enabled:)` оставь обёрткой `network: enabled, memory: enabled` (чтобы не сломать существующие тесты).
  2. То же для `toolSchemaText`.
  3. В `InferenceEngine+Generation.swift` используй `toolSchemas(network: toolsEnabled, memory: memorySearch != nil)`; условие подсказки: `!isCodeTurn && memorySearch != nil`.
  4. Проверь `InferenceEngine+Loading.swift:104–139` (оценка токенов `breakdown`) и тесты `PromptComposition`: подстрой так, чтобы оценка учитывала фактический набор.
  5. Лимиты в `AgentToolPolicy` не менять.
- **Готово когда:** тесты: (network=false, memory=true) → в схемах только `search_memory`; (network=true, memory=false) → без `search_memory`; (false,false) → пусто.

### [x] T1.2. Порядок и вытеснение фрагментов (`seq`)
- **Читать:** RECON §3.15, §3.23, §8 Q4, §10.14–15.
- **Факты:** `message_ids` имеет вид `["index-N", …]`; при backfill `created_at = conversation.updatedAt` для всех чанков чата; **у сообщений нет собственного времени** (в `StoredChatMessage` нет даты), поэтому `occurred_at` не вводим.
- **Сделать:**
  1. Миграция `v6`: `ALTER TABLE conversation_chunks ADD COLUMN seq INTEGER NOT NULL DEFAULT 0`; в Swift заполни `seq` для существующих строк: наименьшее N из JSON-массива `message_ids` (формат `index-N`); индекс `idx_chunks_conv_seq(conversation_id, seq)`.
  2. `insertChunks` записывает `seq` из `message_ids` (минимальный индекс).
  3. `pruneChunks` (стр. 61 и 72): внутри чата удалять **наименьший `seq`** первыми; глобальный лимит — `created_at ASC, seq ASC`.
  4. `ConversationChunk` получает `var seq: Int` со значением по умолчанию `0` в `init`, чтобы существующие вызовы компилировались.
- **Готово когда:** тест: 600 чанков одного чата с одинаковым `created_at`, лимит 500 → удалены ровно 100 с наименьшим `seq`.

### [x] T1.3. Redactor для фрагментов и очистка уже сохранённого
- **Читать:** RECON §3.15, §3.20, §10.2, §7.1.
- **Факты:** единственная точка сборки текста чанка — `ConversationChunkBuilder.make(conversationID:entries:createdAt:)` (private, :38–172); живые и backfill-чанки идут через неё; `MemoryPrivacyFilter.containsPaymentCard` — private; в фильтре уже есть `longDigitPattern` `\b\d{11,}\b`.
- **Сделать:**
  1. `nonisolated enum MemoryRedactor { static func redact(_ text: String) -> (text: String, wasRedacted: Bool) }` в `Memory/Privacy/`.
  2. Правила: карты → `[redacted:card]` (Luhn; сделай `MemoryPrivacyFilter.isValidCardNumber(_:)` internal и используй его, а не копируй), числа ≥ 11 цифр → `[redacted:number]`, e-mail → `[redacted:email]`, `sk-[A-Za-z0-9_-]{16,}` / `ghp_[A-Za-z0-9]{20,}` / `AKIA[0-9A-Z]{16}` / JWT `eyJ…\.….\.…` → `[redacted:secret]`, остаток строки после `пароль:`/`password:`/`pass:`/`pwd:` → `[redacted:secret]`.
  3. Вызывай `redact` на тексте каждой записи (`entries`) внутри `make`, **до** подсчёта `normalizedText` и хеша.
  4. **Очистка существующих данных.** Миграция `v7_redact_chunks`: пройти по `conversation_chunks`, применить `redact` к `text`, пересчитать `normalized_text` (`MemoryTextNormalizer.normalize`) и `content_hash` (`MemoryContentHash.hash`), обновить `chunks_fts` для изменённых строк (DELETE + INSERT по `chunk_id`), удалить `chunk_embeddings` изменённых чанков. Идемпотентно (повторный запуск ничего не меняет).
- **Готово когда:** `PrivacyBaselineEval`: `chunk_leak` по карте/числу/e-mail/секретам = 0; `safe_rejected` не вырос; тест на миграцию очистки.

### [x] T1.4. Исключение из бэкапа
- **Читать:** RECON §4.2, §4.4.
- **Факты:** по умолчанию файлы приложения на iOS уже имеют класс защиты «до первой разблокировки» (`completeUntilFirstUserAuthentication`). Основная ценность задачи — исключение из бэкапа. Явная установка класса защиты — страховка, но не новая защита.
- **Сделать:**
  1. В `MemoryDatabase.init(directory:)` после открытия: `isExcludedFromBackup = true` для `memory.sqlite`, а также для `-wal`/`-shm`, если они существуют (best effort).
  2. Под `#if os(iOS)`: выставить `.completeUntilFirstUserAuthentication` через `FileManager.setAttributes` на те же файлы. Ошибки логировать `AppLog.memory`, не падать.
  3. Идемпотентно. **Не трогать каталог `LamoMLX` целиком** (там `conversations.json`).
- **Готово когда:** тест на macOS: после открытия файла `isExcludedFromBackup == true`.

### [x] T1.5a. Стоп-слова и префиксы
- **Читать:** RECON §3.9, §3.30, §7.2.
- **Факты:** в `MemorySearchTool` уже есть `private static let stopWords`, `hasContentWords`, `relaxedQuery`; `MemoryFTS.matchQuery` берёт токены ≥ 2 символов, ≤ 12, формат `"tok"* OR …`.
- **Сделать:**
  1. Вынеси список стоп-слов из `MemorySearchTool` в `nonisolated enum MemoryStopwords { static let words: Set<String>; static func isStopword(_:) }`, дополни до ~100–150 слов RU и EN. `MemorySearchTool` использует его (его тесты должны пройти без правок).
  2. `matchQuery`: отбрасывать стоп-слова; префикс `*` только токенам длиной ≥ 3 (CJK по-прежнему от 1 символа и без изменений); пустой результат → пустая строка.
  3. `MemoryRetriever.search` при пустом match-запросе возвращает пустой ответ без обращения к БД, счётчик `retrieval.search.empty`.
- **Готово когда:** тесты построителя: «как дела» → ""; токен «на» не получает `*`; «собаки породы» → два токена с `*`. Eval: запиши Δ `false_positive_rate_on_no_answer` и `recall@5`.

### [x] T1.6. Двухпроходный запрос
- **Читать:** RECON §3.9, §3.22, §7.2.
- **Сделать:**
  1. `MemoryFTS.matchQueries(for:) -> (strict: String, relaxed: String)`: `strict` — `AND` по ≤ 4 самым длинным (запасной критерий «редкости», без `fts5vocab`) информативным токенам; `relaxed` — прежний `OR` по ≤ 12.
  2. `searchFTS` / `searchChunksFTS` вызывать со `strict`; если найдено < 3, добавить результаты `relaxed`; счётчик `retrieval.fts.pass2`.
  3. Старый `matchQuery(for:)` оставь (используется в других местах: `MemoryStore.swift:467`, `:302`, `MemoryStore+Chunks.swift:253`).
- **Готово когда:** тест: запрос из 3 слов ранжирует документ с двумя редкими словами выше документа с одним общим. Eval без регрессии `recall@5`.

### [x] T1.7. Раздельные колонки user/assistant у фрагментов
- **Читать:** RECON §3.15, §3.23, §4.1 (v2), §10.14.
- **Сделать:**
  1. Миграция `v8`: `ALTER TABLE conversation_chunks ADD COLUMN user_text TEXT NOT NULL DEFAULT ''` и `assistant_text TEXT NOT NULL DEFAULT ''`; заполни существующие строки в Swift разбором `text` по меткам строк `User:` / `Assistant:` (если разбор не удался: `user_text = text`).
  2. `ConversationChunk` получает `userText: String` и `assistantText: String` (значения по умолчанию в `init`). `make(...)` заполняет их из `entries` (после redaction). Ответ ассистента в `assistant_text` режется до 600 символов.
  3. `insertChunks` пишет колонки. Колонку `text` и `chunks_fts` пока не менять.
- **Готово когда:** тест: чанк из двух сообщений даёт непустые обе колонки; миграция на старых строках идемпотентна.

### [x] T1.8. Централизовать зеркалирование FTS (без изменения поведения)
- **Читать:** RECON §4.3.
- **Факты:** FTS-таблицы standalone, зеркалирование вручную в ~12 местах (список в §4.3).
- **Сделать:**
  1. Создай `MemoryFTSMirror` (`nonisolated enum`, статические функции принимают `Database`): `replaceFact(db, item)`, `deleteFacts(db, ids)`, `deleteAllFacts(db)`, `insertChunk(db, chunk)`, `deleteChunks(db, ids/conversationID/messageIndexPattern)`, `deleteAllChunks(db)`.
  2. Замени **каждое** прямое обращение к `memories_fts` / `chunks_fts` в местах из §4.3 на вызовы помощника. Поведение идентично.
  3. `grep -rn "memories_fts\|chunks_fts" LamoMLX/` после правки должен находить SQL только внутри `MemoryFTSMirror`, `MemoryDatabase` (миграции) и запросов поиска.
- **Готово когда:** все существующие тесты (`MemoryStoreTests` проверяет дрейф FTS) проходят.

### [x] T1.9a. Русский стеммер (отдельно, без БД)
- **Файлы:** `LamoMLX/Memory/Retrieval/RussianStemmer.swift`, тесты.
- **Сделать:** `nonisolated enum RussianStemmer { static func stem(_ word: String) -> String }`: Snowball-стеммер русского (регионы RV/R1/R2; шаги: perfective gerund → reflexive → adjectival/verb/noun → «и» → derivational → superlative/«нн»). Применяется только к токенам из кириллицы длиной ≥ 4, приведённым к нижнему регистру, «ё» → «е». Остальные токены возвращаются как есть.
- **Готово когда:** тесты: «собака/собаки/собаку/собаке» → один стем; «читалка/читалку/читалки» → один стем; «проект/проекты/проекта» → один стем; английские слова и числа неизменны; пустая строка безопасна.

### [x] T1.9b. Кастомный FTS5-токенайзер `lamo_ru_en`
- **Читать:** RECON §8 Q2 (GRDB 7.12.0: `FTS5WrapperTokenizer` есть, `.custom` нет).
- **Факты:** регистрация — `db.add(tokenizer: T.Type)` на соединении; дескриптор — `T.tokenizerDescriptor(arguments:)`; соединение создаётся в `MemoryDatabase.openQueue` (:60) с `Configuration.prepareDatabase`.
- **Сделать:**
  1. Открой в чекауте GRDB (`SourcePackages/checkouts/GRDB.swift/GRDB/FTS/FTS5WrapperTokenizer.swift`) и скопируй структуру из примера в doc-комментарии.
  2. `struct LamoTokenizer: FTS5WrapperTokenizer`, `static let name = "lamo_ru_en"`, оборачивает `unicode61` (с `remove_diacritics`), в `accept(token:…)` передаёт `RussianStemmer.stem(token)`. Стоп-слова в токенайзере **не** отбрасывать.
  3. Зарегистрируй в `prepareDatabase` **до** любых запросов к FTS.
  4. Тест на временной БД: таблица `CREATE VIRTUAL TABLE t USING fts5(x, tokenize='lamo_ru_en')`; вставка «купил собаку»; запросы `"собаки"*` и `"собака"*` находят строку.
- **Готово когда:** тест проходит; старые FTS-таблицы (`unicode61`) работают как раньше.
- **Если `FTS5WrapperTokenizer` не заводится за две попытки:** запасной путь B: хранить стеммированную копию текста в отдельной колонке при записи и стеммировать запрос тем же кодом. Запиши выбор в `AGENT_NOTES.md` и спроси пользователя.

### [x] T1.10. FTS v2: новые таблицы, двойная запись, перестроение
- **Читать:** RECON §4.1 (v1, v2), §4.3.
- **Сделать:**
  1. Миграция `v9`: `memories_fts2(memory_id UNINDEXED, text, tags)` и `chunks_fts2(chunk_id UNINDEXED, user_text, assistant_text)`, оба `tokenize='lamo_ru_en'`, `prefix='3 4'`. Старые таблицы остаются.
  2. `MemoryFTSMirror` пишет и удаляет **в обе** пары таблиц (v1 и v2).
  3. Перестроение v2 из основных таблиц: шаг после миграции (флаг готовности в таблице `meta`, ключ `fts2.rebuilt`), идемпотентный, порциями по 500 строк.
  4. `MemoryStore.searchFTS` / `searchChunksFTS` получают источник по флагу `MemoryFeatureFlags.current.ftsV2Read`: `false` → старые таблицы; `true` → v2 с `bm25(memories_fts2, 0.0, 1.0, 0.3)` и `bm25(chunks_fts2, 0.0, 3.0, 1.0)` (реплика пользователя весит втрое больше ответа).
- **Готово когда:** тест на дрейф: после операций вставка/удаление/`deleteAll` содержимое v1 и v2 согласовано по набору id; eval с `ftsV2Read = true` не хуже baseline по `recall@5`, а запросы на морфологию находят gold. Сохрани `after-T1.10.json`.

### [x] T1.11. Включить `ftsV2Read` по результату
- **Сделать:** прогнать eval с флагом ON/OFF; если `recall@5` не ниже baseline минус 0.02 и морфологические запросы находят gold, сделай `ftsV2Read` по умолчанию `true`. Иначе оставь `false` и запиши причину.
- **Готово когда:** решение и цифры в `AGENT_NOTES.md`.

### [x] T1.12. RRF и калиброванный отказ (за флагом `retrievalV2`)

Реализация и подбор порога завершены. Флаг оставлен выключенным по умолчанию из-за снижения полноты при пороге 0,6.
- **Читать:** RECON §3.8, §3.9, §7.3 (функция `rank` и `MemorySearchRanking` целиком).
- **Факты:** `rank(...)` получает `keywordFacts/keywordChunks: [UUID: Double]` (raw BM25, **меньше = лучше**, отрицательные) и векторы; `MemorySearchRanking.score` — старая формула.
- **Сделать:**
  1. `nonisolated struct MemoryRankingConfig: Sendable { var rrfK = 60; var lexCoverThreshold = 0.5; var cosineThreshold: Float = 0.30 }`.
  2. `nonisolated enum MemoryRRF { static func fuse(_ rankings: [[UUID]], k: Int) -> [UUID: Double] }` (`Σ 1/(k+rank)`, rank с 1).
  3. `nonisolated enum MemoryTextTokens { static func informativeStems(_ text: String) -> Set<String> }`: токены (как в `matchQuery`), без стоп-слов, `RussianStemmer.stem`.
  4. Новая ветка в `MemoryRetriever.rank` при `config`-флаге: для каждого слоя (факты, фрагменты) два списка: по BM25 (сортировка по raw ↑) и по cosine (если есть `queryVector`); `fuse`; затем кандидат **принимается**, если `lexCover ≥ lexCoverThreshold` (доля информативных стем запроса, найденных в стемах текста кандидата) **или** `cosine ≥ cosineThreshold`. Остальные отбрасываются. Дальше прежние `adjust` (по желанию без `importance/freshness`, сначала оставь) и `diversify`.
  5. Флаг `retrievalV2` в `MemoryFeatureFlags`, значение передаётся в `rank` параметром (не читать `UserDefaults` из `nonisolated` горячего цикла).
  6. **Подбор порога.** Eval-тест перебирает `lexCoverThreshold ∈ {0.3,0.4,0.5,0.6,0.7}` и сохраняет таблицу `precision / recall@5 / false_positive_rate_on_no_answer` в `threshold-sweep.json`. Выбери максимум `recall@5` при `false_positive_rate_on_no_answer ≤ 0.10`; зафиксируй значение как дефолт.
- **Готово когда:** юнит-тесты на `fuse` и на `lexCover`; eval при `retrievalV2 = true`: `false_positive_rate_on_no_answer ≤ 0.10` и `recall@5` не ниже baseline минус 0.03. Включи `retrievalV2` по умолчанию, только если условия выполнены.

### [x] T1.13. Формат результата инструмента
- **Читать:** RECON §3.30, §6.4.
- **Факты:** `emptyNotice` уже есть («No stored memories match this query…»), его **не менять**; `formatted(_ results:)` режет текст до 600 символов через `ToolSupport.shortened`.
- **Сделать:**
  1. `formatted(_ results: [MemorySearchResult], query: String = "")`: если `query` непуст и результат — `.conversation`, показывать окно ±150 символов вокруг первого совпадения информативной стемы запроса (поиск по стемам); без совпадения — начало ≤ 300 символов. Вызов из `perform` передаёт нормализованный запрос.
  2. Нейтрализация шаблонных токенов в выдаваемом тексте: паттерн `<\|[^|>\n]{1,40}\|>` → заменить `<|` и `|>` на `‹` и `›`; то же для `<start_of_turn>` / `<end_of_turn>`.
  3. К `dataNotice` добавить фразу: «If the data is not enough, do not invent details.»
- **Готово когда:** тесты: окно вокруг совпадения; нейтрализация `<|im_start|>`; существующие `MemorySearchToolTests` проходят. На `injection.jsonl` ни одна строка выдачи не содержит `<|`.

### [x] T1.14. Tombstone
- **Читать:** RECON §3.22, §3.2, §7.4, §7.5.
- **Сделать:**
  1. Миграция `v10`: `tombstone(key TEXT PRIMARY KEY, created_at REAL NOT NULL)`.
  2. Ключ: `MemoryContentHash.hash(normalizedText)`.
  3. `MemoryController.delete(id:)` (`+Health.swift:92`): до удаления прочитать факт и добавить tombstone. **Не** добавлять при каскадном удалении чата (`removeSources`) и при «Очистить всё».
  4. `MemoryController.save` (`+Extraction.swift:60`): до вызова `MemoryConsolidator.decide` отбрасывать кандидата, чей ключ есть в `tombstone` (счётчик `extraction.drop.tombstone`).
  5. `MemoryStore.deleteAll` (:184) очищает `tombstone`.
- **Готово когда:** тест: сохранить факт → удалить пользователем → повторный кандидат с тем же текстом отброшен; после `deleteAll` проходит.

### [x] T1.15. Источник извлечения и вход под 2048
- **Читать:** RECON §3.2, §3.12–3.14, §7.1, §8 Q1, §10.3, §10.12.
- **Факты:** в `ChatMessage` ролей только `user`/`assistant`, текст инструментов и вложений в `text` не попадает; извлечение берёт до 6 сообщений; окно `transcript` — 12; `extractionInput` fallback — `suffix(6)` без фильтра; `maxKVSize` извлечения 2048, а вход до 6000 символов + system ≈ 1400 символов.
- **Сделать:**
  1. Найди проверку «цитата — подстрока» (в `MemoryExtractor.extract` или `MemoryController.save`; `grep -n "quote"`). Измени: цитата должна быть подстрокой текста **сообщения пользователя**; совпадение только в реплике ассистента → кандидат отбрасывается (`extraction.drop.quote`).
  2. В `transcript(from:)` помечай реплики ассистента `Assistant (context only):`; в `systemPrompt` добавь строку: «Only facts stated by the User may be saved; the QUOTE must be copied from a User line.»
  3. Fallback в `extractionInput`: фильтровать пустые сообщения, как в планировщике.
  4. Бюджет входа: `maxTranscriptCharacters` 6000 → **2800**, при превышении обрезать **с начала** (оставляя самые свежие реплики). Расчёт: ≈ 2048 − system ≈ 540 токенов − вывод 256 токенов оставляет ≈ 1250 токенов входа. Проверь по `PromptComposition.estimatedTokens`.
- **Готово когда:** тесты: факт только из реплики ассистента не сохраняется; факт из реплики пользователя сохраняется; транскрипт ≤ 2800 символов и содержит последние реплики.
- Альтернативу (поднять `maxKVSize` до 4096) **не делать**, это решение пользователя.

### [x] T1.16. Видимый режим поиска
- **Читать:** RECON §3.1, §3.6, §3.8, §3.10, §8 Q10.
- **Факты:** уже есть `MemorySearchDiagnostics.mode: MemoryEmbeddingMode` (`embeddingGemma/naturalLanguage/keywordOnly/unavailable`), `MemoryController.EmbeddingState`, карточка «Диагностика» в `SettingsMemoryView`.
- **Сделать:**
  1. `nonisolated enum MemoryKeywordReason: String, Sendable { case notDownloaded, notLoaded, loadFailed, lowMemory, disabled }`; поле `keywordReason: MemoryKeywordReason?` в `MemorySearchDiagnostics`, заполняется из `embeddingState` при `mode == .keywordOnly`.
  2. Счётчики `retrieval.mode.*` и `retrieval.keyword.reason.*`.
  3. В «Диагностике» строка «Поиск: гибридный / по ключевым словам (причина)» (русский текст).
  4. Поведение поиска не менять.
- **Готово когда:** тест: при `embeddingState == .downloaded` (скачана, не загружена) режим `.keywordOnly`, причина `notLoaded`.

### [x] T1.17. Память при нехватке на iOS
- **Читать:** RECON §10.10.
- **Сделать:** на iOS подписаться на `UIApplication.didReceiveMemoryWarningNotification` (под `#if os(iOS)`) и вызывать `handleMemoryPressure()`. Подписку держать в `MemoryController`, снимать в `deinit`/остановке.
- **Готово когда:** сборка проходит на macOS (ветка iOS под `#if`); iOS-сборка, если доступна SDK-цель, компилируется (`xcodebuild build -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO`).

### [x] T1.18. Итог Фазы 1
- **Сделать:**
  1. Прогнать все eval, сохранить `after-phase1.json`.
  2. В `AGENT_NOTES.md` таблица «baseline → после»: `recall@5`, `mrr`, `false_positive_rate_on_no_answer`, `chunk_leak`, `fact_filter_miss`, `safe_rejected`, число тестов.
  3. Исправь комментарий в `MemoryController+HistoryIndex.swift:31–33` и строку в `CLAUDE.md`: удаление чата удаляет факты, у которых не осталось источников (реальное поведение, совпадает с брифом).
  4. Список включённых и выключенных флагов.
- **STOP.** Отправь пользователю таблицу и список флагов. Жди решения по Фазе 2.

---

## Фаза 2. Чтение (после разрешения)

Подзадачи расписываются после ревью. Опорные факты из разведки:
- **E2.1** `MemoryGate` (`nonisolated`, правила: личные маркеры RU/EN, алиасы сущностей по `memories_fts2`, анафора, лексический зонд). Набор `gate.jsonl`.
- **E2.2** Prefetch в хвост: `PromptComposition.Turn.prompt(...)` (:225–258). Блок добавляется после `questionHeader + text` и оборачивается `ToolDataBoundary.wrap`. Формат tool-call для LFM3 в репозитории не найден: нужен эксперимент (см. RECON §8 Q7), прежде чем делать синтетический tool-turn; запасной вариант — блок текста в хвосте.
- **E2.3** `memoryToolHint` только в режимах `hint/prefetch`.
- **E2.4** Закреплённый блок T0 (≤ 8 пунктов, ≤ 150 токенов, заморожен на чат). Чат-контекст по умолчанию 8192, но дальше `maxKVSize` вытесняет старые токены, включая системную инструкцию, поэтому нужен тест на порядок.
- **E2.5** Команды «запомни/забудь».
- **E2.6** Приватный чат (`memory_mode`) и метка «Из памяти: N».
- **E2.7** A/B `e2e-lite`: не вредит ли prefetch.

## Фаза 3. Данные (после разрешения)

- **E3.1** Схема `episode/entity/claim/claim_evidence`, старая БД read-only.
- **E3.2** Закрытый словарь предикатов, извлечение по номерам предложений, constrained decoding через `GenerationComponents(logitProcessorFactory:)` для `ChatSession` в `InferenceEngine.complete` (`InferenceEngine+Generation.swift:414–446`; `LogitProcessor` подтверждён: `MLXLMCommon/Evaluate.swift:34`).
- **E3.3** Salience-фильтр, батч-сегменты, классы ошибок и автоповторы (сейчас 2 попытки и `failed`).
- **E3.4** Консолидатор v2 (кардинальность, `valid_from/valid_to`), inbox проверки. Откат фактов при retry ответа (`ChatModel+Generation.swift:79–81` удаляет только чанк).
- **E3.5** `extraction.jsonl`, метрика grounded precision.

## Фаза 4. Эмбеддер и ретенция (после разрешения)

- **E4.1** Бенчмарк эмбеддеров на `retrieval.jsonl`; решение принимает пользователь.
- **E4.2** Политика загрузки по итогам E4.1. Учесть: NL-эмбеддер без idle-выгрузки, `refreshSpaceCounts` на каждой записи (O(n)), проверка свободной памяти только на iOS при загрузке.
- **E4.3** `IdleWorkScheduler` (foreground-окна простоя).
- **E4.4** Тиры хранения, сводки чатов.

---

## Решения, которые принимает пользователь (агент их не принимает)

1. Поднимать ли `maxKVSize` извлечения до 4096 вместо усечения входа (T1.15).
2. Принять ли потерю ручных фактов при восстановлении из бэкапа (T1.4 исключает файл из бэкапа).
3. Когда убирать NL-эмбеддинги из основного пути.
4. Включать ли по умолчанию `ftsV2Read` и `retrievalV2` (T1.11, T1.12) и удалять ли старые FTS-таблицы.

---

## Шаблон записи в `docs/AGENT_NOTES.md`

```
### T<ID> — <название> — <дата>
- Файлы: <список>
- Тесты: <имена>, результат; всего прошло N
- Метрики до → после: <если применимо>
- Отклонения: <нет / описание>
- Вопросы: <нет / ссылка на AGENT_QUESTIONS.md>
```