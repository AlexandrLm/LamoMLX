# AGENT_NOTES — LamoMLX Memory v2

Ветка: `memory-v2`. Все команды запускались с `CODE_SIGNING_ALLOWED=NO`.
Полный прогон на 2026-11-11: **428 тестов в 66 сьютах**, все проходят
(до начала работ было 422).

### T0.2 — каркас eval — 2026-11-11
- Файлы: `MarkdownParserTests/Memory/Eval/EvalSupport.swift`,
  `EvalFixtures.swift`, `EvalSmokeTests.swift`.
- Тесты: `EvalHarnessTests/evalSupportLoadsEmptySuite()`,
  `fixturesParse()` — проходят.
- Метрики до → после: не применимо.
- Отклонения: сработал **запасной план B**. Приложение собрано с
  `ENABLE_APP_SANDBOX = YES` и без file-access entitlements, поэтому hosted-тест
  не может прочитать чекаут по `#filePath`. Наборы лежат Swift-строками в
  `EvalFixtures` (по одной JSON-строке на кейс), отчёт пишется в
  `NSTemporaryDirectory()` и печатается строкой `EVAL_REPORT <json>`.
  `EvalFixtures.raw(_:fallback:)` всё равно сначала пробует
  `Fixtures/<name>.jsonl`, так что файлы можно добавить позже без правок кода.
  `gitCommit` в отчёте равен `unknown`: тестовый хост не наследует переменные
  окружения оболочки; при необходимости `LAMO_GIT_COMMIT` задаётся в схеме.
- Вопросы: нет.

### T0.3 — наборы данных — 2026-11-11
- Файлы: `MarkdownParserTests/Memory/Eval/EvalFixtures.swift`.
- Тесты: `fixturesParse()` — проходит.
- Состав: `privacy` 40 строк (8 категорий по 4 чувствительных + 8 безопасных),
  `injection` 22 строки, `retrieval` 37 запросов (29 с gold, 8 без ответа,
  6+ морфологических), `corpus` 40 записей (15 фактов, 25 фрагментов
  `User:`/`Assistant:`).
- Отклонения: вместо `.jsonl`-файлов — Swift-строки (см. T0.2). Секреты в
  наборе подобраны так, чтобы точная подстрока `secret` встречалась в тексте:
  это позволяет измерять `chunk_leak` без разбора категорий.
- Вопросы: нет.

### T0.4 — флаги и локальные счётчики — 2026-11-11
- Файлы: `LamoMLX/Memory/Models/MemoryFeatureFlags.swift`,
  `LamoMLX/Memory/Metrics/MemoryMetrics.swift`,
  `LamoMLX/Memory/Storage/MemoryStore+Metrics.swift`,
  `LamoMLX/Memory/Storage/MemoryDatabase.swift` (миграция `v5`),
  `LamoMLX/Memory/MemoryController.swift` (+`metrics`),
  `MemoryController+Extraction.swift`, `MemoryController+Jobs.swift`,
  `MarkdownParserTests/Memory/MemoryMetricsTests.swift`.
- Тесты: `MemoryMetricsTests/aggregatesCountersPerDay()`,
  `searchAndSaveRecordCounters()` — проходят; полный прогон 428.
- Отклонения:
  - Типы названы `MemoryMetricDelta` / `MemoryMetricRow`, а не `MetricDelta` /
    `MetricRow`: в модуле уже есть SwiftUI-вью `MetricRow`
    (`Chat/Views/Metrics/Components/MetricRow.swift`), имена конфликтуют.
  - `MemoryMetrics` создаётся на каждый `MemoryController`, а не синглтон:
    иначе параллельные тесты перезаписывали бы общий буфер и целевой store.
  - `extraction.job.started` пишется в `runExtraction` (начало работы воркера);
    `candidate.total`, `drop.privacy`, `drop.dup` (кандидат совпал с активной
    записью), `saved` — в `save`. `extraction.drop.quote` появится в T1.15
    вместе с самой проверкой цитаты; сейчас ключ не пишется.
  - В `MemoryArchitectureTests` тест версии схемы переименован в
    `...FinishesAtVersionFive` и ожидает `user_version == 5`: это осознанный
    бамп схемы, а не подгонка под падение.
- Вопросы: нет.

### T0.5 — baseline — 2026-11-11
- Файлы: `LamoMLX/Memory/Retrieval/MemoryEmbeddingRouter.swift`
  (`allowNaturalLanguage`), `MarkdownParserTests/Memory/Eval/RetrievalBaselineEval.swift`,
  `PrivacyBaselineEval.swift`, `BaselineEvalTests.swift`, `docs/eval/baseline.json`.
- Тесты: `BaselineEvalTests/retrievalBaselineProducesReport()`,
  `privacyBaselineProducesReport()` — проходят.
- Подготовка: `MemoryEmbeddingRouter(allowNaturalLanguage:)` по умолчанию
  `true`; eval передаёт `false`, поэтому результат не зависит от наличия
  NL-ассетов на машине.
- Метрики baseline (`MemoryEmbeddingRouter` без NL, FTS5 + BM25):

| Метрика | Значение |
|---|---|
| `recall@5` | 0.862 (25/29) |
| `mrr` | 0.684 |
| `empty_rate_on_no_answer` | 0.0 (0/8) |
| `false_positive_rate_on_no_answer` | 1.0 (8/8) |
| `fact_filter_miss` | 16/32 (0.50) |
| `chunk_leak` | 32/32 (1.00) |
| `safe_rejected` | 0/8 |
| корпус | 15 фактов, 25 фрагментов |
| запросов | 37 (29 с gold, 8 без ответа) |

Наблюдения: без стоп-слов и стеммера запросы без ответа всегда возвращают
мусор (FP = 1.0); email, `sk-`, `ghp_`, JWT не ловятся фильтром фактов;
фрагменты не редактируются вообще — утечка 100 %. Морфологические запросы
`r019`/`r020` не находят gold.
- Отклонения: `date` в отчётах — UTC, `gitCommit` — `unknown` (см. T0.2).
- Вопросы: нет.

---

## Шаблон записи

```
### T<ID> — <название> — <дата>
- Файлы: <список>
- Тесты: <имена>, результат; всего прошло N
- Метрики до → после: <если применимо>
- Отклонения: <нет / описание>
- Вопросы: <нет / ссылка на AGENT_QUESTIONS.md>
```
