# DesignSystem

`Tokens` — цвета, шрифты, отступы, анимация, числа; `Controls` — кнопки, поля, переключатели; `Components` — карточки, плашки, пустые экраны; `DotMatrix` — точечная графика. Основа — `docs/brand/BRAND_GUIDELINES.md`.

Числа и цвета берутся только из `Tokens`: шрифты — `LAMFont` (роли, а не размеры; значки — `LAMFont.icon`), отступы — `LAMSpace`, радиусы — `LAMRadius`, линии — `LAMStroke`, недоступное — `LAMOpacity.disabled`, анимация — `LAMMotion` через `lamAnimation`. Перед новым элементом посмотрите `--screen components`: там все общие части.

- Параметр — строка на фоне страницы (`Settings/Components/SettingsRows.swift`: `SettingsToggleRow`, `SettingsMenuRow`, `SettingsRow`), предмет — карточка (`lamCard()`, для модели `ModelCard`): модель, документ, заметка, цитата.
- Заголовок раздела в настройках — `SettingsSectionLabel` (точечный), на остальных экранах — `CardSectionLabel`.
- Кнопки: одна главная на экран (`LAMPrimaryButtonStyle`), остальные `LAMSecondaryButtonStyle`; круглая со значком — `LAMCircleButton`; выбор из 2–6 — `LAMSegments`. Нажатие — один из четырёх стилей: `.lamCard`, `.lamIcon`, `.lamText`, `.lamRow`.
- Сообщения: `LAMBanner`, пустой экран — `EmptyStateCard`, ход работы — `LAMProgressBar` и `LAMActivityDots`; системные `.borderedProminent`, `ProgressView`, `ContentUnavailableView` и `Form` не используем.
- Чат и блокнот собраны из одних частей (`Chat/Views/Transcript/MessageParts.swift`): пузырь вопроса, статус, ошибка, действия под ответом, кнопка отправки.
- Строка с подписью и значением — `LAMAdaptiveStack`: на крупнейших размерах текста она становится столбцом.
- Числа — `LAMFormat`, размеры — `ByteSizeFormatter`; оба следуют языку интерфейса (`Locale.interface`), а не региону. Файлы, загрузки и свободное место — `file` (десятичные, как в «Настройках» iOS), память — `label` (двоичные). `.formatted()` без локали в интерфейсе не используем.
- К пользователю — на «вы»; о модели — в третьем лице («Думает…», «Слушает»). Прервать работу — «Отменить», закрыть диалог — «Отмена».
