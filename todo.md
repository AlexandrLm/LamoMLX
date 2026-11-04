# TODO и полный аудит LamoMLX

Дата аудита: 2026-11-03

Область: весь проект `LamoMLX` (59 Swift-файлов приложения + 4 тестовых), Xcode-проект, README, entitlements.

Режим: только анализ, код приложения не изменялся.

> **Обновление 2026-11-04.** Реализован MVP памяти по
> `docs/LAM_MEMORY_IMPLEMENTATION_PLAN.md`: GRDB/`memory.sqlite`, FTS5,
> пространства эмбеддингов, `MemoryEmbeddingService` на `MLXEmbedders`,
> `complete(prompt:maxTokens:)`, извлечение/дедупликация/privacy filter,
> retrieval, индекс прошлых диалогов без LLM и экраны памяти. Проверено: macOS и iOS Simulator builds,
> 198 юнит-тестов, `--memory-smoke-test` (FTS/очередь; embedding-ветка ждёт
> скачанную модель). На macOS EmbeddingGemma уже проверена: cosine 0,995, пик RSS ≈ 749 МБ (sandboxed app); автоматическая загрузка при старте отключена. Осталось до релиза: spike на реальном
> iPhone (RAM/latency), замеры 2–5 тыс. записей, калибровка порогов
> дедупликации и проверка голосом/скринридером.

## 1. Итог

Проект в целом собран аккуратно: UI отделён от MLX, есть протокол движка для превью и тестов,
инкрементальный кэш Markdown, история чатов, настройки и бенчмарк. Но есть один явный
пользовательский дефект (P0) и несколько существенных проблем P1 вокруг жизненного цикла
`ChatSession`, восстановления контекста, безопасности сетевых инструментов и сохранности истории.

### Проверено

- `xcodebuild -project LamoMLX.xcodeproj -scheme LamoMLX -destination 'platform=macOS' build` — **BUILD SUCCEEDED**.
- `xcodebuild -project LamoMLX.xcodeproj -scheme LamoMLX -destination 'generic/platform=iOS Simulator' build` — **BUILD SUCCEEDED**.
- `xcodebuild ... -only-testing:MarkdownParserTests test` — **32 теста в 5 наборах прошли**.
- Предупреждений компилятора по коду приложения не найдено (кроме служебного предупреждения
  AppIntents metadata).
- MLX inference в симуляторе iOS не проверялся: это ограничение платформы, а не дефект проекта.

### Легенда

- **P0** — видимый дефект, исправлять первым.
- **P1** — потеря данных, неверный контекст модели, гонка, безопасность.
- **P2** — надёжность, производительность, UX, которые проявятся на длинных чатах и слабых устройствах.
- **P3** — архитектура, тесты, CI и release hygiene.

### Сводка приоритетов

| ID | Приоритет | Проблема | Где |
|---|---|---|---|
| P0-1 | P0 | В бенчмарке выводятся литералы `\(...)` вместо значений | `BenchmarkView.swift:92,171` |
| P1-1 | P1 | Гонка между завершением UI-задачи и `InferenceEngine.isGenerating`; `clear()`/`unload()` без ожидания | `ChatModel+Generation.swift`, `InferenceEngine.swift` |
| P1-2 | P1 | Stop/retry расходятся с внутренним транскриптом `ChatSession`; повторный prompt дублируется в контексте | `ChatModel+Generation.swift:46-57`, `:123-141` |
| P1-3 | P1 | `openConversation` проглатывает ошибку `engine.apply` → следующий ответ использует контекст другого чата | `ChatModel+History.swift:57-69` |
| P1-4 | P1 | Текст ошибки дописывается в ответ и сохраняется в историю как часть ответа модели | `ChatModel+Generation.swift:126-128`, `:203-214` |
| P1-5 | P1 | Настройки могут не примениться к следующему ответу; ошибка `apply` скрывается | `ChatModel+Settings.swift:15-50` |
| P1-6 | P1 | SSRF в `open_link`: неполный фильтр приватных адресов, редиректы не проверяются | `LinkReaderTool.swift:105-115`, `ToolSupport.swift:6-18` |
| P1-7 | P1 | Повреждённый `conversations.json` молча приводит к пустой истории и затем перезаписывается | `ChatHistoryStore.swift:67-95` |
| P1-8 | P1 | Бенчмарк включает инструменты и сеть, поэтому результат не детерминирован | `InferenceEngine.swift:59-75`, `:182-223` |
| P1-9 | P1 | Потеря введённого prompt при `startNewChat`/смене модели | `ChatModel+History.swift:6-25`, `ChatModel+Lifecycle.swift:44-55` |
| P2-1 | P2 | `load()` молча игнорирует новый modelID/settings/history при живой сессии | `InferenceEngine.swift:20-26` |
| P2-2 | P2 | `.info` теряет `stopReason` и usage; обрезанный ответ не помечается | `InferenceEngine.swift:229-238`, `LamoMLX/Inference/Engine/InferenceEvent.swift:51-55` |
| P2-3 | P2 | Бенчмарк: прогресс застревает при ошибке загрузки, результаты не сохраняются, stop не дожидается очистки | `BenchmarkRunner.swift` |
| P2-4 | P2 | Загрузки моделей нельзя отменить; прогресс создаёт Task на каждое обновление; нет координации с автозагрузкой движка | `ModelLibrary.swift:71-108` |
| P2-5 | P2 | Настройки пишут в UserDefaults на каждый тик слайдера/символ; 262K контекста грозит OOM | `SettingsView.swift:62-64,290-372` |
| P2-6 | P2 | Сетевые ответы без лимита размера; регулярки HTML компилируются на каждый вызов | `ToolSupport.swift`, `WebText.swift` |
| P2-7 | P2 | Каждое обновление стрима перерисовывает всю ленту и заново парсит inline-Markdown всех блоков | `ContentView.swift`, `FormattedText.swift`, `MarkdownBlockView.swift` |
| P2-8 | P2 | Поиск и группировка сайдбара пересчитываются несколько раз за body | `ChatSidebarView.swift:260-284` |
| P3-1 | P3 | Нет тестов на ChatModel, инструменты, сетевые политики, повреждённую историю и кэш Markdown | `MarkdownParserTests/` |
| P3-2 | P3 | Нет CI, app icon, `.gitignore`, privacy manifest; в git лежит `xcuserdata` | проект |

---

## 2. P0 — исправить сразу

### [x] P0-1. Литералы вместо интерполяции в бенчмарке

**Где:** `LamoMLX/Chat/Views/BenchmarkView.swift:92` и `:171`.

```swift
Text("\\(variant.bits)-bit · \\(variant.approximateSize)")
Text("\\(runner.completedSteps)/\\(runner.totalSteps)")
```

**Проблема:** в обычной строке `\\` — это литеральный обратный слэш, поэтому пользователь видит
`\(variant.bits)-bit · \(variant.approximateSize)` и `\(runner.completedSteps)/...` вместо
`4-bit · ≈ 1 ГБ` и `3/9`. Это подтверждено сборкой и чтением кода.

**Исправление:** заменить `\\(` на `\(` в обоих местах.

**Проверка:** открыть бенчмарк, убедиться, что в списке моделей отображаются битность и размер,
а во время прогона — счётчик шагов. Добавить snapshot/строковый тест, если UI-тесты появятся.

---

## 3. P1 — корректность, данные, безопасность

### [x] P1-1. Сериализовать жизненный цикл генерации в `InferenceEngine`

**Где:**
- `LamoMLX/Chat/Model/Extensions/ChatModel+Generation.swift:73-142,145-151,177-221`
- `LamoMLX/Inference/Engine/InferenceEngine.swift:105-122,225-243,248-259`
- `LamoMLX/Inference/Engine/InferenceEngineProtocol.swift:17-20`

**Что происходит:**

1. `InferenceEngine.generate` вызывает `continuation.finish()` и только после возврата из функции
   выполняет `defer { isGenerating = false }`.
2. Потребитель в `ChatModel.startGeneration` видит конец `AsyncThrowingStream` и вызывает
   `finishStreaming`, который сразу ставит `isGenerating = false` у UI.
3. В этот момент `InferenceEngine.isGenerating` ещё может быть `true`.
4. Если пользователь сразу отправляет новое сообщение, начинает новую генерацию, переключает
   модель или открывает другой чат:
   - `engine.apply(...)` может бросить `InferenceError.busy`;
   - `engine.clear()` молча делает `return` (`InferenceEngine.swift:248-251`), и старый контекст
     остаётся в сессии;
   - `engine.unload()` вообще не проверяет `isGenerating` (`:253-259`) и может очистить
     `Memory.clearCache()`/`session` во время ещё не завершившегося декодирования.
5. В используемой ревизии `ChatSession` не потокобезопасен; отменённая/пустая генерация
   откатывается из его внутреннего транскрипта. Параллельный `unload`/`clear` с `streamDetails`
   недопустим.

**Почему важно:** это не теоретическая гонка: она может привести к ответу не на тот prompt, к
ошибке «Модель уже отвечает» после нажатия Stop, к падению или повреждению памяти при выгрузке
модели и к утечке контекста между чатами.

**Исправление:**

- Сделать в движке одно состояние `generationState` (`idle`, `running`, `cancelling`) и метод
  `waitUntilIdle()`/`currentGenerationTask`.
- `apply`, `clear`, `unload` и повторный `load` должны либо дождаться завершения текущей генерации,
  либо явно бросить ошибку; «тихий» `return` из `clear()` убрать.
- Гарантировать, что `isGenerating = false` и очистка `session.toolDispatch` происходят **до**
  `continuation.finish()`, либо добавить отдельный handshake «engine idle» и ждать его в
  `ChatModel.finishStreaming`.
- В `ChatModel.stop()` дожидаться не только `generationTask`, но и подтверждения от движка.
- `unload()` должен быть безопасен: `guard generationState == .idle`, иначе ждать/бросить.
- Добавить тест с фейковым движком, который специально завершает stream раньше очистки состояния,
  и проверить, что новый send/clear не пересекается с ним.

---

### [x] P1-2. Stop и retry не синхронизируют UI-транскрипт с `ChatSession`

**Где:**
- `LamoMLX/Chat/Model/Extensions/ChatModel+Generation.swift:46-57` — `retry(_:)`
- `LamoMLX/Chat/Model/Extensions/ChatModel+Generation.swift:123-141` — обработка отмены
- `LamoMLX/Chat/Model/Extensions/ChatModel+History.swift:102-137` — сохранение истории
- `LamoMLX/Inference/Engine/InferenceEngine.swift:64-75` — создание `ChatSession`

**Что происходит:**

- При Stop UI оставляет частичный ответ (или рассуждение/инструменты) в `messages` и сохраняет его.
  `ChatSession` в используемой версии откатывает отменённую/пустую генерацию из своего транскрипта.
  Следующий prompt уходит в движок с историей, отличной от той, что видит пользователь.
- `retry(_:)` удаляет только UI-пузырь ассистента и снова вызывает `startGeneration(prompt:)`.
  `engine.apply(settings:history:)` не вызывается, поэтому в сессии остаётся неудачный/частичный
  ответ и повторно добавляется тот же пользовательский prompt. Для успешного ответа пункт
  «Повторить ответ» в контекстном меню делает то же самое: модель видит старый ответ и новый prompt.

**Почему важно:** модель отвечает с «фантомным» контекстом, может повторять старый ответ,
противоречить себе или опираться на удалённый текст. Это также мешает воспроизводимости багов.

**Исправление:**

- Определить канонический источник истины: видимый `messages`. После Stop/Retry пересобирать
  сессию через `engine.apply(settings:history:)` из `Self.conversationTurns(from: messages)`.
- Либо наоборот: если движок откатывает turn, убирать этот turn из UI и истории, но не оставлять
  расхождение.
- Для retry: сначала удалить неудачный ответ из UI и пересобрать сессию, затем отправить prompt.
  Если в `ChatSession` есть штатный retry — использовать его, а не повторный `stream(prompt:)`.
- Заблокировать send, пока пересборка сессии не завершилась.
- Проверить сценарии: Stop с частичным текстом; Stop сразу; ошибка `.busy`; retry успешного ответа;
  retry после ошибки; reopen сохранённого чата.

---

### [x] P1-3. `openConversation` скрывает ошибку восстановления контекста

**Где:** `LamoMLX/Chat/Model/Extensions/ChatModel+History.swift:29-70`, особенно `:57-69`.

**Что происходит:** `engine.apply(...)` вызывается в `do/catch`, ошибка только печатается в DEBUG.
При этом `currentConversationID`, `messages`, `draft` уже заменены. Если `apply` упал из-за `.busy`,
`.notLoaded` или другой причины, следующий `send()` использует **старую** сессию движка — контекст
предыдущего чата. Пользователь может получить ответ, основанный на другом приватном диалоге.

**Почему важно:** это не только неверный ответ, но и утечка содержимого между чатами; в локальном
чате это особенно чувствительно.

**Исправление:**

- Сделать восстановление транзакционным: сначала `engine.apply`, затем коммит `messages` и
  `currentConversationID`; при ошибке оставить старый экран/показать ошибку.
- Либо ввести `sessionContextDirty` и блокировать отправку до успешной пересборки, с явной кнопкой
  «Повторить восстановление».
- Не печатать ошибку только в DEBUG; показывать её пользователю.
- Добавить тест: `engine.apply` бросает ошибку → send не должен уходить в движок.

---

### [x] P1-4. Текст ошибки сохраняется как часть ответа модели

**Где:** `LamoMLX/Chat/Model/Extensions/ChatModel+Generation.swift:126-128` и `:203-214`.

```swift
catch {
    self.append("\n\n⚠️ \(error.localizedDescription)", to: assistantID)
}
...
persistConversation()
```

**Что происходит:** сообщение об ошибке дописывается в `message.text`, проходит фильтр
`persistConversation` и сохраняется в JSON. При следующем открытии чата и при пересборке
`conversationTurns` предупреждение становится частью ответа ассистента. Ошибка `.busy` или сетевой
сбой навсегда остаются в истории и попадают в контекст модели.

**Исправление:**

- Добавить в `ChatMessage` отдельное поле `errorMessage`/`failure`, рендерить его отдельной плашкой.
- Исключать `errorMessage` из `persistConversation` и `conversationTurns`.
- Если ошибка транзиентная, не сохранять её в историю; при повторном открытии показывать только
  фактический текст ответа.
- Для retry использовать это поле как признак неудачного turn.

---

### [x] P1-5. Настройки могут не примениться к следующему ответу

**Где:**
- `LamoMLX/Chat/Model/Extensions/ChatModel+Settings.swift:15-50`
- `LamoMLX/Chat/Model/Extensions/ChatModel+Generation.swift:4-28` — `send()` не вызывает apply
- `LamoMLX/Chat/Views/SettingsView.swift:62-67` — `onChange` и `onDisappear`

**Что происходит:** `applySettingsIfNeeded` запускает `engine.apply`, ловит ошибку и оставляет
`settingsNeedApply = true`, но не сообщает пользователю. Повторная попытка возможна только при
следующем завершении ответа, следующем `load()` или повторном закрытии настроек. Если `apply`
упал из-за гонки `.busy`, следующий `send()` не проверяет `settingsNeedApply` и генерирует со
старыми параметрами. Надпись «применяются к следующему ответу» становится неверной.

**Исправление:**

- Перед `startGeneration` явно дожидаться/применять pending settings; при ошибке не отправлять
  запрос, а показать ошибку и кнопку повтора.
- Сделать `applySettingsIfNeeded` асинхронным и возвращающим результат, а не «fire-and-forget».
- Сериализовать несколько вызовов apply, чтобы поздний результат не перезаписал более новый.
- Добавить тест: изменить настройки, `engine.apply` бросает `.busy`, затем send — движок должен
  получить новый `GenerationSettings` или send должен быть заблокирован.

---

### [x] P1-6. SSRF и небезопасные сетевые запросы в `open_link`

**Где:**
- `LamoMLX/Inference/Tools/LinkReaderTool.swift:37-61` — автоматическое извлечение URL
- `:68-88` — чтение страницы
- `:105-115` — `isPrivateHost`
- `LamoMLX/Inference/Tools/ToolSupport.swift:6-18` — общий `URLSession.shared`

**Что происходит:**

- `isPrivateHost` проверяет только `localhost`, `0.0.0.0`, `::1`, `.local`, `127.*`, `10.*`,
  `192.168.*`, `169.254.*`. Не проверяются:
  - `172.16.0.0/12`;
  - `100.64.0.0/10` (CGNAT);
  - IPv6 ULA `fc00::/7`, link-local `fe80::/10`;
  - IPv4-mapped IPv6 (`::ffff:127.0.0.1`);
  - `localhost.` с точкой, `*.localhost`;
  - decimal/octal формы IPv4 (`2130706433`), DNS-имена, резолвящиеся в приватные адреса;
  - DNS rebinding.
- `URLSession` по умолчанию следует редиректам, а `LinkReaderTool` проверяет только исходный host.
  Запрос уже уходит на приватный адрес, даже если потом сравнить `response.url`.
- `firstURL(in:)` автоматически открывает первую ссылку из сообщения, то есть запрос может быть
  инициирован без явного действия пользователя.
- `ToolSupport.fetch` не ограничивает размер ответа: `data(for:)` сначала скачивает всё в память,
  а `prefix(1_500_000)` в `LinkReaderTool` применяется уже после загрузки. Для `web_search` и
  погоды лимита нет вовсе.

**Почему важно:** локальная сеть и localhost могут быть доступны приложению; это позволяет
сканировать роутер/устройства, отправлять GET-запросы к внутренним сервисам и вытягивать их
содержимое в модель. Плюс неограниченный ответ — это OOM на большом файле.

**Исправление:**

- Валидировать URL по политике: только `http`/`https`, без userinfo, без нестандартных портов
  (или с явным allowlist), host — только глобальный unicast.
- Разрешать DNS и проверять **все** полученные A/AAAA-адреса до запроса; блокировать private,
  loopback, link-local, multicast, unspecified, CGNAT, ULA.
- Отключить автоматические редиректы и реализовать `URLSessionTaskDelegate`
  `willPerformHTTPRedirection`: проверять каждый hop до выполнения запроса, ограничить число
  редиректов.
- Ограничить размер тела через `bytes(for:)`/делегат (например, 1.5 МБ), проверять `Content-Type`
  (`text/html`, `application/json` для API), таймаут ресурса.
- Использовать `URLSessionConfiguration.ephemeral`, без cookies/cache, с отдельным User-Agent.
- Для автоматического `firstURL` добавить подтверждение пользователя либо хотя бы явную
  отменяемую tool-activity; не отправлять сетевой запрос только из-за ссылки в тексте.
- Добавить unit-тесты на `172.16.1.1`, `100.64.0.1`, `[fc00::1]`, `[fe80::1]`,
  `[::ffff:127.0.0.1]`, `localhost.`, `2130706433` и на редирект на приватный host.

---

### [x] P1-7. Повреждённая история чатов теряется молча

**Где:** `LamoMLX/Chat/Model/ChatHistoryStore.swift:67-75,77-95,98-121`.

**Что происходит:**

- `load()` использует `try? Data(...)` и `try? JSONDecoder().decode(...)`. Любая ошибка чтения или
  декодирования означает «истории нет», после чего вызывается `migrateLegacyConversation()`.
- Если старого файла нет, возвращается `[]`. При первом же `persistConversation()` новый пустой
  список (точнее, один новый чат) записывается поверх повреждённого файла — старые чаты исчезают.
- Ошибки `save()` только печатаются в DEBUG; пользователь не узнает, что история не сохранилась.
- Нет версии схемы, резервной копии и карантина повреждённого файла.

**Почему важно:** это потеря всех диалогов из-за одного сбоя записи, нехватки места или
несовместимого обновления формата.

**Исправление:**

- При ошибке декодирования не удалять и не перезаписывать файл: переименовать в
  `conversations.corrupt-<date>.json`, сохранить резервную копию и показать пользователю
  восстановление/экспорт.
- Ввести `schemaVersion` и явные миграции; для новых необязательных полей — `decodeIfPresent`.
- Писать через временный файл + atomic replace (уже atomic) и хранить предыдущую версию `.bak`.
- Возвращать `Result`/бросать ошибку из `load/save`, чтобы UI мог показать проблему.
- Сохранять историю в фоне (actor/отдельная очередь), а не синхронно на MainActor.
- Тесты: битый JSON, пустой файл, нехватка прав, отсутствие каталога, миграция старой схемы.

---

### [x] P1-8. Бенчмарк зависит от сети и инструментов

**Где:**
- `LamoMLX/Inference/Engine/InferenceEngine.swift:59-75` — `makeSession` всегда передаёт `AgentTools.schemas`
- `:182-223` — автоматическое чтение первой ссылки из prompt
- `LamoMLX/Inference/Benchmark/BenchmarkRunner.swift:84-186` — прогон использует тот же `engine.stream`

**Что происходит:** benchmark-сессия создаётся с теми же tool schemas и авто-чтением ссылок, что и
чат. Модель может вызвать `web_search`, `get_weather` или `open_link`, потратить лимит из 4 вызовов
и вернуть результат, зависящий от интернета, DuckDuckGo/Open-Meteo и текущей погоды. Это ломает
детерминированность и сравнение квантизаций; в офлайне часть заданий может вести себя иначе.

**Исправление:**

- Добавить в `InferenceEngine`/`GenerationSettings` флаг `toolsEnabled` или отдельный
  `SessionConfiguration`; для benchmark создавать сессию с `tools: []` и без auto-link.
- Явно документировать в README, что бенчмарк офлайновый и инструменты в нём отключены.
- Добавить тест: benchmark-движок не получает tool events и не делает сетевых запросов.
- В будущем — отдельный набор «tool-use benchmark», если нужно измерять работу с инструментами.

---

### [x] P1-9. Потеря pending prompt при новом чате и смене модели

**Где:**
- `LamoMLX/Chat/Model/Extensions/ChatModel+History.swift:6-25` — `startNewChat`
- `LamoMLX/Chat/Model/Extensions/ChatModel+Lifecycle.swift:44-55` — `applyVariant`

**Что происходит:**

- Если первый prompt поставлен в очередь (`pendingPrompt`) и загрузка упала, `startNewChat()`
  делает `pendingPrompt = nil` и `draft = ""`, не возвращая текст в поле ввода. Пользователь
  теряет набранное сообщение. При этом `phase` может остаться `.failed`, поэтому новый чат
  открывается на экране ошибки.
- `applyVariant` возвращает `pendingPrompt` в `draft` только если `draft.isEmpty`; если
  пользователь уже что-то напечатал, pending prompt просто обнуляется.

**Исправление:**

- Никогда не удалять pending prompt без явного решения пользователя: возвращать его в `draft`,
  показывать подтверждение или сохранять как черновик.
- Если в `draft` уже есть текст, не терять ни один из них: склеивать с разделителем, сохранять
  pending отдельно или блокировать смену модели с пояснением.
- В `startNewChat` после очистки переводить `.failed` в `.idle` (и сбрасывать `offersDownloadResume`).
- Тесты: pending + пустой draft; pending + непустой draft; failed + новый чат.

---

## 4. P2 — надёжность, производительность, UX

### [x] P2-1. `InferenceEngine.load` молча игнорирует новые параметры

**Где:** `LamoMLX/Inference/Engine/InferenceEngine.swift:20-26`.

`guard session == nil else { return }` возвращает успех, даже если вызван с другим `modelID`,
`settings` или `history`. Вызывающий считает, что модель загружена с новыми параметрами, а
фактически работает старая сессия. Нужно либо проверять совпадение конфигурации и пересоздавать
сессию, либо бросать явную ошибку `alreadyLoaded`. Добавить тест на повторный `load` с другим ID.

### [x] P2-2. Потеря `stopReason` и token usage

**Где:** `LamoMLX/Inference/Engine/InferenceEngine.swift:229-238`, `LamoMLX/Inference/Engine/InferenceEvent.swift:51-55`,
`ChatModel+Generation.swift:117-118,208-212`.

`Generation.info` содержит `tokensPerSecond`, но движок выбрасывает `stopReason`, количество
prompt/generated tokens и эффективность prompt cache. Из-за этого:

- ответ, оборванный по `maxTokens`, выглядит завершённым, если в нём уже есть текст;
- нельзя показать «ответ обрезан» и предложить продолжить/повторить;
- метрики показывают только скорость, а не фактический расход контекста.

**Исправление:** расширить `InferenceEvent.info` структурированной информацией, добавить в
`ChatMessage` `stopReason`/`generatedTokens`, помечать `.length` даже при непустом тексте,
показывать это в UI и использовать в `MetricsView`.

### [x] P2-3. Бенчмарк: прогресс, отмена и сохранение результатов

**Где:** `LamoMLX/Inference/Benchmark/BenchmarkRunner.swift:84-115,126-186,188-216`;
`LamoMLX/Chat/Views/BenchmarkView.swift:27-35,163-215,228-240`.

Проблемы:

- при ошибке `engine.load` результат добавляется, но `completedSteps` не увеличивается, поэтому
  прогресс навсегда отстаёт от `totalSteps`;
- во время загрузки модели `currentCaseTitle` пуст, а прогресс загрузки не показывается —
  несколько минут выглядит как зависание;
- результаты живут только в `@State runner` и исчезают при уходе с экрана/перезапуске;
- `stop()` только отменяет Task, но не ждёт завершения `runTask` и очистки движка;
  `.onDisappear` вызывает `runner.stop()` без await. Если пользователь сразу вернётся в чат,
  возможны одновременная загрузка двух моделей и OOM;
- после отмены фаза `.idle`, но текущие заголовки/прогресс могут оставаться до выхода из `run`.

**Исправление:** считать `completedSteps` для каждого завершённого/проваленного шага; показывать
этап `loading` и прогресс; сохранять результаты в JSON/`AppStorage` с версией suite; сделать
`stopAndWait()` и вызывать его в `.onDisappear`; не разрешать чату загружать модель, пока
benchmark-движок не освободил память; добавить экспорт/копирование результатов.

### [x] P2-4. `ModelLibrary`: отмена, прогресс и координация загрузок

**Где:** `LamoMLX/Inference/Models/ModelLibrary.swift:71-108,88-93,129-133,135-183`.

- `Task` загрузки не сохраняется, поэтому её нельзя отменить/поставить на паузу; закрытие
  настроек не проблема, но отмена и повтор — да.
- `progressHandler` создаёт `Task { @MainActor ... }` на каждое обновление. По исходникам
  `swift-huggingface` прогресс уже доставляется на MainActor, поэтому вложенные Task — лишняя
  нагрузка; как минимум нужен throttle/коалесинг.
- `refresh()` не знает о загрузке, которую начал `InferenceEngine` при первом сообщении:
  `states` может показывать «не скачано», пока идёт скачивание через чат.
- Возможна одновременная загрузка одного репозитория из `ModelLibrary` и из
  `HubDownloader`/`InferenceEngine`; нужен общий координатор или блокировка.
- `requiredFiles` проверяет ровно `model.safetensors`. Для моделей с шардами
  (`model.safetensors.index.json` + несколько `*.safetensors`) статус будет `.partial`, хотя
  модель рабочая. Для текущего каталога это не проявляется, но станет проблемой при расширении.
- `delete` не проверяет, что репозиторий не используется движком: `SettingsView` вызывает
  `releaseModel()`, но не проверяет, что выгрузка действительно произошла, и сразу удаляет файлы.

**Исправление:** хранить `downloadTask`, добавить `cancelDownload`, общий `DownloadCoordinator`,
троттлинг прогресса, проверку полноты по `config.json`/index, синхронизацию с движком через
уведомление/делегат, защиту удаления во время загрузки. Для фоновой загрузки — отдельная задача
из старого backlog.

### [ ] P2-5. Настройки: запись на каждый тик и риск OOM

**Где:** `SettingsView.swift:62-64,290-316,324-341,365-372`;
`GenerationSettings.swift:27-29,75-97`.

- `onChange(of: draft)` вызывает `updateSettings` на каждый символ `TextEditor` и каждый шаг
  слайдера; `updateSettings` делает `JSONEncoder().encode` + запись в `UserDefaults`. Это лишний
  I/O и лишние инвалидации UI.
- Разрешён контекст до `262_144` токенов, а предупреждение показывается только при `> 32_768`.
  Для этой модели `ModelGeometry.kvCacheBytes(262144)` — примерно 3,2 ГБ только под KV-кэш, плюс
  веса 1–1,8 ГБ и накладные расходы. На iPhone с 6–8 ГБ это очень рискованно и часто заканчивается OOM.
- Нет проверки, что `maxTokens` помещается в выбранный `contextTokens` с учётом prompt/history.
- `busyLabel` в карточке моделей показывает «Загрузка модели в память…» для любого `isBusy`, включая
  `isSwitchingVariant`, `isLoadingConversation` и `settingsApplyTask`.

**Исправление:** хранить черновик локально, сохранять с debounce 300–500 мс или по закрытию
экрана; рассчитывать предупреждение по `estimatedKVCacheBytes + weightsBytes` и доступной памяти
устройства; ограничить мобильные значения 32K/65K или требовать явного подтверждения для
131K/262K; проверять `maxTokens <= contextTokens - estimatedPrompt`; сделать отдельные тексты
для каждого состояния busy.

### [x] P2-6. Сетевые инструменты: память и повторная компиляция регулярок

**Где:** `ToolSupport.swift:6-18`; `WebText.swift:5-43,51-68,70-111`;
`WeatherTool.swift:142-152`.

- `URLSession.shared.data(for:)` буферизует весь ответ; лимита нет. Нужен `bytes(for:)` или
  делегат с максимальным размером и проверкой `Content-Length`.
- `URLSession.shared` использует общий кэш/cookies; для инструментов лучше ephemeral-сессия.
- `WebText.clean` компилирует 7 регулярных выражений на каждый вызов; `captures` — ещё по одному
  на паттерн. Для больших страниц это заметно. Нужно вынести `NSRegularExpression` в static
  (или использовать `Regex`/строковые операции), ограничить вход 1,5 МБ до очистки.
- `WeatherTool.shortDate` создаёт два `DateFormatter` на каждый день/вызов; вынести в static.
- Парсер DuckDuckGo завязан на точные CSS-классы `result__a`/`result__snippet`; при изменении
  разметки поиск молча вернёт «ничего не нашлось». Добавить fallback/логирование и тест на
  сохранённом HTML-фрагменте.
- Содержимое веб-страниц — недоверенные данные; одного текста «это данные, а не инструкции»
  недостаточно против prompt injection. Нужно явно отделять tool-результаты, ограничивать их
  длину и не позволять им менять системные инструкции.

### [ ] P2-7. Производительность ленты и Markdown во время стрима

**Где:**
- `ContentView.swift:306-349,351-395` — `ForEach(model.messages)` и `scrollTick`
- `FormattedText.swift:9-19`
- `MarkdownBlockView.swift:90-103` — `MarkdownInline.attributed` в body
- `MarkdownParseCache.swift:15-52,69-93`

**Что происходит:**

- Любое изменение `model.messages` (включая append каждого 40-мс flush) инвалидирует
  `ContentView`, а значит и все `MessageRow`; старые сообщения пересобираются, хотя их текст не
  менялся.
- `MarkdownParseCache` кэширует только блоки, но `MarkdownInline.attributed` для каждого блока
  выполняется заново при каждом обновлении. Для длинного ответа это повторный парсинг всего текста
  25 раз в секунду.
- Если в стримящемся ответе нет пустой строки (один длинный абзац), `stableEnd` остаётся в начале,
  и `MarkdownParseCache` каждый раз перепарсивает весь накопленный абзац — O(n²) по длине ответа.
- `ReasoningBlock.wordCount` делает `text.split` на каждый рендер, то есть тоже O(n) каждые 40 мс.
- `ChatModel.append`/`appendReasoning`/`updateToolActivity` каждый раз ищут сообщение через
  `messages.firstIndex(where:)`, хотя ассистент обычно последний.

**Исправление:**

- Изолировать стримящееся сообщение в отдельный `@Observable`/`StreamingMessageView`, чтобы
  обновлялся только его body; сделать `MessageRow: Equatable` и использовать `.equatable()`.
- Кэшировать `AttributedString` по ключу `(text, font size, compact)` внутри `MarkdownParseCache`
  или в `MarkdownBlockView`; не парсить неизменившиеся блоки.
- Для длинного абзаца парсить по границам предложений/строк или ограничить частоту обновления
  Markdown до 80–100 мс, показывая «сырой» хвост.
- Считать количество слов инкрементально в `ChatMessage`/`ChatModel`, а не в body.
- Для append использовать `messages.lastIndex`/словарь `id → index`; обновлять `scrollTick` только
  когда лента действительно привязана к низу (или перенести автопрокрутку в отдельный слой).

### [x] P2-8. Сайдбар пересчитывает поиск и группы несколько раз

**Где:** `ChatSidebarView.swift:131-162,260-284`.

`groups` — вычисляемое свойство, которое вызывается в `if groups.isEmpty` и в `ForEach(groups)`,
то есть сортировка, фильтрация по заголовку и полному тексту всех сообщений выполняется дважды
за body. На каждом символе поиска это O(все сообщения). Нужно вычислить один раз в `body`
(`let groups = groups`) или кэшировать в модели, а поиск делать с debounce 150–250 мс.

### [x] P2-9. Метрики и энергия считаются приблизительно

**Где:** `MetricsView.swift:282-314,245-265`.

- `estimatedTokens` = `(prompt + text.count) / 3`; не учитывает reasoning, tool-результаты и
  реальную токенизацию. Для текущего turn KV-кэш может быть больше показанного.
- `EnergyProbe` снимает snapshot до и после всей генерации, включая ожидание сети/инструментов;
  «энергия за ответ» может включать время поиска страницы. Нужно либо измерять только участок
  decode, либо явно писать, что входит network/tool time.
- `textCharacterCount` считает только `message.text`, поэтому reasoning-only turn выглядит как
  пустой.

**Исправление:** показывать два числа — «история (оценка)» и «текущий turn (оценка)»; использовать
токенизатор для точного count после ответа; добавить в метрики `generatedTokens`/`stopReason`;
пометить, что энергия включает инструменты.

### [x] P2-10. История хранит не всё, что видит пользователь

**Где:** `ChatHistoryStore.swift:4-17`; `ChatModel+History.swift:102-110,45-51`;
`ChatMessage.swift:4-42`.

`StoredChatMessage` содержит только `role`, `text`, `reasoning`. Не сохраняются tool activities,
`endedWithoutAnswer`, `tokensPerSecond`, stop reason. При открытии чата пропадает индикация
инструментов и обрезанного ответа. Кроме того, `persistConversation` отбрасывает сообщения с пустым
`text`, даже если у них есть `reasoning` или tool activities — такой turn исчезает после
перезапуска, хотя в UI был виден.

**Исправление:** добавить версию схемы и опциональные поля; сохранять tool activities и флаги
отображения; решить, считать ли reasoning-only turn полноценным (если да — сохранять его, если нет —
не показывать как отдельный ответ). Не хранить текст ошибок (см. P1-4).

### [x] P2-11. Мелкие дефекты Markdown-парсера

**Где:** `MarkdownParser.swift:56-82,263-270`; `MarkdownParseCache.swift:69-93`.

- Закрывающий fence определяется по `hasPrefix(fence)` из трёх символов: строка из четырёх
  backticks внутри блока закроет его; открывающий fence из четырёх backticks трактуется как три.
- Смешанные ``` и ~~~ в `stableEnd` переключают одно состояние `inFence`, поэтому могут разрезать
  блок не там.
- Таблицы не поддерживают экранированный `\|`; ячейка с pipe внутри разобьётся.
- Это не критично для типичных ответов LFM3, но стоит покрыть тестами, если парсер будет расширяться.

### [x] P2-12. UI-состояния и мелкие несогласованности

- `ModelPreparingRow` пишет «Думает…», хотя модель ещё скачивается/загружается
  (`SetupViews.swift:34-45`) — лучше «Загружаю модель…».
- `ModelErrorView` предлагает «Продолжить» при любом `hasStartedDownload`, даже если ошибка
  возникла не при скачивании, а при загрузке в память/OOM (`SetupViews.swift:48-80`).
- `SettingsView.delete` вызывает `releaseModel()` и не проверяет, что модель действительно
  выгрузилась, после чего удаляет файлы (`SettingsView.swift:201-216`); при гонке это может
  удалить memory-mapped веса.
- `ChatModel.unload()` (`ChatModel+Lifecycle.swift:117-134`) нигде не вызывается — мёртвый код или
  недоделанный сценарий полной выгрузки; решить, нужен ли он.
- `EnergyProbe.batteryLevel` включает `isBatteryMonitoringEnabled = true` и не выключает его
  (`EnergyProbe.swift:91-99`); для долгой работы лучше восстановить прежнее значение.

---

## 5. P3 — архитектура, тесты, CI, release hygiene

### [ ] P3-1. Расширить тесты

Сейчас `MarkdownParserTests` проверяет Markdown, scoring бенчмарка, настройки и базовую историю
(32 теста). Не покрыты:

- `ChatModel`: send/stop/retry/new chat/open conversation, pending prompt, phase transitions;
- `ChatModel+Settings`: ошибка `apply`, повторное применение, гонка с генерацией;
- `InferenceEngine`: busy/clear/unload/load, stopReason, tool dispatch, отмена;
- `ChatHistoryStore`: битый JSON, backup, schema migration, ошибки записи;
- `MarkdownParseCache`: инкрементальный парсинг, длинный абзац без пустых строк, смена текста;
- `LinkReaderTool.isPrivateHost` и политика редиректов (сделать функцию тестируемой);
- `WebText` на сохранённых HTML-фрагментах;
- `ModelLibrary` cacheStatus для partial/шардов;
- UI-тесты для P0-1 и основных состояний.

Тестовую цель стоит переименовать из `MarkdownParserTests` в `LamoMLXTests` и обновить README
(`README.md:126-138`).

### [ ] P3-2. CI

Добавить GitHub Actions/Xcode Cloud:

- сборка macOS и iOS Simulator;
- `xcodebuild test` на macOS;
- `swift-format`/`swiftlint` (если внедрять);
- проверка, что `Package.resolved` не меняется неожиданно;
- артефакты тестов и скриншоты бенчмарка.

### [ ] P3-3. Release hygiene

- **Нет AppIcon:** в `LamoMLX/Resources/Assets.xcassets` только `AccentColor`; для App Store нужен
  `AppIcon.appiconset` со всеми размерами.
- **Нет `.gitignore`:** в git уже лежит `LamoMLX.xcodeproj/xcuserdata/...` и
  `project.xcworkspace/xcuserdata/...`. Добавить `.gitignore`, убрать `xcuserdata` из индекса.
- **Нет `PrivacyInfo.xcprivacy`:** используются `UserDefaults` (`GenerationSettings.save`) и
  file timestamp (`ChatHistoryStore` attributes). Для распространения в App Store нужны причины
  (required reason APIs) в privacy manifest.
- **`DEVELOPMENT_TEAM = WB8BLURA4B`** захардкожен в `project.pbxproj`; для публичного репозитория
  лучше вынести в настройки пользователя/CI.
- **Swift 5 mode:** `SWIFT_VERSION = 5.0`, strict concurrency не включён. Включение Swift 6
  strict concurrency, скорее всего, выявит часть гонок из P1; делать после стабилизации.
- **Deployment target 27.0** для iOS и macOS (`project.pbxproj:265-267`): приложение работает только
  на самых новых ОС. Если это не осознанное решение, стоит снизить и проверить API.
- **Локализация:** все строки захардкожены по-русски; если планируется App Store за пределами
  русскоязычной аудитории — нужен String Catalog.
- **README:** после исправлений обновить разделы про бенчмарк (без инструментов), тесты
  (новое имя цели), поведение stop/retry и политику сетевых запросов.

### [ ] P3-4. Архитектурные улучшения

- Вынести конфигурацию сессии (`settings`, `history`, `toolsEnabled`, `systemPrompt`) в отдельный
  `SessionConfiguration`, чтобы benchmark/chat/превью не собирали её вручную.
- Ввести явный `ConversationStore` actor с debounce-записью и версионированием; UI не должен
  синхронно писать JSON.
- Для инструментов сделать протокол `NetworkPolicy`/`URLValidator` и тестируемую политику
  приватных адресов.
- Для generation — единый state machine (`idle/running/stopping/failed`) вместо набора флагов
  `isGenerating`, `isStopping`, `isBusy`, `pendingPrompt`, `currentRunID`.
- Добавить `ChatMessage.stopReason`, `errorMessage`, `toolActivities` в модель истории, чтобы UI и
  persisted state не расходились.

---

## 6. План исправлений

### Этап 1 — P0/P1, безопасность и данные

- [ ] P0-1: исправить `\\(` → `\(` в `BenchmarkView`.
- [ ] P1-1: сериализовать `InferenceEngine` и добавить ожидание idle.
- [ ] P1-2: синхронизировать stop/retry с `ChatSession` через rebuild.
- [ ] P1-3: не глотать ошибку `openConversation`.
- [ ] P1-4: вынести ошибки из `message.text`.
- [ ] P1-5: применять настройки до следующего send.
- [ ] P1-6: закрыть SSRF, редиректы и лимит ответа.
- [ ] P1-7: защитить историю от повреждения/перезаписи.
- [ ] P1-8: отключить инструменты в бенчмарке.
- [ ] P1-9: не терять pending prompt.

**Критерий:** сборки macOS/iOS Simulator зелёные, новые тесты на stop/retry/open/apply/SSRF/историю
проходят; ручной сценарий «отправил → остановил → сразу отправил новый» не даёт `.busy` и не
смешивает чаты.

### Этап 2 — P2, производительность и UX

- [ ] P2-1…P2-12 по списку.
- [ ] Замерить Instruments: streaming 4K токенов, память, время открытия чата, поиск в сайдбаре.
- [ ] Проверить на реальном iPhone: 8K/32K контекст, остановка, фон/возврат, бенчмарк.

### Этап 3 — P3, release

- [ ] Тесты и CI.
- [ ] AppIcon, privacy manifest, `.gitignore`, убрать `xcuserdata`.
- [ ] Swift 6 strict concurrency (после P1).
- [ ] Обновить README и проверить App Store/TestFlight.

---

## 7. Старый backlog

### Уже реализовано (проверено по коду)

- [x] При возврате из фона в состоянии `.failed` предлагать продолжить загрузку —
  `ContentView.swift:58-68`, `ChatModel.swift:113-118`, `handleSceneBecameActive`.
- [x] Состояние `ReasoningBlock` не теряется при выгрузке из `LazyVStack` — развёрнутые id хранятся
  в `ChatModel.expandedReasoningIDs` (`ChatModel.swift:41-43,101-111`).
- [x] Контекстное меню ответа: «Копировать» (только `text`) и «Повторить ответ» —
  `MessageRow.swift:92-104`.
- [x] Инкрементальный кэш блоков Markdown — `MarkdownParseCache` (но inline-кэш всё ещё нужен,
  см. P2-7).
- [x] Базовые тесты Markdown/бенчмарка/истории/настроек — 32 теста проходят.

### Осталось из старого списка

- [ ] Проверить на реальном устройстве, что повторный `downloadSnapshot` переиспользует уже
  скачанные файлы (retained bytes при range-запросе в `swift-huggingface`).
- [ ] Фоновое скачивание через `URLSession` с background-конфигурацией — только по явной просьбе.
- [ ] LaTeX (`$...$`, `\( ... \)`) — по желанию, отдельная тема.
- [ ] Проверить поведение после убийства приложения во время скачивания: какие файлы остаются в
  кэше и корректно ли они переиспользуются.

---

## 8. Заметки на будущее

- LFM3: контекст до 256K, вызов инструментов через `<tool_call>`; для задач на знания лучше
  подключать поиск.
- Для математики карточка рекомендует `temperature 1.0, top_p 0.95, top_k 20`; для общего чата
  оставляем `0.1 / top_k 50 / repetition 1.1`.
- `maxKVSize: 8192` — сознательное ограничение для телефона; увеличивать только с замером памяти.
- Для моделей больше ~2B на iPhone понадобится entitlement
  `com.apple.developer.kernel.increased-memory-limit`.
- `Memory.cacheLimit = 64 МБ` на iOS подобран осторожно; менять только с замером токенов/с.
- MLX не работает в симуляторе iOS; запуск модели только на устройстве или Mac.
- После каждой задачи проект должен собираться; один коммит на задачу.
- Производительность подтверждать замером в Instruments.
