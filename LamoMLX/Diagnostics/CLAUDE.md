# Diagnostics

Smoke-тесты и бенчмарки из собранного приложения.

Флаги разбираются в `App/MyApp.swift` (`init`, до появления окна) и `App/LaunchMode.swift`. Диагностика и тесты никогда не открывают чаты, блокноты и настройки пользователя: `AppServices.isolated()`. Smoke-тесты есть только в DEBUG и сами вызывают `exit()`:

```bash
# текст: загрузка модели и два последовательных ответа
LamoMLX.app/Contents/MacOS/LamoMLX --smoke-test

# модель Apple: чат, картинка, название, инструмент, переполнение окна; нужен включённый
# Apple Intelligence, иначе код 2. LAMOMLX_SMOKE_RUSSIAN=1 — только вопрос по-русски
LAMOMLX_VARIANT_ID=apple.system-language-model \
  LamoMLX.app/Contents/MacOS/LamoMLX --smoke-test

# сетевые инструменты без загрузки модели
LamoMLX.app/Contents/MacOS/LamoMLX --tools-smoke-test

# поиск на настоящей модели: ищет ли она, когда надо, молчит ли, когда не надо, верен ли ответ
LAMOMLX_SEARCH_PROVIDER=wikipedia LAMOMLX_VARIANT_ID=LiquidAI/LFM3-1.7B-MLX-4bit \
  LamoMLX.app/Contents/MacOS/LamoMLX --search-smoke-test

# VL: ответ по картинке и текстовый вопрос по истории
LAMOMLX_VL_MODEL_DIR=/path/to/LFM3-VL-2B-OptiQ-4bit \
  LamoMLX.app/Contents/MacOS/LamoMLX --vl-smoke-test

# длинный чат: окно 4K заполняется до сжатия, затем вопрос о фактах из первого сообщения
LAMOMLX_VARIANT_ID=mlx-community/Qwen3.5-2B-4bit \
  LamoMLX.app/Contents/MacOS/LamoMLX --chat-context-smoke-test

# агент: приложение с нуля, правка, вопрос без правок, поиск ошибки в трёх файлах;
# готовые страницы открываются, кнопки нажимаются
# (короткие буферы MLX ускоряют отладочную сборку, см. «Тесты» в корневом CLAUDE.md)
MLX_MAX_OPS_PER_BUFFER=8 LamoMLX.app/Contents/MacOS/LamoMLX --agent-smoke-test

# звонок без звука: синтезированный собеседник спрашивает, перебивает, поддакивает;
# печатает, что услышано, что отвечено и сколько пришлось ждать
MLX_MAX_OPS_PER_BUFFER=8 LamoMLX.app/Contents/MacOS/LamoMLX --voice-smoke-test

# блокнот: индексация Markdown и PDF, ответы целиком и по фрагментам,
# переиспользование префикса, проверка цитат и «нет в источниках»
LAMOMLX_VARIANT_ID=mlx-community/Qwen3.5-2B-4bit \
  LamoMLX.app/Contents/MacOS/LamoMLX --notebook-smoke-test
```

`--agent-smoke-test`: `LAMOMLX_AGENT_ONLY=5,6` оставляет только эти задачи, `LAMOMLX_AGENT_FILES=1` печатает готовые файлы, `LAMOMLX_SMOKE_THINKING=0` выключает рассуждения, `LAMOMLX_CONTEXT_TOKENS=4096` заставляет агента сменить окно посреди работы, `LAMOMLX_AGENT_PROMPT="Расписание уроков|Dice"` делает вместо задач эти приложения (смотрите файлы глазами: проверяются только ошибки страницы). Модель не скачивается. Результат зависит от модели: LFM3 1.7B 4bit решает не все задачи и от запуска к запуску разные, поэтому после правок сравнивайте несколько запусков на той же модели. Большинство задач похоже на образцы (`AgentRecipe`), поэтому о качестве на новых просьбах они не говорят: для этого берите `LAMOMLX_AGENT_PROMPT` с тем, чего среди образцов нет. Задача 4 — старый проект из трёх файлов, остальные — один файл.

`--search-smoke-test`: `LAMOMLX_SEARCH_QUERY="запрос|второй"` без модели печатает то, что она получила бы; `LAMOMLX_SEARCH_ONLY=1,3` оставляет эти вопросы. Tavily без `LAMOMLX_TAVILY_KEY` идёт в пробном режиме сервиса (только DEBUG); его хватает на несколько вопросов, дальше отвечает Википедия. Вердикт `OK` ищет в ответе только ключевые слова: сами ответы тоже читайте. С Википедией между вопросами пауза 20 с: без контакта в User-Agent она даёт 10 запросов в минуту. Ответы на вопросы о свежих фактах со временем устаревают — обновляйте `facts`.

`--voice-smoke-test` идёт в реальном времени, около двух минут. `LAMOMLX_VOICE_ONLY=1,4` оставляет только эти сцены, `LAMOMLX_VOICE_TOOLS=1` добавляет вопрос о погоде (нужна сеть), `LAMOMLX_VOICE_SAY="90 км/ч|1961 год"` вместо звонка произносит строки и печатает, что из них распозналось (`LAMOMLX_VOICE_LANGUAGE=en` — на другом языке, `LAMOMLX_VOICE_SPEED=0.8` — медленнее), `LAMOMLX_VOICE_DOWNLOAD=1` сначала скачивает модели голоса.

`--audio-overview-smoke-test` пишет и озвучивает аудиообзор документа `LAMOMLX_AUDIO_SOURCE` в файл `LAMOMLX_AUDIO_OUT`, рядом кладёт расшифровку. Голос должен быть скачан; `LAMOMLX_VOICE_DIR` (только DEBUG) указывает на другую папку с моделями голоса и распознавания.

`--notebook-smoke-test` не скачивает модель: если её нет в кэше, тест печатает список скачанных и выходит с кодом 2. `LAMOMLX_NOTEBOOK_ONLY=<n>` оставляет один вопрос, `LAMOMLX_NOTEBOOK_RAW=1` печатает сырой ответ, `LAMOMLX_NOTEBOOK_INGEST=/path/file.pdf` только индексирует файл без модели и раз в полсекунды печатает footprint процесса (проверка памяти на больших документах). Приложение в песочнице видит только свой кэш Hugging Face; чтобы проверить модели из `~/.cache/huggingface`, соберите диагностическую копию в отдельную DerivedData с `ENABLE_APP_SANDBOX=NO` и `CODE_SIGN_ENTITLEMENTS`, указывающим на копию `Config/LamoMLX.entitlements` без ключа `app-sandbox`, и запустите её с `HF_HUB_CACHE=~/.cache/huggingface/hub`. **Без диагностического флага такую копию не запускайте:** она откроется как обычное приложение и создаст базы в `~/Library/Application Support/LamoMLX`. Неизвестный флаг вроде `--help` считается обычным запуском.

В DEBUG вариант модели выбирается через `LAMOMLX_VARIANT_ID` (например, `LiquidAI/LFM3-1.7B-MLX-8bit`); параметры smoke-генерации — `LAMOMLX_SMOKE_*` (`LAMOMLX_SMOKE_THINKING=0` выключает рассуждения). `LAMOMLX_DRAFT_ID=<репозиторий ускорителя>` включает ускоритель в `--smoke-test` и `--chat-context-smoke-test`.

`--screen <имя>` (DEBUG) показывает один экран с примерами вместо данных пользователя (`ScreenGallery`): без модели, поэтому и в симуляторе. Имена — `ScreenGallery.Screen`, `components` — все общие части интерфейса. Тот же набор открывается в предпросмотре Xcode. После правок в `DesignSystem` сравните экраны друг с другом в светлой и тёмной теме, на iPhone и iPad и с самым крупным текстом:

```bash
xcrun simctl launch booted com.personalteam.LamoMLX --screen settings -AppleLanguages "(ru)"
```

Замеры производительности и parity-check работают и в Release (`Diagnostics/PerfBench`):

```bash
LamoMLX.app/Contents/MacOS/LamoMLX --perf-bench - < perf-config.json   # sandbox: конфиг через stdin
LamoMLX.app/Contents/MacOS/LamoMLX --parity-check - --out swift.jsonl --max-tokens 512 < parity_prompts.jsonl
```

Ускорители (спекулятивное декодирование) замеряет `--draft-bench`, тоже в Release: скорость без ускорителя до и после, токены за проход, задержка, пик памяти; `checkLogits` проверяет, что каждый токен — лучший по мнению самой модели, `chat` вместо `prompts` гоняет настоящую сессию с остановкой ответа. Задержку первого токена на следующих сообщениях проверяйте только чатом с длинной историей: на коротком не видно, что история перечитывается целиком. `sampling: "greedy"` в чате сравнивает ответы с обычными. Для LFM3-VL у запроса вместо `tokens` задаются `text` и `image` (путь к файлу), у чата — `chatImages`. Поля конфига — `DraftBenchConfig`. Замер сам отключает App Nap и сон: без этого процесс без окна через полминуты работает вдвое медленнее. У `--perf-bench` такой защиты нет.

```bash
LamoMLX.app/Contents/MacOS/LamoMLX --draft-bench - < draft-config.json
```

На iOS конфиг передаётся аргументом схемы или через `LAMOMLX_PERF_CONFIG`. Веса во время замера не скачиваются; результаты — в `Documents/PerfRuns/<run_id>/`. Замеры на Debug-сборке (`-Onone`) в разы медленнее — для цифр собирайте Release.

`--download-smoke-test` скачивает маленький репозиторий настоящим загрузчиком, обрывает и докачивает.

`LAMOMLX_NOTEBOOK_INGEST=/path/scan.pdf LAMOMLX_NOTEBOOK_OCR=1` читает файл через OvisOCR3 и печатает распознанный текст.

`--notebook-eval` работает и в Release (Debug в разы медленнее), модель берётся из настроек или аргумента `-selectedModelVariantID <id>`:

```bash
python3 Benchmarks/notebook/questions.py
LamoMLX.app/Contents/MacOS/LamoMLX --notebook-eval - --configs gemma+rerank --generate \
  --out out.jsonl < Benchmarks/notebook/bundle.json
python3 Benchmarks/notebook/report.py out.jsonl
```
