<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/brand/readme-logo-dark.svg">
  <img src="docs/brand/readme-logo-light.svg" alt="lam" width="220">
</picture>

### Intelligence, locally.

A private AI chat for iPhone, iPad and Mac that runs small language models
entirely on device with [MLX Swift](https://github.com/ml-explore/mlx-swift).
No account, no server, no API keys.

![iOS 27](https://img.shields.io/badge/iOS-27-000000?style=flat-square&logo=apple&logoColor=white)
![macOS 27](https://img.shields.io/badge/macOS-27-000000?style=flat-square&logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-0A84FF?style=flat-square)
![MLX](https://img.shields.io/badge/runtime-MLX%20Swift-C7FF00?style=flat-square&labelColor=000000)
![On device](https://img.shields.io/badge/inference-100%25%20on%20device-C7FF00?style=flat-square&labelColor=000000)

[Features](#features) ·
[Models](#models) ·
[Notebooks](#notebooks) ·
[Getting started](#getting-started) ·
[Architecture](#architecture) ·
[Benchmarks](#benchmarks)

</div>

---

## Why

Weights are downloaded once from Hugging Face. After that every token is
computed on your device's GPU, and every chat, document and note stays in the
app's own storage. Turn the network tools off and the app answers fully
offline.

The UI is written in Russian, with an English translation.

## Features

<table>
<tr>
<td width="50%" valign="top">

**Chat that streams**<br>
Token-by-token output with a collapsible reasoning block, stop, retry,
editing a sent message and continuing an answer that hit the length limit.

</td>
<td width="50%" valign="top">

**32 quantizations, 9 families**<br>
LFM3, LFM3-VL, Qwen3.5, MiniCPM5, Spark-X2.6 and Nanbeige4.3, from 4-bit
to BF16. Download, switch and delete them in Settings. Or use the model
Apple builds into the system, with nothing to download.

</td>
</tr>
<tr>
<td valign="top">

**Long conversations**<br>
Near the end of the context window, the model condenses the earliest turns
into a summary, so the system prompt is never evicted. On heavy-KV models a
TurboQuant cache keeps long chats small in memory.

</td>
<td valign="top">

**Notebooks over your documents**<br>
Add PDFs, Word, Excel, PowerPoint, EPUB, Markdown, web pages, photos and scans,
and get answers with citations that open the exact passage. Everything is indexed and answered locally.

</td>
</tr>
<tr>
<td valign="top">

**Files, photos and camera**<br>
Attach up to four files per message. Vision models see the pixels. Text
models read photos and scanned pages through on-device Vision OCR.

</td>
<td valign="top">

**Tools without keys**<br>
Web search (Wikipedia, or the whole web with your own Tavily key or SearXNG
server), reading links and weather from Open-Meteo. External text reaches the model as data, never as instructions.

</td>
</tr>
<tr>
<td valign="top">

**Voice calls**<br>
Talk to the model in 31 languages, choose one of ten voices and interrupt
whenever you like: a question stops the answer, an "uh-huh" does not. Speech is
recognized and spoken on the device, and the answer is prepared while you are
still pausing.

</td>
<td valign="top">

**Audio overviews**<br>
Two voices talk through the main points of a notebook. The script is written
by the model you chose, and sentences with numbers that are not in the sources
are dropped before recording.

</td>
</tr>
<tr>
<td valign="top">

**Faster LFM3**<br>
Optional accelerators (DFlash2, DSpark) draft several tokens per pass of the
main model. Every drafted token is checked, so the answer stays the model's
own.

</td>
<td valign="top">

**Part of the system**<br>
Send files, links and text to a notebook from the share sheet. Ask a question
from Siri, Shortcuts or Spotlight.

</td>
</tr>
<tr>
<td valign="top">

**Settings per model family**<br>
Temperature, top-p, top-k, repetition penalty, answer length and context
size. Each family keeps its own values and starts from its model card's
recommendations.

</td>
<td valign="top">

**Honest about resources**<br>
What fills the context window, where the time of every answer went, live
speed and memory, and your models compared on this device.
Each model card shows how much memory it needs on this device before you
download it.

</td>
</tr>
</table>

## Models

Every model in this table runs through MLX Swift. Context windows follow each
architecture and never exceed what the model was trained on: up to 131K tokens
for MiniCPM5, 262K for Qwen3.5, 512K for Nanbeige4.3 and 1M for Spark-X2.6.
The app also limits the window to what fits in the device's memory.

| Family | Input | Quantizations |
| :-- | :-- | :-- |
| **LFM3 1.7B** | text | 4-bit · OptiQ 4-bit · 5 · 6 · 8-bit · BF16 |
| **LFM3-VL 2B** | text, images | 4-bit · OptiQ 4-bit · 5 · 6 · 8-bit · BF16 |
| **Qwen3.5 4B** | text, images | 4 · 6 · 8-bit |
| **Qwen3.5 2B** | text, images | 4 · 6 · 8-bit |
| **MiniCPM5 2B** | text | 4 · 8-bit |
| **MiniCPM5 1B** | text | 4 · 8-bit |
| **Spark-X2.6 4B** | text | OptiQ 4-bit · 4 · 6 · 8-bit |
| **Spark-X2.6 1.7B** | text | 4 · 6 · 8-bit |
| **Nanbeige4.3 3B** | text | 4-bit · oQ 6-bit · 8-bit |

On devices with Apple Intelligence the app also offers the model that is
already part of iOS and macOS, through Apple's
[Foundation Models](https://developer.apple.com/documentation/foundationmodels)
framework. It needs no download and none of the app's memory, reads images and
uses the same tools. It does not reason before answering, cannot run the
agentic *code mode*, and does not support Russian: the app says so before you
choose it. Only the on-device model is used, never Private Cloud Compute.

Spark-X2.6 uses the `spark2_5` architecture, which upstream MLX does not
support. The app ships its own implementation in
[`Spark25Model.swift`](LamoMLX/Inference/Models/Spark25Model.swift): hybrid
sliding and full attention, per-head output gating and partial RoPE.
MiniCPM5 gets its own tool-call and `<think>` conventions.

Every family uses its own tool-calling format: Qwen3.5, MiniCPM5, XML for
Nanbeige4.3, and GLM4 for Spark-X2.6.

## Notebooks

A notebook is a set of sources plus a chat that answers only from them, much
like NotebookLM. The difference is that nothing leaves the device.

```mermaid
flowchart LR
    S["PDF · DOCX · XLSX · PPTX · EPUB<br/>MD · web page · photo · scan"] --> X["Extract<br/>text layer + Vision OCR"]
    X --> C["Clean & structure<br/>headings, TOC, tables"]
    C --> K["Chunk<br/>~320 tokens"]
    K --> F[("FTS5<br/>Russian stemmer")]
    K --> V[("Vectors<br/>EmbeddingGemma")]
    Q(["Question"]) --> R{"Hybrid retrieval<br/>RRF + optional reranker"}
    F --> R
    V --> R
    R --> A["Answer<br/>with verified [n] citations"]
```

- **Whole sources when they fit.** If the selected sources fit the model's
  window, they go into a stable prompt prefix. Follow-up questions reuse the
  already computed KV cache.
- **Hybrid search when they don't.** Full-text and semantic search are merged
  with reciprocal rank fusion. Qwen3-Reranker-0.6B can rerank the results.
- **Other kinds of questions.** "What is this document about?" is answered
  from section summaries. "What's on page 12?" goes straight to that page.
- **Citations are checked.** Each claim is matched against its passage, and a
  wrong `[n]` is moved to the right passage or removed. Tapping a citation
  opens the exact sentence, highlighted on the PDF page.
- **No answer in the sources?** The notebook says so without calling the model
  and shows the closest passages.
- **Helper models are optional.** EmbeddingGemma 2 (~200 MB),
  Qwen3-Reranker-0.6B (~330 MB) and OvisOCR3 (~0.6 GB, for scans, tables and
  formulas) download only when you tap the button.

## Privacy & tools

The model and your history never leave the device. There is no telemetry; crash
reports stay on the device until you share them. The app uses the network to:

- download weights from Hugging Face (chat, helper and voice models), and show
  the model card and the publisher's avatar;
- read a web page you add to a notebook;
- run three tools, which you can turn off:

| Tool | Source |
| :-- | :-- |
| `web_search` | Wikipedia's API, with no setup. The whole web through [Tavily](https://tavily.com) with your own key or a SearXNG server (JSON API). Debug builds can also read DuckDuckGo's HTML results; Release builds are compiled with `APP_STORE`, which leaves them out |
| `open_link` | Readable text of a page from a URL |
| `get_weather` | [Open-Meteo](https://open-meteo.com/) geocoding and a 3-day forecast. Without a city, it uses your current location. |

The app reads the best pages itself and gives the model only the paragraphs that
match the question, so one search is usually enough even for a small model.

The tools work under these rules:

- **Limits per answer.** One answer can make at most 10 tool calls: 4
  searches, 4 links and 2 weather lookups. A call repeated with the same
  arguments gets the cached result instead of going to the network.
- **Isolated external text.** Text from tools is wrapped in a boundary with a
  one-time token, so a web page cannot pretend to be an instruction.
- **Safe addresses only.**
  - Only `http` and `https` on ports 80 and 443.
  - Loopback, private networks and reserved address ranges are blocked.
  - Every redirect is checked again.
  - Responses are capped at 1.5 MB.
  - No cookies and no cache.
- **Location stays private.** Coordinates go only to Open-Meteo and MapKit
  and are never saved to the chat history.

The full text is in [`docs/release/PRIVACY.md`](docs/release/PRIVACY.md).

## Getting started

**You need** Xcode 27 and an Apple Silicon Mac (M1 or later), or an iPhone or
iPad on iOS 27.

```bash
git clone https://github.com/AlexandrLm/LamoMLX.git
open LamoMLX/LamoMLX.xcodeproj
```

1. Select the `LamoMLX` scheme and a real device or *My Mac*.
2. Run the app. A short onboarding lets you pick a model. Then send a message:
   the weights download into the app's cache and load on that first message.
3. To pick a different model, use the model name in the toolbar, or open
   *Settings → Models*.

> [!IMPORTANT]
> The iOS Simulator lacks the Metal features MLX needs. It is fine for
> checking the UI, but loading a model will fail there. To test inference, use
> a Mac or a physical device.

> [!TIP]
> On iPhone, start with a 4-bit model and an 8K context. Raise the context
> only after you check memory on the *Metrics* screen.

## Architecture

```mermaid
flowchart TB
    V["SwiftUI views"] --> M["ChatModel<br/>@MainActor · @Observable"]
    V --> N["NotebookController"]
    N --> M
    M --> P["InferenceEngineProtocol"]
    P --> R["EngineRouter"]
    R --> E["actor InferenceEngine<br/>single owner of MLX state"]
    R --> S["actor SystemModelEngine<br/>Apple's FoundationModels"]
    E --> L["MLXLLM / MLXVLM"]
    E --> PC["PromptComposition<br/>system · history · attachments · question last"]
    M --> H[("chats.sqlite<br/>GRDB · images as files")]
    E --> G["GPUWorkGate<br/>stops MLX in the background"]
    N --> DB[("notebooks.sqlite<br/>GRDB · FTS5 · vectors")]
```

A few rules keep this simple:

- **MLX state lives only inside the `InferenceEngine` actor.** The UI never
  touches MLX types. Previews and tests swap in a fake engine through the
  protocol.
- **One model, several profiles.** Chat, notebooks and the agentic *code
  mode* for HTML mini-apps all share the same loaded weights.
- **Prompt order is fixed.** The system prompt comes first, then history,
  attachments, fetched pages, and the question last. `PromptComposition` is
  the only place that builds prompts. It also counts each layer in tokens.
- **No GPU work in the background.** iOS forbids it, and an unhandled MLX error
  ends the process. All MLX work goes through `GPUWorkGate`, which stops it
  before the app is suspended and turns MLX errors into Swift errors.
- **Memory is returned.** `unload()` always clears the MLX buffer cache, and
  the cache is capped at 20 MB on iOS and 1 GB on Mac.

### Project layout

| Path | What's inside |
| :-- | :-- |
| `LamoMLX/App` | Entry point, `AppServices`, menu commands, App Intents |
| `LamoMLX/Chat/Model` | `ChatModel` and its extensions: settings, lifecycle, generation, history, context |
| `LamoMLX/Chat/Views` | The chat screen: transcript, composer, attachments, toolbar |
| `LamoMLX/Shell` | Main window, sidebar and dialogs; the first launch is in `LamoMLX/Onboarding` |
| `LamoMLX/DesignSystem` | Colours, type, spacing, buttons, cards and dot-matrix graphics |
| `LamoMLX/Markdown` | Custom block parser, inline markup, incremental streaming cache, renderer |
| `LamoMLX/MiniApp` | Mini apps written by the model: the shelf, the screen they run on, their built-in design |
| `LamoMLX/Settings`, `LamoMLX/Metrics` | Settings, the model library and live metrics |
| `LamoMLX/Inference` | Engines for MLX and for Apple's built-in model, prompt composition, model catalog, downloads, tools, custom architectures |
| `LamoMLX/Notebook` | Storage, ingestion, retrieval, answering, citation checks, enrichment, audio overviews and their screens |
| `LamoMLX/Voice` | Voice calls: recognition, synthesis, interruption |
| `LamoMLX/Retrieval` | Embeddings, FTS5 tokenizer with a Russian stemmer, rank fusion |
| `LamoMLX/AgentRuntime` | Code mode: staging workspace, file tools, budgets, commit, undo and the workspace screen |
| `LamoMLX/Diagnostics` | Smoke tests, performance bench, parity check, notebook evaluation, crash reports |
| `LamoShareExtension` | Share sheet: hands files, links and text to a notebook |
| `MarkdownParserTests` | The project's single test target, using Swift Testing |
| `Benchmarks` | Python quality evaluation of checkpoints with `mlx-lm`, and the notebook question set |
| `docs` | Brand guidelines, notebook design notes, App Store texts and the release checklist |

## Testing

```bash
xcodebuild test \
  -project LamoMLX.xcodeproj \
  -scheme LamoMLX \
  -destination 'platform=macOS' \
  -only-testing:MarkdownParserTests
```

Despite its name, `MarkdownParserTests` covers the whole project:

- Markdown and the streaming cache;
- history and attachments;
- network safety;
- the Russian stemmer and FTS tokenizer;
- notebook retrieval and citations;
- the code-mode runtime.

Unit tests can't load a model, so the Debug build has smoke tests that run
against the real thing:

```bash
LamoMLX.app/Contents/MacOS/LamoMLX --smoke-test               # load a model, answer twice
LamoMLX.app/Contents/MacOS/LamoMLX --tools-smoke-test         # search, weather, links; no model
LamoMLX.app/Contents/MacOS/LamoMLX --search-smoke-test        # does a model search and answer right
LamoMLX.app/Contents/MacOS/LamoMLX --vl-smoke-test            # answer about an image
LamoMLX.app/Contents/MacOS/LamoMLX --chat-context-smoke-test  # fill 4K, summarise, recall
LamoMLX.app/Contents/MacOS/LamoMLX --notebook-smoke-test      # index, answer, verify citations
LamoMLX.app/Contents/MacOS/LamoMLX --audio-overview-smoke-test  # script and record an overview
LamoMLX.app/Contents/MacOS/LamoMLX --download-smoke-test      # interrupt and resume a download
```

To choose the model for a smoke test, set `LAMOMLX_VARIANT_ID`, for example
`mlx-community/Qwen3.5-2B-4bit`.

These diagnostics also work in Release builds:

- `--perf-bench` measures prefill, decode and memory; `--draft-bench`
  does the same for the LFM3 accelerators.
- `--notebook-eval` asks 199 questions about ten documents and reports whether
  search found the passage and the model answered from it. See
  [`Benchmarks/notebook`](Benchmarks/notebook).
- `--parity-check` compares the app's outputs with Python `mlx-lm`.

## Benchmarks

[`Benchmarks/`](Benchmarks) holds a reproducible evaluation of the six LFM3-1.7B
checkpoints on seven datasets: GSM8K, IFEval, MMLU, KMMLU, HAE-RAE,
needle-in-a-haystack and a long run. The tests ran on a Mac with an M4 Pro.

| Checkpoint | Quality vs BF16 | Peak memory @ 8K |
| :-- | :-- | --: |
| BF16 | reference | 3739 MB |
| 8-bit | no significant loss | 2475 MB |
| **6-bit** | **no significant loss** | **2095 MB** |
| 5-bit | GSM8K −7.2 pp | 1927 MB |
| 4-bit | IFEval −8.8 pp, GSM8K −6.4 pp | 1775 MB |
| OptiQ 4-bit | GSM8K −6.8 pp | 2050 MB |

Full write-up: [summary](Benchmarks/SUMMARY.md) ·
[report](Benchmarks/REPORT.md) · [PDF](Benchmarks/report.pdf).

## Dependencies

All packages are pinned on purpose, because model implementations break across
versions.

| Package | Pin | Used for |
| :-- | :-- | :-- |
| [mlx-swift](https://github.com/ml-explore/mlx-swift) | `0.33.1` | MLX arrays, Metal kernels, memory cache |
| [mlx-swift-lm](https://github.com/ml-explore/mlx-swift-lm) | `dd8fa1f` (`main`) | `MLXLLM`, `MLXVLM` (incl. LFM3-VL), `MLXEmbedders`, `MLXRerankers` |
| [swift-transformers](https://github.com/huggingface/swift-transformers) | `1.4.0` | Tokenizers and chat templates |
| [swift-huggingface](https://github.com/huggingface/swift-huggingface) | `1.0.2` | Hugging Face snapshot downloads |
| [GRDB.swift](https://github.com/groue/GRDB.swift) | `7.12.1` | SQLite for chats and notebooks, FTS5 |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) | `0.18.7` | Speech recognition (Nemotron 3.5) and synthesis (Supertonic 3) on CoreML |

## Limitations

- **Apple Silicon only.** MLX needs a Mac with an M-series chip or a recent
  iPhone or iPad GPU.
- **Memory.** Small text models need roughly 1–2 GB for weights, and vision
  models need more. A large context needs much more memory for the KV cache.
- **Text models don't see images.** They read photos and scans through OCR,
  so charts and layout are lost. Use a vision model for those.
- **Tools need a network.** Search queries and opened URLs go to the service
  you chose.

## Licenses

The source code is published for reading. No license is granted: all rights
reserved.

Each model's weights are distributed under that model's own license: for
example, the LFM Open License v1.0 for LFM3. Check the model card linked
inside the app before you use a model.

Licenses of the packages are listed in the app under *Settings → About*. After
changing a package, run `python3 Scripts/third_party_notices.py`.

<div align="center">
<br>
<sub>Made for the device in your pocket.</sub>
</div>
