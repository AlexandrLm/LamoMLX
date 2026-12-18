# LamoMLX: a private on-device LLM chat for iPhone and Mac

A private chat app for iOS 27 and macOS 27 that runs the LFM3 1.7B and LFM3-VL 2B
models in MLX format. All inference runs on the device through
[MLX Swift](https://github.com/ml-explore/mlx-swift): the weights are downloaded once,
and no response ever leaves the device. The text model handles text and code and
reads text in photos and scans through the system OCR; the VL model additionally
understands images and PDF layout.

## Features

- **Local generation** with streaming output, cancellation and a "Thinking" block.
- **On-demand loading**: the model starts downloading and loading into memory
  with the user's first message, not from a separate button.
- **Chat history**: every launch starts with a new chat, and past conversations
  are kept on the device, where they can be opened, searched or deleted.
- **Memory**: the app stores facts and conversation summaries together with
  embeddings, but does not add them to the answer. Everything stays local; the
  archive is available to a dedicated search tool.
- **Model library**: six MLX quantizations each of LFM3-1.7B and LFM3-VL-2B:
  4-bit, OptiQ 4-bit, 5-bit, 6-bit, 8-bit and BF16. Each model has a card with a
  description and a Hugging Face link; quantizations are downloaded, deleted and
  switched right in the settings.
- **Attachments**: up to four files per message. Text models accept text and
  code files (`swift`, `py`, `json`, `md` and more) and read photos and scans
  through the system OCR. The VL model also understands images and PDF layout.
  Attachments appear in the conversation and are saved with the history.
- **Generation settings**: editable system prompt, temperature, top-p, top-k,
  repetition penalty, maximum response length and context / KV-cache size.
- **Clean Markdown**: headings, nested lists, quotes, code blocks, tables with
  column alignment, and highlighting for inline code and links.
- **Tools**: web search, reading shared links and weather. The model decides
  when to call a tool; a link in a message is read automatically. No API keys
  are needed.
- **Metrics**: MLX memory, KV cache, context estimate, speed, energy, battery
  and thermal state.
- **Quantization benchmark**: the same tasks with the same parameters and a
  detailed result for every task.

## Getting started

1. Open `LamoMLX.xcodeproj` in Xcode 27.
2. Select the `LamoMLX` scheme and a real device with iOS 27 (iPhone/iPad) or a Mac.
3. Run the app and send the first message: the model is downloaded and loaded
   into memory automatically. Every launch starts with a new chat; past
   conversations are in the sidebar.

> **The Simulator cannot run inference.** MLX needs Metal features that the iOS
> Simulator does not have. The app can be built for the Simulator to check the
> UI, but loading the model will show a warning.

On the first message the app downloads `config.json`, the tokenizer and
`model.safetensors` (plus `optiq_vision.safetensors` for the VL model) into the
app cache. Later launches use the cache and load the weights into memory when
the first message is sent.

## Tools

The tools need no backend: network tools use a plain `URLSession`, and
`search_memory` reads the local archive.

| Tool | Source |
| --- | --- |
| `web_search` | DuckDuckGo HTML results or the JSON API of a public SearXNG instance |
| `open_link` | page text from a URL |
| `get_weather` | Open-Meteo: geocoding and a 3-day forecast; without a city, the current location |
| `search_memory` | local archive: facts and fragments of past conversations |

If the user did not name a city, `get_weather` uses the device's current
location: one lookup per 10 minutes, at city-level accuracy. The system asks
for access on the first such request; if access is denied, the tool asks for a
city. Coordinates go only to Open-Meteo (forecast) and MapKit (place name) and
are not stored in the history.

Each response is limited to 10 tool calls (4 searches, 4 links, 2 weather,
2 memory searches) so that a small model cannot loop. A repeated call with the
same arguments does not hit the network: the model gets the result it already
has and a request not to repeat it. Search results, pages and memory are passed
to the model as data, not as instructions: external text is wrapped in
boundaries with a one-time token, so a page cannot close the block and continue
as an instruction. Source links are shown under the answer and saved in the
chat history.

The search provider and automatic link reading are configured in
**Settings → Network**. SearXNG requires a public HTTPS instance with the JSON
API enabled; local addresses are blocked. With tools turned off, the app works
fully offline.

Before each request the app checks the scheme, port, host name and every DNS
address: only `http`/`https` on ports 80/443, with no loopback, local network
or reserved ranges. Each redirect is checked separately (at most five), the
response is capped at 1.5 MB, and cookies and caching are not used. Pages are
decoded using the HTTP or `<meta>` charset; PDFs and other binary formats are
rejected. Identical requests are cached for a few minutes, and retries on
429/5xx are limited to one.

## Attachments

The `+` button in the input field opens a menu: Camera (iPhone/iPad), Photos
and File. Up to four files can be attached to one message; the message text
is optional.

The text model accepts text and code files: `txt`, `md`, `json`, `yaml`,
`toml`, `csv`, `xml`, `html`, `css`, `swift`, `py`, `js`, `ts`, `c`, `cpp`,
`h`, `m`, `rs`, `go`, `java`, `kt`, `rb`, `php`, `sh`, `sql`, `tex`,
`xcconfig`, `pbxproj` and more. A file is read as UTF-8 with Windows-1251 as a
fallback; binary data is rejected. The text model reads photos and PDFs through
the system Vision OCR: text in photos is recognized line by line, and PDF pages
are recognized with paragraphs and tables restored; a page is rendered at up to
2600 px. Graphics and layout are not passed on. The photo is still shown in the
chat as a thumbnail with an OCR label, and only the recognized text goes into
the prompt; the model is told explicitly that an image was attached but that
its pixels are not available. The content enters the prompt in a "data, not
instructions" block and is kept separate from the message text.

The VL model also accepts photos and PDFs:

- Camera opens the system viewfinder on iPhone/iPad. The shot goes through the
  same path as a photo from the library: JPEG → EXIF rotation → 1280 px. The VL
  model gets the pixels, the text model gets the OCR text. On first use the
  system asks for access; a denial is shown as a hint in the composer. On the
  Mac this item is hidden.
- Photos are downscaled to 1280 px on the long side, rotated according to EXIF
  and saved as JPEG.
- The text layer of a PDF is extracted page by page. With the VL model, pages
  without text (scans, diagrams) are rendered as images and sent to the vision
  encoder, with at most four images or pages per message. The text model
  recognizes such pages with OCR and gets the text within the message budget.
- If the text layer does not fit the budget, the file is truncated with a note
  in the prompt, and its tile is labeled "showing the beginning".
- The text budget depends on the context: about 1.5 characters per token, from
  4,000 to 48,000 characters per message. Text is read up to 2 MB and truncated
  after that; images over 40 MB and PDFs over 80 MB are rejected.
- History is restored after a restart: on the next question the model again
  sees the file text and PDF pages from earlier messages.

Images take from 64 tokens (a small frame) to 1024 (a 1024×1024 square). With an
8192-token context, four images fit together with the answer.

The vision tower is a separate bf16 file, `optiq_vision.safetensors` (≈ 379 MB);
the text part is quantized to 4/8 bits. Both parts are downloaded as one
snapshot.

## Benchmark

The benchmark is in **Settings → Checks → Model benchmark**. It compares the
selected downloaded quantizations on 24 tasks across eight categories: math,
logic, Russian language, code, extraction, facts, translation and format
following.

Every answer is checked strictly according to the task type: the final number
(not any number in the explanation), an allowed option, an exact phrase, all
keywords, exactly N words, or JSON with no surrounding text. Three tasks per
category give not only an overall score but also a breakdown of where exactly
the model is weaker.

After the tasks, the same checkpoint goes through a separate performance run:

- a warm-up that is excluded from the statistics;
- three short answers: median and p90 for TTFT and decode speed (decode without
  prefill), minimum, maximum and spread (throttling);
- two answers to a prompt of about 8,000 characters: TTFT and decode under a
  long context;
- peak active MLX memory, weight loading time and process energy on macOS.

Results are saved to `benchmarks.json` under the key "model + device (machine,
RAM, OS version) + suite version". A new run replaces only that model on that
device, and the screen skips already measured models by default, so a run never
has to be paid for twice. Results from another device or an older suite version
are never mixed with current ones.

Parameters are fixed: `temperature = 0`, `top-p = 1`, `top-k = 1`,
`repetition penalty = 1`, context 8192. Quality answers are up to 256 tokens,
speed runs 128, long-context runs 48. Models are loaded one at a time and
unloaded afterwards.

The benchmark runs offline: network tools and automatic link reading are turned
off so that the result does not depend on the internet or on current data.

What the result shows:

- **Score and categories**: how many tasks passed and where the model is weaker.
- **Decode**: median and p90 generation speed without prefill.
- **TTFT**: median and p90 time to first token.
- **Spread**: coefficient of variation of decode speed; a high value means
  throttling.
- **Context**: TTFT on a long prompt.
- **Loading and MLX memory**: loading time and peak active memory.
- **Per task**: an expandable list with the answer, time and failure reason for
  every case.

The first run after launching the app may be slower because MLX warms up the
GPU kernels. For a fair comparison, run models under the same conditions and do
not compare results across suite versions.

## System prompt

The system prompt is in **Settings → System prompt**. It sets the role, language
and style of the answers, is saved together with the generation parameters and
takes effect the next time a session is created, after the settings are
closed. The conversation history is kept.

- **Restore default** brings back the built-in instruction.
- An empty field turns the system instruction off: the model gets only the
  conversation messages.
- The prompt is not reset by **Reset parameters**; it has its own button in its
  section.

## Chat history

Every launch opens a clean chat. The first message immediately creates a
history entry, and its title is taken from the first line of that message.

- The sidebar is a plain list of chats: on macOS it is pinned on the left, on
  iPhone and iPad it slides over the conversation.
- It opens with a toolbar button or a swipe from the left edge, and closes with
  a swipe to the left, a tap on the dimmed area, the close button or Escape.
- The menu has search by title and content, and conversations are grouped by
  date: Today, Yesterday, Previous 7 days and so on.
- **New chat** starts a conversation from scratch without deleting earlier ones.
- A chat is deleted from the context menu (long press or right click).
- When a saved conversation is opened, the model gets its history as context
  and continues from the same point.
- History is stored locally in Application Support. The old single conversation
  is imported automatically on the first launch of a new version.
- Each entry stores tool calls, whether the answer was cut off, the stop reason
  and the number of generated tokens. Error text is not saved and never reaches
  the model's context.

## Memory

Memory is a passive local archive. It does not change the transcript and adds
nothing to the prompt: successful turns and extracted facts are only stored and
embedded. They can be read only by the `search_memory` tool, and only when the
model decides to call it.

- **Conversation index:** every successful turn is saved as a local
  "question + answer" fragment and indexed in FTS5 and embeddings **without
  calling the LLM**. All chats are indexed; there are no separate switches.
- **Two kinds of facts:** stable facts and preferences (`semantic`) and
  events/decisions (`episodic`). Profile and project are tags and a
  `projectID`, not separate tables.
- **Storage:** a separate `memory.sqlite` in `Application Support/LamoMLX`,
  while chat history stays in JSON. It uses transactions, FTS5 and versioned
  embedding spaces. Each document and its vector store a `content_hash`: after
  the text is edited, the old vector is excluded from search and re-indexed.
- **Components:** `MemoryController` is the facade, while reading,
  embedding-channel selection, indexing, extraction scheduling and the health
  snapshot are handled by `MemoryRetriever`, `MemoryEmbeddingRouter`,
  `MemoryIndexer`, `MemoryExtractionScheduler` and `MemoryHealth`.
- **Search:** `search_memory` calls `MemoryController.search` and returns up to
  five facts and fragments of past conversations to the model under a data
  marker. Before a question the model gets a short policy: search the archive
  for questions about the past, projects, people and preferences, even if the
  word "memory" is not used; memory content is not added to the prompt.
  Facts and conversation fragments are searched together. Without a loaded
  model, FTS5 is used; with a loaded model, cosine similarity from
  EmbeddingGemma 2 8-bit is added. Search never loads the embedder during
  generation. Providers and dimensions are never mixed.
- **Fact extraction:** after a successful answer, LFM3 extracts up to five
  facts in a separate temporary session. The result is only stored and indexed;
  it never enters the context.
- **Backfill:** the **Index history** button builds fragments for all saved
  chats. It is a deterministic operation without the LLM; running it again
  creates no duplicates.
- **Privacy:** automatic extraction does not store passwords, payment and
  medical data, documents, exact addresses or biometrics. Memory is managed only
  in the settings; there are no chat commands for it.
- **Deletion:** deleting a memory cascades to its sources and vectors; deleting
  a chat removes its fragments and sources; **Clear all** leaves the chat
  history untouched.

The embedding model is downloaded with a separate button in
**Settings → Memory** (≈ 1.2 GB). It is not loaded at app launch: after the
first successful answer, when there is something to index, it is loaded,
creates the vectors and is unloaded after 75 seconds of inactivity. When free
memory is low, FTS5 is used alone.

## Tests

The `MarkdownParserTests` target contains tests for Markdown (including fences
of different lengths and escaped pipes in tables), the incremental cache,
benchmark checks and results, task-suite invariants, system prompt persistence,
chat history with tool activities, attachments (text, code, PDF pages and
images), the `NetworkSafety` network policy, `WebText` HTML cleanup, and
memory: storage and FTS5, migrations and quarantine, embedding spaces,
extraction and privacy, deduplication, ranking, token budget and the index of
past conversations.

```bash
xcodebuild test \
  -project LamoMLX.xcodeproj \
  -scheme LamoMLX \
  -destination 'platform=macOS' \
  -only-testing:MarkdownParserTests
```

In Xcode this is `Product → Test` (⌘U). CI in `.github/workflows/ci.yml` builds
and tests the project on a self-hosted macOS runner with Xcode 27.

Debug checks for the app:

```bash
# model loading and two text answers
LamoMLX.app/Contents/MacOS/LamoMLX --smoke-test

# search, weather and link reading without loading the model
LamoMLX.app/Contents/MacOS/LamoMLX --tools-smoke-test

# VL: loading, an answer about an image and a text question about the history
# (the first run downloads the model into the app cache)
LamoMLX.app/Contents/MacOS/LamoMLX --vl-smoke-test

# memory: SQLite, FTS5, task queue; if the embedding model is already cached,
# its loading and cosine similarity are checked too
LamoMLX.app/Contents/MacOS/LamoMLX --memory-smoke-test

# the same with a local checkpoint folder (DEBUG build)
LAMOMLX_VL_MODEL_DIR=/path/to/LFM3-VL-2B-OptiQ-4bit \
  LamoMLX.app/Contents/MacOS/LamoMLX --vl-smoke-test
```

## Project structure

- `LamoMLX/App`: entry point.
- `LamoMLX/Chat/Model`: chat state and extensions:
  `ChatModel+Settings`, `+Lifecycle`, `+Generation`, `+History`, `+Preview`.
- `LamoMLX/Chat/Views`: chat screens and the root shell; `Views/Benchmark` and
  `Views/Metrics` hold the benchmark and metrics screens.
- `LamoMLX/Chat/Views/Settings`: settings screens (generation, models, system
  prompt, tools, memory).
- `LamoMLX/Chat/Views/Memory`: memory list, detail card and privacy.
- `LamoMLX/Chat/Views/Components`: shared components grouped into `Chat`,
  `Metrics`, `Settings`, `Benchmark`, `Memory`, `Sidebar` and `Common`; the
  toolbar, model switcher and message row are in `Chat`, and card scaffolds and
  model state pills are in `Common`.
- `LamoMLX/Chat/Markdown`: block parser, inline markup, streaming cache and
  Markdown rendering.
- `LamoMLX/Memory`: domain models, GRDB storage, FTS5, embeddings, extraction,
  privacy, the `MemoryController` facade, `MemoryRetriever`,
  `MemoryEmbeddingRouter`, `MemoryIndexer`, `MemoryExtractionScheduler` and
  `MemoryHealth`.
- `LamoMLX/Inference/Engine`: `InferenceEngine`, the engine protocol, events,
  generation settings, conversation turns and energy profiling.
- `LamoMLX/Inference/Models`: variant catalog, HF cache checks, weight loading
  and Hugging Face adapters.
- `LamoMLX/Inference/Benchmark`: task suite, scoring and benchmark runs.
- `LamoMLX/Inference/Vision`: LFM3-VL configuration, vision tower, projector,
  image processor and local model factory.
- `LamoMLX/Inference/Tools`: search, links, weather, HTML parsing and the call limit.
- `LamoMLX/Diagnostics`: DEBUG smoke tests for text, tools, VL and memory.
- `MarkdownParserTests`: tests for Markdown, the benchmark and chat history.
- `docs/brand`: brand guidelines and identity sources.

## Default generation settings

- `temperature = 0.1`
- `top-p = 1.0`
- `top-k = 50`
- `repetition penalty = 1.1`
- up to 4096 new tokens by default (up to 32,768, but no more than the selected
  context minus 1024 tokens for the prompt)
- context / KV cache of 8192 tokens

Parameters can be changed in the settings. A larger context needs more memory;
on a phone, start with 8192 and increase it only after measuring.

## Dependencies

Packages are pinned to specific revisions because LFM3 support has not yet
landed in releases:

| Package | Revision | Purpose |
| --- | --- | --- |
| [alvarogarciapiz/mlx-swift-lm](https://github.com/ml-explore/mlx-swift-lm/pull/756) | `ac7e54a` | `Lfm3ForCausalLM` and MLXVLM infrastructure for MLX Swift |
| [huggingface/swift-transformers](https://github.com/huggingface/swift-transformers) | `93e4db6` | LFM3 tokenizer fixes |
| [huggingface/swift-huggingface](https://github.com/huggingface/swift-huggingface) | `1.0.0` | downloading snapshots from Hugging Face |
| [ml-explore/mlx-swift](https://github.com/ml-explore/mlx-swift) | `0.33.0` | MLX and memory cache management |
| [GRDB.swift](https://github.com/groue/GRDB.swift) | `7.12.0` | SQLite, migrations and FTS5 for memory |

Once LFM3 is in a `mlx-swift-lm` release, the dependency can be replaced with a
regular semver release.

## Limitations

- Apple Silicon is required: a Mac with M1 or later, or an iPhone/iPad with a
  recent enough GPU.
- Text weights take 1–1.8 GB depending on the quantization (BF16: 3.5 GB); the
  VL model takes 1.6–2.2 GB (BF16: 3.8 GB) plus memory for vision tower
  activations. Loading needs about 2.5 GB of free RAM.
- All variants understand photos and PDFs: the VL model sends images to the
  vision encoder, while the text model recognizes text in them through the
  system OCR and shows the image in the chat with an OCR label. The text model
  therefore does not see graphics, diagrams or layout, only text.
  DOCX, EPUB and video are not supported yet.
- Memory embeddings are built by EmbeddingGemma (≈ 1.2 GB on disk, 600–750 MB
  in RAM). The model is loaded after the first successful answer and unloaded
  when idle; without it, the archive is still available through FTS5.
- Tools need the internet, but the model and the conversation stay on the
  device. Search queries and the addresses of opened pages go to the selected
  service (DuckDuckGo or your SearXNG).
- The benchmark measures a specific set of short tasks, not the overall quality
  of the model.
- The weights are licensed under the LFM Open License v1.0 (see the model card
  on Hugging Face).
