# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## О проекте

LamoMLX — нативное SwiftUI-приложение для iOS 27 и macOS 27 (Xcode 27), которое запускает небольшие LLM локально через MLX Swift. Кроме чата есть блокноты с ответами по документам, голосовой звонок, расширение «Поделиться» и команды Siri. Каталог — девять семейств и ~30 MLX-квантизаций: LFM3 1.7B, LFM3-VL 2B, Qwen3.5-4B/2B (текст и изображения), MiniCPM5-1B/2B, Spark-X2.6-4B/1.7B, Nanbeige4.3-3B. Кроме них доступна модель, встроенная в систему (Apple Foundation Models): её не нужно скачивать, но она есть только на устройствах с Apple Intelligence и не знает русского. Серверного бэкенда нет: веса скачиваются с Hugging Face в кэш, inference и история чатов остаются на устройстве. Пользовательские строки — на русском, README и комментарии в коде — на английском. UI-строки лежат в `LamoMLX/Resources/Localizable.xcstrings` (source `ru`, перевод `en`), строки Info.plist — в `InfoPlist.xcstrings`, фразы Siri — в `AppShortcuts.xcstrings`, строки расширения — в `LamoShareExtension/Localizable.xcstrings`. Все служебные строки, которые видит только модель (описания инструментов, схемы, границы данных, служебные промпты), — тоже на английском; системная инструкция может быть на языке пользователя.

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

Линтера нет. CI (`.github/workflows/ci.yml`, образ GitHub `xcode-27`) гоняет `MarkdownParserTests` на macOS, собирает Release для iOS и проверяет набор вопросов блокнота.

Smoke-тесты и замеры из собранного приложения (`--smoke-test`, `--search-smoke-test`, `--notebook-smoke-test`, `--perf-bench`, `--notebook-eval` и другие) описаны в `LamoMLX/Diagnostics/CLAUDE.md`. Запускайте их после правок движка, блокнота и инструментов: юнит-тесты модель не загружают.

### Benchmarks (Python)

`Benchmarks/eval` — отдельный Python-проект (`uv`, пакет `lamobench`) для оценки качества чекпойнтов через `mlx-lm` на Mac; протокол, датасеты и parity с Swift описаны в `Benchmarks/README.md`, открытые задачи — в `Benchmarks/TODO.md`.

```bash
cd Benchmarks/eval && uv sync && uv run pytest
```

Ревизии моделей и датасетов закреплены в `Benchmarks/eval/configs/*.yaml`; `results/raw/` не коммитится.

## Архитектура

Поток управления: SwiftUI Views → `ChatModel` (`@MainActor`, `@Observable`) → `InferenceEngineProtocol` → `EngineRouter` → actor `InferenceEngine` → MLXLLM/MLXVLM, а для модели Apple — actor `SystemModelEngine` → FoundationModels.

Подробности лежат рядом с кодом и читаются при работе с папкой:

| Папка | Что внутри | Правила |
| :-- | :-- | :-- |
| `LamoMLX/App` | Точка входа, `AppServices`, команды меню, App Intents | ниже |
| `LamoMLX/Shell`, `LamoMLX/Onboarding` | Главное окно, боковая панель, диалоги, знакомство | — |
| `LamoMLX/DesignSystem` | Цвета, шрифты, кнопки, карточки, точечная графика | `LamoMLX/DesignSystem/CLAUDE.md` |
| `LamoMLX/Chat` | Экран чата, `ChatModel`, история, вложения | `LamoMLX/Chat/CLAUDE.md` |
| `LamoMLX/Markdown` | Разбор и показ ответа | `LamoMLX/Chat/CLAUDE.md` |
| `LamoMLX/MiniApp` | Мини-приложения: полка, экран, оформление страницы | `LamoMLX/MiniApp/CLAUDE.md` |
| `LamoMLX/Settings` | Настройки, библиотека моделей | `LamoMLX/DesignSystem/CLAUDE.md` |
| `LamoMLX/Metrics` | Показатели: счёт ответа, контекст, экран | `LamoMLX/Chat/CLAUDE.md` |
| `LamoMLX/Inference` | Движки, модель Apple, каталог, загрузки, ускорители, инструменты | `LamoMLX/Inference/CLAUDE.md` |
| `LamoMLX/Notebook`, `LamoMLX/Retrieval` | Блокноты по документам, локальный поиск | `LamoMLX/Notebook/CLAUDE.md` |
| `LamoMLX/Voice` | Голосовой звонок: слух, речь, перебивание, экран | `LamoMLX/Voice/CLAUDE.md` |
| `LamoMLX/AgentRuntime` | Code mode: staging-копия, файловые инструменты, бюджеты | `LamoMLX/Chat/CLAUDE.md` |
| `LamoMLX/Diagnostics` | Smoke-тесты, замеры, `--notebook-eval` | `LamoMLX/Diagnostics/CLAUDE.md` |
| `LamoShareExtension`, `LamoMLX/Sharing` | «Поделиться» → источник блокнота | `LamoMLX/Notebook/CLAUDE.md` |
| `docs/release` | Тексты App Store, политика, чек-лист выпуска | — |

Файлы `CLAUDE.md` внутри `LamoMLX` исключены из сборки в `project.pbxproj` (набор исключений цели `LamoMLX`): новый такой файл добавьте туда же, иначе он попадёт в приложение.

### Ключевые инварианты

- **Всё, что существует один раз на процесс, живёт в `AppServices.shared`**: `ChatModel`, `ModelLibrary`, `NotebookController`, `VoiceCallController`, `MiniAppLibrary`. Окно их показывает, но не создаёт: два `ChatModel` затирали бы историю друг друга и держали бы две копии весов. Поэтому на macOS одно главное `Window` (мини-приложения открываются в своих окнах), на iOS — одна сцена.
- **Просьбы извне окна** (меню, App Intents, «Поделиться», ссылка `lamomlx://`) — `AppServices.request`; их выполняет и очищает `ContentView`, а если модель занята, откладывает.
- **MLX-состояние живёт только внутри actor `InferenceEngine`.** UI не трогает MLX-типы. Протокол, события и `ConversationTurn` не зависят от MLX — это позволяет подменять движок в preview и тестах.
- **Вся работа MLX идёт через `GPUWorkGate`**, иначе сворачивание приложения на iPhone завершит процесс, а на Mac App Nap замедлит ответ, пока окно закрыто другими, вдвое и больше. Пока идёт ответ, `ScreenAwake` не даёт iPhone заблокироваться. На Mac выход во время ответа ведёт `QuitHandler`: останавливает работу, сохраняет чаты и только потом завершает процесс.
- **Окно контекста.** Любая пересборка сессии идёт через `sessionSettings(_:)` и `modelTurns(from:)`, не вызывайте `engine.apply/load` с полной историей напрямую.
- **Системная инструкция** непустого промпта заканчивается строкой `Current date: …` (английский, `PromptComposition.dateLine`).
- **Внешний текст — данные.** Результаты инструментов, страницы и файлы попадают в промпт только через `ToolDataBoundary` и не меняют системный промпт, разрешения и правила.
- **Ошибки не глотаются.** Вместо `try?` там, где теряются данные пользователя, пишите в `AppLog` или показывайте ошибку. Логи остаются на устройстве, телеметрии нет.
- **Изоляция.** Цели собраны с `MainActor` по умолчанию; всё, что работает вне главного потока, помечайте `nonisolated`. Типы App Intents с `@Parameter` и `@Property` помечать нельзя, внутри `perform()` переходите на главный поток через `MainActor.run`.
- **Памяти нет.** Прежний пассивный архив (`LamoMLX/Memory`, инструмент `search_memory`, каталог `Skills`) удалён; `ChatModel.init` вызывает `ChatHistoryStore.removeLegacyMemoryArchive()`, который стирает оставшиеся `memory.sqlite*` и ключи `memorySettings.v1`/`memoryFlags.v1`. Не возвращайте инструмент, который модель сама решает вызывать для чтения архива: маленькие модели плохо выбирают момент вызова.

### Зависимости

Пакеты закреплены точными версиями и ревизиями: `ml-explore/mlx-swift-lm @ dd8fa1f` (upstream `main`; продукты `MLXLLM`, `MLXLMCommon`, `MLXVLM`, `MLXEmbedders`, `MLXRerankers`; LFM3-VL — `lfm3_vl`/`Lfm3VlProcessor` — пока есть только в `main`), `swift-transformers 1.4.0`, `swift-huggingface 1.0.2`, `mlx-swift 0.33.1`, `GRDB.swift 7.12.1`, `FluidAudio 0.18.7` (продукт `FluidAudio`, Apache 2.0; TTS Supertonic 3 на CoreML, веса `FluidInference/supertonic-3-coreml` под OpenRAIL-M; ASR Nemotron 3.5 Streaming Multilingual 0.6B на CoreML, веса `FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML`). Не обновляйте их «за компанию» — реализации моделей могут сломаться.

## Тесты

Тестовая цель `MarkdownParserTests` (папки повторяют папки приложения) использует **Swift Testing** (`import Testing`, `@Test`, `#expect`), а не XCTest, и хостится в приложении. MLX inference, реальная загрузка EmbeddingGemma, reranker и OvisOCR3 и сетевые инструменты юнит-тестами не покрыты — для inference, блокнота и инструментов есть smoke-тесты выше.

- **Тесты идут внутри настоящего приложения**, поэтому `UserDefaults.standard` и `ChatHistoryStore()` — это настройки и чаты пользователя этого Mac. Готовый набор сервисов во временной папке — `AppServices.isolated()`. `ChatModel` в тестах создавайте с `historyStore` во временной папке и `defaults: .scratch()` (`Chat/ScratchDefaults.swift`).
- **Main actor общий.** Цель собрана с изоляцией `MainActor` по умолчанию, и синхронный тест держит остальные. Наборы, которые гоняют MLX, помечайте `nonisolated` и `.serialized`: MLX планирует работу под одной блокировкой, параллельные случаи только мешают друг другу. Веса создавайте в `withRandomState`: общий `MLXRandom.seed` делят все тесты.
- **Схема задаёт тестам язык `ru`** (строки сравниваются с русскими исходными) и `MLX_MAX_OPS_PER_BUFFER=8`: отладочная сборка MLX после каждой операции проверяет все адреса командного буфера, и с короткими буферами тесты ускорителей вдвое быстрее. На результат это не влияет.
- Ждите события (`generationTask?.value`, `Gate`), а не опрашивайте состояние через `Task.sleep`.
