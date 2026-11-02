# LamoMLX

Простой локальный чат для iOS 27 (и macOS 27) на модели
[LiquidAI/LFM3-1.7B-MLX-4bit](https://huggingface.co/LiquidAI/LFM3-1.7B-MLX-4bit).

Всё считается на устройстве через [MLX Swift](https://github.com/ml-explore/mlx-swift):
интернет нужен только для однократного скачивания весов (~1 ГБ).

## Запуск

1. Откройте `LamoMLX.xcodeproj` в Xcode 27.
2. Выберите схему `LamoMLX` и реальное устройство с iOS 27 (iPhone/iPad)
   либо Mac.
3. Запустите приложение и нажмите «Загрузить модель».

> **Симулятор не подойдёт.** MLX требует Metal-функции, которых нет
> в iOS Simulator. Для проверки UI можно собрать под симулятор, но inference
> будет недоступен. Приложение показывает об этом отдельное предупреждение.

Первый запуск скачивает `config.json`, токенизатор и `model.safetensors`
в кэш приложения. Последующие запуски используют кэш.

## Что внутри

- `LamoMLX/Chat/Views/ContentView.swift` — SwiftUI-интерфейс: экран загрузки,
  прогресс скачивания, лента сообщений и поле ввода.
- `LamoMLX/Chat/Views/MessageRow.swift` — сообщения пользователя и ассистента,
  сворачиваемый блок «Размышления» (по умолчанию свёрнут).
- `LamoMLX/Chat/Markdown/MarkdownText.swift` — лёгкий рендер Markdown:
  заголовки, списки, таблицы, цитаты и блоки кода.
- `LamoMLX/Chat/Model/ChatModel.swift` — состояние чата и транскрипт;
  `LamoMLX/Inference/InferenceEngine.swift` — actor с загрузкой модели,
  `ChatSession`, стримингом и отменой генерации.
- `LamoMLX/Inference/HuggingFaceAdapters.swift` — адаптеры для
  `HuggingFace`/`Tokenizers`.
- Генерация: `temperature = 0.1`, `top-k = 50`, `repetition penalty = 1.1`
  (рекомендации карточки модели), максимум 2048 новых токенов.
- LFM3 умеет «думать» перед ответом. `ChatSession.streamDetails` отдаёт
  рассуждения отдельным потоком, и чат показывает их в блоке «Размышления»:
  он свёрнут по умолчанию и раскрывается по нажатию.
- Ответы рендерятся как Markdown: заголовки, списки, цитаты и блоки кода.
- На iOS пул переиспользуемых GPU-буферов MLX ограничен 64 МБ: у телефонов
  меньше запаса памяти, чем у Mac.

## Зависимости

Пакеты зафиксированы на конкретные ревизии, потому что поддержка LFM3
ещё не вошла в релизы:

| Пакет | Ревизия | Зачем |
| --- | --- | --- |
| [alvarogarciapiz/mlx-swift-lm](https://github.com/ml-explore/mlx-swift-lm/pull/756) | `ac7e54a` | реализация `Lfm3ForCausalLM` для MLX Swift (PR #756, сборка поверх PR #750) |
| [huggingface/swift-transformers](https://github.com/huggingface/swift-transformers) | `93e4db6` | исправления `ignore_merges` и разбиения по code point, без них токенизатор LFM3 врёт |
| [huggingface/swift-huggingface](https://github.com/huggingface/swift-huggingface) | `1.0.0` | загрузка снапшота с Hugging Face |
| [ml-explore/mlx-swift](https://github.com/ml-explore/mlx-swift) | `0.33.0` | прямой доступ к `MLX.Memory.cacheLimit` для настройки памяти на iOS |

Когда LFM3 попадёт в релиз `mlx-swift-lm`, зависимость можно заменить
на обычный semver-релиз.

## Ограничения

- Нужен Apple Silicon: Mac с M1+ или iPhone/iPad с достаточно новым GPU.
- Модель ~1 ГБ в 4-битном MLX-формате; для загрузки нужно примерно
  1.5–2 ГБ свободной оперативной памяти.
- Лицензия весов — LFM Open License v1.0 (см. карточку модели на Hugging Face).
