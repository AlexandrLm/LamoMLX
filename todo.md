Я посмотрел твой документ «LamoMLX: 30 идей инструментов для модели». Если оценивать именно с точки зрения LAM — локального AI-агента на iPhone с MLX, памятью, навыками и мини-приложениями, — я бы не стал добавлять все 30 инструментов.

Моя главная мысль: LAM должен не просто отвечать на вопросы, а получать доступ к возможностям iPhone и выполнять полезные действия.

У тебя уже есть `web_search`, `open_link` и `get_weather`. Поэтому новые инструменты я бы оценивал по четырём критериям:

- Дают ли они модели доступ к данным, которых она сама не знает?
- Могут ли они выполнять реальные действия?
- Работают ли они локально и приватно?
- Будут ли они востребованы в обычном использовании, а не только в демонстрациях?

Ниже — мой разбор именно твоего списка и того, что я бы добавил сверх него.&#x20;

Вставленный текст(1).txt



## 1. Что я бы точно добавил в LAM

Вот мой личный топ инструментов из твоего списка.

[Document Scanning App UI by Max Williamson on Dribbble](https://images.openai.com/static-rsc-4/pwU_QK-KXmIh-vJy6hhBmcpXolLkxxg-ypBp0sPy7kfyg2Tg2taUBQIP5uTjV3eoQTnC7_7MA4N7rfbjkplHkLKPSabEwTVpu_SzYM_9cvMuSebrY78xAX8cXwlwUQ_pSJS9iuxvC-4wOLdtw-_7o6QgMXZ3BQdeGM5WxjhVqDc?purpose=inline)

1\. `scan_text` — OCR через Apple Vision

Обязательно

Пользователь присылает скриншот, фотографию документа, меню или ошибку. Модель получает текст и может с ним работать.

У тебя уже есть Vision и работа с изображениями, поэтому это скорее интеграция существующей возможности в систему Tools, а не создание чего-то с нуля.


2\. `calendar_free_slots` — работа с календарём

Обязательно

«Найди мне час на тренировку завтра», «Когда я свободен на этой неделе?»

Это уже настоящий агент, который использует личный контекст. В перспективе сюда можно добавить создание событий, но с подтверждением.


3\. `notify_later` — напоминания

Обязательно

«Напомни через 30 минут проверить курицу», «Напомни завтра купить продукты».

Это одна из самых очевидных возможностей для повседневного агента. Локальные уведомления позволяют работать без сервера.


4\. `read_pdf_url` — чтение PDF по ссылке

Обязательно

Очень полезно для учебы, документов, инструкций, договоров и научных статей.

Важный момент: я бы объединил обработку PDF по ссылке и PDF из файлов в один общий инструмент `read_document`.

[Best UI designs, themes, templates and downloadable graphic elements on Dribbble](https://images.openai.com/static-rsc-4/VNzS3qYV0wDa1cfYq2CAJ5FeidwEzc6MWYGk0mAjMUtmEV4aEC--wF-FCzH1rkEEIlYBRCOuaK8ZCVbittzNynSf-uua6aq5eG9pVne1RDhZRghd_K_adal9ttEYyi18Dk4av20JtLJNY9CJFNu9xEw5LcWFWFgJSBG1ZCjz0Rg?purpose=inline)

5\. `transcribe_audio` — локальная расшифровка аудио

Обязательно

«Расшифруй лекцию», «Выдели задачи из голосового», «Сделай конспект записи».

Для полноценного голосового ассистента LAM это особенно важно. Распознавание речи и генерация речи — разные задачи, их стоит проектировать отдельно.

[Ak vám na iPhone, iPade alebo iPode touch chýbajú poznámky - Apple Support (SK)](https://images.openai.com/static-rsc-4/Rekyr2niNLYcvvY_bnlEDx7U4FSED3jBF2zROBYh3jXO8lVMSkRAw3dY2l1GBLb62Gcx1lWIgBUK2r2ei4mpoAb3Y6oeTGhpCebNYmgLvlVvpCsvxvWft5Zfn8Skt2JyAc7gdQU9-o_Oi8CuxjPozD6BelkXpagnyPV1Ct6b5WA?purpose=inline)

6\. `query_own_history` — поиск по собственной истории

Обязательно

«Что мы решили насчет архитектуры памяти?», «Найди тот промпт, который мы писали».

Это особенно ценно для LAM, поскольку у тебя уже есть отдельная система памяти и план использования embedding-модели.

Эти шесть инструментов я бы считал базовыми. Они расширяют возможности модели и делают приложение полезным даже без интернета.

## 2. Что полезно, но я бы не спешил реализовывать

| Инструмент       | Мой вердикт                                                                          |
| ---------------- | ------------------------------------------------------------------------------------ |
| `run_javascript` | Очень полезен для расчетов, преобразования JSON, таблиц и детерминированных операций |
| `run_shortcut`   | Сильный инструмент для интеграции с экосистемой Apple                                |
| `photo_search`   | Отличная функция для личного ассистента, но требует продуманного UX и разрешений     |
| `page_watch`     | Хорошая основа для автономного агента, который следит за изменениями                 |
| `price_watch`    | Потенциально полезная функция, но парсинг цен на разных сайтах будет ненадежным      |
| `rss_digest`     | Может стать самостоятельным мини-приложением внутри LAM                              |
| `where_am_i`     | Полезен для контекста, но не нужен в каждом диалоге                                  |
| `route_eta`      | Хороший инструмент, особенно для поездок, но лучше использовать системные карты      |
| `air_quality`    | Полезен в Корее, особенно для планирования прогулок и пробежек                       |
| `device_health`  | Интересен для технического агента, но не для обычного пользователя                   |

Из этого списка я бы особенно выделил `run_shortcut`.

Почему? Потому что он позволяет не реализовывать десятки отдельных действий. Пользователь уже может создать свои автоматизации в Apple Shortcuts, а LAM сможет использовать их.

Но здесь есть важное ограничение: iOS не дает обычному приложению свободно управлять всеми системными настройками. Запуск Shortcut — это не то же самое, что полный контроль над устройством.

## 3. Что я бы пока убрал из списка

Не потому что это плохие функции, а потому что они дают мало пользы на данном этапе.

| Инструмент         | Почему отложить                                                                                     |
| ------------------ | --------------------------------------------------------------------------------------------------- |
| `motion_context`   | Шаги и активность уже доступны через HealthKit; отдельный инструмент частично дублирует возможности |
| `health_digest`    | Полезен, но требует отдельного UX приватности и не является универсальной функцией агента           |
| `sun_moon`         | Хорошая нишевая функция, но низкая частота использования                                            |
| `weather_history`  | Текущая погода важнее для большинства пользователей                                                 |
| `marine_forecast`  | Очень нишевая функция                                                                               |
| `archive_lookup`   | Интересно для исследователей, но не для первого релиза                                              |
| `ocr_image_url`    | Может быть избыточен, если `open_link` уже умеет загружать изображения и Vision их распознает       |
| `open_food_facts`  | Полезно для отдельного Food Assistant, но не обязательно для основной платформы                     |
| `holiday_calendar` | Лучше сначала реализовать нормальную работу с календарем и датами                                   |
| `git_inspect`      | Отлично для LAM на macOS, но не имеет смысла в iOS-версии                                           |

Отдельно отмечу `file_organize`: я бы не выбрасывал его, но оставил на будущее. Это уже полноценное агентное действие с риском потерять или переместить данные. Нужны предварительный план, подтверждение, журнал и возможность отмены.

# 4. Какие инструменты я бы добавил сверх твоего списка

Вот здесь, на мой взгляд, есть самые интересные идеи.

## A. Инструменты, которые превращают LAM в настоящего агента

`memory_write` — управление памятью

P0

Модель должна не просто искать информацию в памяти, а уметь сохранять новые факты, обновлять старые и удалять ненужные.

Примеры:

- «Запомни, что я предпочитаю короткие ответы».
- «Я больше не использую эту модель».
- «Обнови мой текущий проект».

Это должно работать совместно с твоей embedding-моделью и системой памяти.

Важное отличие: сохранение фактов и поиск по памяти — разные операции.

`skill_discover` — поиск подходящего навыка

P0

Модель получает запрос пользователя и ищет нужный Skill по описанию и embedding-вектору.

Например:

«Подготовь презентацию на корейском» → поиск навыка `korean_presentation`.

«Проанализируй CSV» → поиск навыка `data_analysis`.

Это позволит не загружать все описания Skills в контекст модели одновременно.

`miniapp_discover` — поиск мини-приложений

P0

LAM должен уметь находить мини-приложения по намерению пользователя.

Например:

- «Хочу вести бюджет» → Finance Mini App.
- «Сделай карточки для корейских слов» → Vocabulary Mini App.
- «Нужно отслеживать привычки» → Habit Tracker.

Это важная часть твоей идеи платформы с агентами, навыками и мини-приложениями.

`task_schedule` — планирование задач

P1

Возможность создавать последовательность действий и выполнять их в будущем.

«Каждое утро проверяй новые статьи по MLX и готовь краткую сводку».

Это уже не просто вызов инструмента, а переход к автономному агенту. На iOS нужно учитывать ограничения фонового выполнения и доставки уведомлений.

## B. Инструменты, которые дают LAM доступ к данным iPhone

| Tool              | Что дает                                                                        |
| ----------------- | ------------------------------------------------------------------------------- |
| `contacts_search` | Поиск контактов по имени и другим доступным данным                              |
| `notes_search`    | Поиск по Apple Notes, если выбранная интеграция и разрешения позволяют          |
| `read_document`   | Единый инструмент для PDF, TXT, Markdown, DOCX и других поддерживаемых форматов |
| `share_content`   | Подготовка текста, файла или результата для передачи в другое приложение        |
| `speech_output`   | Управление локальным озвучиванием ответа                                        |
| `clipboard_write` | Копирование результата в буфер обмена по запросу                                |
| `image_analyze`   | Передача изображения в vision-модель с учетом типа задачи                       |

Здесь я бы не стал делать отдельный Tool для каждой операции с текстом. Например, `read_document` может поддерживать разные форматы, а `image_analyze` — несколько режимов анализа.

# 5. Самая важная архитектурная идея: не 50 Tools, а 5 систем

Я бы вообще не стремился к большому количеству инструментов.

У тебя LFM3-1.7B — небольшая локальная модель. Чем больше инструментов и чем сложнее их описания, тем тяжелее модели выбирать правильный вызов.

Вместо этого я бы построил пять систем:

\#chatgpt-mermaid-\_r_l5\_{font-family:-apple-system,"system-ui","Segoe UI",sans-serif;font-size:14px;fill:rgb(255, 255, 255);}@keyframes edge-animation-frame{from{stroke-dashoffset:0;}}@keyframes dash{to{stroke-dashoffset:0;}}#chatgpt-mermaid-\_r_l5\_ .edge-animation-slow{stroke-dasharray:9,5!important;stroke-dashoffset:900;animation:dash 50s linear infinite;stroke-linecap:round;}#chatgpt-mermaid-\_r_l5\_ .edge-animation-fast{stroke-dasharray:9,5!important;stroke-dashoffset:900;animation:dash 20s linear infinite;stroke-linecap:round;}#chatgpt-mermaid-\_r_l5\_ .error-icon{fill:rgba(255, 255, 255, 0.03);}#chatgpt-mermaid-\_r_l5\_ .error-text{fill:rgb(255, 255, 255);stroke:rgb(255, 255, 255);}#chatgpt-mermaid-\_r_l5\_ .edge-thickness-normal{stroke-width:1px;}#chatgpt-mermaid-\_r_l5\_ .edge-thickness-thick{stroke-width:3.5px;}#chatgpt-mermaid-\_r_l5\_ .edge-pattern-solid{stroke-dasharray:0;}#chatgpt-mermaid-\_r_l5\_ .edge-thickness-invisible{stroke-width:0;fill:none;}#chatgpt-mermaid-\_r_l5\_ .edge-pattern-dashed{stroke-dasharray:3;}#chatgpt-mermaid-\_r_l5\_ .edge-pattern-dotted{stroke-dasharray:2;}#chatgpt-mermaid-\_r_l5\_ .marker{fill:rgba(255, 255, 255, 0.498);stroke:rgba(255, 255, 255, 0.498);}#chatgpt-mermaid-\_r_l5\_ .marker.cross{stroke:rgba(255, 255, 255, 0.498);}#chatgpt-mermaid-\_r_l5\_ svg{font-family:-apple-system,"system-ui","Segoe UI",sans-serif;font-size:14px;}#chatgpt-mermaid-\_r_l5\_ p{margin:0;}#chatgpt-mermaid-\_r_l5\_ .label{font-family:-apple-system,"system-ui","Segoe UI",sans-serif;color:rgb(255, 255, 255);}#chatgpt-mermaid-\_r_l5\_ .cluster-label text{fill:rgb(255, 255, 255);}#chatgpt-mermaid-\_r_l5\_ .cluster-label span{color:rgb(255, 255, 255);}#chatgpt-mermaid-\_r_l5\_ .cluster-label span p{background-color:transparent;}#chatgpt-mermaid-\_r_l5\_ .label text,#chatgpt-mermaid-\_r_l5\_ span{fill:rgb(255, 255, 255);color:rgb(255, 255, 255);}#chatgpt-mermaid-\_r_l5\_ .node rect,#chatgpt-mermaid-\_r_l5\_ .node circle,#chatgpt-mermaid-\_r_l5\_ .node ellipse,#chatgpt-mermaid-\_r_l5\_ .node polygon,#chatgpt-mermaid-\_r_l5\_ .node path{fill:rgb(26, 40, 61);stroke:rgb(31, 78, 148);stroke-width:1px;}#chatgpt-mermaid-\_r_l5\_ .rough-node .label text,#chatgpt-mermaid-\_r_l5\_ .node .label text,#chatgpt-mermaid-\_r_l5\_ .image-shape .label,#chatgpt-mermaid-\_r_l5\_ .icon-shape .label{text-anchor:middle;}#chatgpt-mermaid-\_r_l5\_ .node .katex path{fill:#000;stroke:#000;stroke-width:1px;}#chatgpt-mermaid-\_r_l5\_ .rough-node .label,#chatgpt-mermaid-\_r_l5\_ .node .label,#chatgpt-mermaid-\_r_l5\_ .image-shape .label,#chatgpt-mermaid-\_r_l5\_ .icon-shape .label{text-align:center;}#chatgpt-mermaid-\_r_l5\_ .node.clickable{cursor:pointer;}#chatgpt-mermaid-\_r_l5\_ .root .anchor path{fill:rgba(255, 255, 255, 0.498)!important;stroke-width:0;stroke:rgba(255, 255, 255, 0.498);}#chatgpt-mermaid-\_r_l5\_ .arrowheadPath{fill:rgba(255, 255, 255, 0.498);}#chatgpt-mermaid-\_r_l5\_ .edgePath .path{stroke:rgba(255, 255, 255, 0.498);stroke-width:1px;}#chatgpt-mermaid-\_r_l5\_ .flowchart-link{stroke:rgba(255, 255, 255, 0.498);fill:none;}#chatgpt-mermaid-\_r_l5\_ .edgeLabel{background-color:rgb(24, 24, 24);text-align:center;}#chatgpt-mermaid-\_r_l5\_ .edgeLabel p{background-color:rgb(24, 24, 24);}#chatgpt-mermaid-\_r_l5\_ .edgeLabel rect{opacity:0.5;background-color:rgb(24, 24, 24);fill:rgb(24, 24, 24);}#chatgpt-mermaid-\_r_l5\_ .labelBkg{background-color:rgba(24, 24, 24, 0.5);}#chatgpt-mermaid-\_r_l5\_ .cluster rect{fill:rgba(255, 255, 255, 0.03);stroke:rgba(255, 255, 255, 0.082);stroke-width:1px;}#chatgpt-mermaid-\_r_l5\_ .cluster text{fill:rgb(255, 255, 255);}#chatgpt-mermaid-\_r_l5\_ .cluster span{color:rgb(255, 255, 255);}#chatgpt-mermaid-\_r_l5\_ div.mermaidTooltip{position:absolute;text-align:center;max-width:200px;padding:2px;font-family:-apple-system,"system-ui","Segoe UI",sans-serif;font-size:12px;background:rgba(255, 255, 255, 0.03);border:1px solid rgba(255, 255, 255, 0.082);border-radius:2px;pointer-events:none;z-index:100;}#chatgpt-mermaid-\_r_l5\_ .flowchartTitleText{text-anchor:middle;font-size:18px;fill:rgb(255, 255, 255);}#chatgpt-mermaid-\_r_l5\_ rect.text{fill:none;stroke-width:0;}#chatgpt-mermaid-\_r_l5\_ .icon-shape,#chatgpt-mermaid-\_r_l5\_ .image-shape{background-color:rgb(24, 24, 24);text-align:center;}#chatgpt-mermaid-\_r_l5\_ .icon-shape p,#chatgpt-mermaid-\_r_l5\_ .image-shape p{background-color:rgb(24, 24, 24);padding:2px;}#chatgpt-mermaid-\_r_l5\_ .icon-shape .label rect,#chatgpt-mermaid-\_r_l5\_ .image-shape .label rect{opacity:0.5;background-color:rgb(24, 24, 24);fill:rgb(24, 24, 24);}#chatgpt-mermaid-\_r_l5\_ .label-icon{display:inline-block;height:1em;overflow:visible;vertical-align:-0.125em;}#chatgpt-mermaid-\_r_l5\_ .node .label-icon path{fill:currentColor;stroke:revert;stroke-width:revert;}#chatgpt-mermaid-\_r_l5\_ .node .neo-node{stroke:rgb(31, 78, 148);}#chatgpt-mermaid-\_r_l5\_ [data-look="neo"].node rect,#chatgpt-mermaid-\_r_l5\_ [data-look="neo"].cluster rect,#chatgpt-mermaid-\_r_l5\_ [data-look="neo"].node polygon{stroke:url(#chatgpt-mermaid-\_r_l5\_-gradient);filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-\_r_l5\_ [data-look="neo"].swimlane.cluster rect{filter:none;}#chatgpt-mermaid-\_r_l5\_ [data-look="neo"].node path{stroke:url(#chatgpt-mermaid-\_r_l5\_-gradient);stroke-width:1px;}#chatgpt-mermaid-\_r_l5\_ [data-look="neo"].node .outer-path{filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-\_r_l5\_ [data-look="neo"].node .neo-line path{stroke:rgb(31, 78, 148);filter:none;}#chatgpt-mermaid-\_r_l5\_ [data-look="neo"].node circle{stroke:url(#chatgpt-mermaid-\_r_l5\_-gradient);filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-\_r_l5\_ [data-look="neo"].node circle .state-start{fill:#000000;}#chatgpt-mermaid-\_r_l5\_ [data-look="neo"].icon-shape .icon{fill:url(#chatgpt-mermaid-\_r_l5\_-gradient);filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-\_r_l5\_ [data-look="neo"].icon-shape .icon-neo path{stroke:url(#chatgpt-mermaid-\_r_l5\_-gradient);filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-\_r_l5\_ .node text{font-size:14px;font-weight:600;letter-spacing:normal;fill:rgb(153, 206, 255);}#chatgpt-mermaid-\_r_l5\_ .edgeLabels text{font-size:13px;font-weight:600;letter-spacing:-0.08px;fill:rgb(153, 206, 255);}#chatgpt-mermaid-\_r_l5\_ .node tspan[font-weight="normal"],#chatgpt-mermaid-\_r_l5\_ .edgeLabels tspan[font-weight="normal"]{font-weight:600;}#chatgpt-mermaid-\_r_l5\_ .edgeLabel .label rect{opacity:1;rx:13px;ry:13px;fill:rgb(0, 14, 26);stroke:rgb(26, 62, 95);stroke-width:1px;}#chatgpt-mermaid-\_r_l5\_ .node rect,#chatgpt-mermaid-\_r_l5\_ .node circle,#chatgpt-mermaid-\_r_l5\_ .node ellipse,#chatgpt-mermaid-\_r_l5\_ .node polygon,#chatgpt-mermaid-\_r_l5\_ .node path{fill:rgb(0, 40, 77);stroke:rgba(255, 255, 255, 0.1);stroke-width:1px;}#chatgpt-mermaid-\_r_l5\_ .node rect{rx:16px;ry:16px;}#chatgpt-mermaid-\_r_l5\_ .mermaid-decision .label-container{fill:rgb(0, 14, 26);stroke:rgb(26, 62, 95);stroke-dasharray:2,2;}#chatgpt-mermaid-\_r_l5\_ .edgePaths .flowchart-link{stroke:rgba(255, 255, 255, 0.498);stroke-width:1px;stroke-linecap:round;stroke-linejoin:round;}#chatgpt-mermaid-\_r_l5\_ .marker{fill:rgba(255, 255, 255, 0.498);stroke:rgba(255, 255, 255, 0.498);}#chatgpt-mermaid-\_r_l5\_ :root{--mermaid-font-family:-apple-system,"system-ui","Segoe UI",sans-serif;}LAM Agent · LFM3Tool RouterDevice ToolsMemory ToolsSkillsMini AppsWeb ToolsVision · Calendar · FilesNotifications · ShortcutsMemory SearchMemory WriteSkill DiscoverySkill ExecutionMini App DiscoveryMini App ActionsSearch · Open · Watch

Здесь важно различать:

- Tool — конкретная операция, например поиск контакта.
- Skill — инструкция, которая помогает выполнить определенную задачу.
- Mini App — полноценный пользовательский интерфейс с состоянием и логикой.
- Agent — модель, которая выбирает, что делать.
- Memory — система хранения и извлечения контекста.

Это даст LAM возможность расширяться без бесконечного увеличения количества Tools.

# 6. Мой итоговый приоритет для LAM

Если бы я сейчас сам разрабатывал LAM, то реализовывал бы в следующем порядке.

## P0 — базовая платформа

Сначала

Самые важные возможности для первого полноценного агента.

`scan_text` — OCR через Vision

`read_document` — единая система чтения документов

`query_own_history` — поиск по истории

`memory_write` — запись и обновление памяти

`notify_later` — напоминания

`run_javascript` — детерминированные вычисления

`skill_discover` — поиск Skills через embeddings

`miniapp_discover` — поиск Mini Apps

## P1 — интеграция с iPhone

`calendar_free_slots`

`transcribe_audio`

`run_shortcut`

`photo_search`

`where_am_i`

## P2 — автономность

`page_watch`

`price_watch`

`rss_digest`

`task_schedule`

`file_organize`

Мой главный совет: не добавляй десятки инструментов только ради того, чтобы LAM выглядел как агент.

Для твоего приложения гораздо важнее, чтобы маленькая модель надежно умела:

1. Понять намерение пользователя.
2. Найти подходящий Skill или Mini App.
3. Получить нужные данные через Tools.
4. Выполнить действие.
5. Проверить результат.
6. Сохранить полезный контекст в память.

И еще: я бы сделал `Tool Router` отдельным слоем, который учитывает доступные разрешения, стоимость вызова, локальность и возможность выполнения действия. Тогда LAM сможет постепенно превращаться в полноценную платформу, а не просто чат с большим количеством функций.