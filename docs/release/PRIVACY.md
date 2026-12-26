# Политика конфиденциальности lam

Дата: 26 декабря 2026 г. · [English version](#lam-privacy-policy)

lam запускает языковые модели на вашем устройстве. У приложения нет сервера,
учётных записей, рекламы и аналитики. Разработчик не получает и не хранит ваши
данные.

## Что остаётся на устройстве

Чаты, черновики, фото, файлы, мини-приложения и всё, что вы в них записали,
блокноты, их индекс, заметки и аудиообзоры,
текст звонков и ответы модели. Речь распознаётся и озвучивается на устройстве, звук
звонка не сохраняется. После звонка его текст становится чатом; это можно выключить в
настройках голоса.

## Что уходит в сеть и когда

| Когда | Куда | Что передаётся |
| :-- | :-- | :-- |
| Вы скачиваете модель или открываете её страницу | Hugging Face | Имя файла; адрес сети виден сервису, как при любом запросе |
| Модель ищет в интернете, инструменты включены | Википедия или сервис, который вы выбрали: Tavily по вашему ключу либо ваш сервер SearXNG. Если Tavily не ответил — Википедия | Поисковый запрос, который составила модель; в Tavily — ещё и ваш ключ |
| Приложение читает найденные страницы | Сайты из результатов. Tavily обычно присылает текст сам, тогда страница не открывается | Обычный запрос страницы, без cookies |
| Модель читает ссылку или вы добавляете страницу в блокнот | Сайт из ссылки | Обычный запрос страницы, без cookies |
| Вы спрашиваете о погоде | Open‑Meteo | Город или координаты |
| Погода по геопозиции | Apple (MapKit) | Координаты, чтобы узнать название места |

Сетевые инструменты выключаются в разделе «Настройки → Сеть». Без них
приложение обращается к сети, только когда вы скачиваете модель, открываете её
страницу или добавляете ссылку в блокнот.

Ключ Tavily хранится в связке ключей устройства. Tavily может использовать запросы,
чтобы улучшать поиск, и передавать их поставщикам поискового индекса.

В отладочной сборке из исходного кода поиск по умолчанию идёт через
[DuckDuckGo](https://duckduckgo.com/privacy). В версии из App Store его нет.

Эти сервисы работают по своим правилам:
[Hugging Face](https://huggingface.co/privacy),
[Wikimedia](https://foundation.wikimedia.org/wiki/Policy:Privacy_policy),
[Tavily](https://www.tavily.com/privacy),
[Open‑Meteo](https://open-meteo.com/en/terms),
[Apple](https://www.apple.com/legal/privacy/).

## Разрешения

- **Микрофон** — для голосового звонка.
- **Камера и фото** — чтобы прикрепить снимок к сообщению или добавить его в блокнот.
- **Геопозиция** — для погоды без названия города. Координаты не попадают в
  историю чата.

Любое разрешение можно не давать.

## Отчёты о сбоях

Система сохраняет технический отчёт о сбое на устройстве. Он уходит
разработчику, только если вы сами им поделитесь. Кроме того, Apple передаёт
разработчику обезличенные отчёты от пользователей, которые разрешили это в
настройках устройства.

## Удаление

Удалите чат, блокнот, мини-приложение или модель в приложении. Мини-приложение
остаётся, когда удалён чат, в котором оно создано. Удаление приложения стирает все
его данные с устройства. Данные приложения могут входить в резервную копию
устройства; скачанные модели и блокноты в неё не входят.

## Дети

Приложение не собирает данные ни о ком, в том числе о детях.

## Изменения и вопросы

Новая редакция появится на этой странице с новой датой. Вопросы:
<https://github.com/AlexandrLm/LamoMLX/issues>.

---

# lam Privacy Policy

Date: December 26, 2026

lam runs language models on your device. The app has no server, accounts, ads
or analytics. The developer doesn't receive or store your data.

## What stays on the device

Chats, drafts, photos, files, mini apps with everything you enter in them,
notebooks with their index, notes and audio
overviews, the text of calls and the model's answers. Speech is recognized and
synthesized on the device, and call audio isn't saved. After a call its text becomes a
chat; you can turn this off in the voice settings.

## What goes over the network, and when

| When | Where | What is sent |
| :-- | :-- | :-- |
| You download a model or open its page | Hugging Face | The file name; the service sees your IP address, as with any request |
| The model searches the web and tools are on | Wikipedia or the service you chose: Tavily with your key, or your SearXNG server. If Tavily does not respond, Wikipedia | The search query written by the model; Tavily also gets your key |
| The app reads the pages it found | The sites in the results. Tavily usually sends the text itself, and then the page is not opened | An ordinary page request, without cookies |
| The model reads a link, or you add a page to a notebook | The site in the link | An ordinary page request, without cookies |
| You ask about the weather | Open‑Meteo | A city or coordinates |
| Weather by location | Apple (MapKit) | Coordinates, to get the name of the place |

You can turn the network tools off in Settings → Network. Without them, the app
uses the network only when you download a model, open its page or add a link to
a notebook.

The Tavily key is kept in the device keychain. Tavily may use queries to improve its
search and share them with search index providers.

A debug build made from the source code searches through
[DuckDuckGo](https://duckduckgo.com/privacy) by default. The App Store version
doesn't include it.

These services have their own policies:
[Hugging Face](https://huggingface.co/privacy),
[Wikimedia](https://foundation.wikimedia.org/wiki/Policy:Privacy_policy),
[Tavily](https://www.tavily.com/privacy),
[Open‑Meteo](https://open-meteo.com/en/terms),
[Apple](https://www.apple.com/legal/privacy/).

## Permissions

- **Microphone** — for voice calls.
- **Camera and photos** — to attach a picture to a message or add it to a notebook.
- **Location** — for the weather when you don't name a city. Coordinates never
  reach the chat history.

You can decline any of them.

## Crash reports

The system keeps a technical crash report on the device. It reaches the
developer only if you share it. Apple also gives the developer anonymous
reports from people who allowed this in their device settings.

## Deleting your data

Delete a chat, a notebook, a mini app or a model in the app. A mini app stays
when the chat that made it is deleted. Deleting the app erases all of
its data from the device. Chats may be part of your device backup; downloaded
models and notebooks are not.

## Children

The app doesn't collect data about anyone, including children.

## Changes and questions

A new version appears on this page with a new date. Questions:
<https://github.com/AlexandrLm/LamoMLX/issues>.
