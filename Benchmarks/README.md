# LamoMLX benchmarks

Two independent parts:

- **Part A — quality (Python, Mac).** Runs checkpoints with `mlx-lm`, scores
  answers with strict scorers, and writes raw JSONL plus summary tables.
  Accuracy of the same weights under greedy decoding does not depend on the
  device, so it is measured on a Mac.
- **Part B — device performance (Swift).** Measures prefill, decode, memory,
  and thermal behaviour inside `InferenceEngine` on macOS and iPhone.

The two parts are linked by the parity check: the same prompts must produce the
same tokens in Python and in the app.

Full results, tables, figures and limitations: [REPORT.md](REPORT.md)
(styled versions: [report.html](report.html) · [report.pdf](report.pdf);
one-page summary: [summary.pdf](summary.pdf)). Protocol 1.2.0, 19 December 2026.

Regenerate the styled HTML files with `python3 Benchmarks/build_report.py`,
then print `report.html` and `summary.html` to PDF from a browser
(`--no-pdf-header-footer --print-to-pdf` in headless Chrome).

## Part A: quality

```bash
cd Benchmarks/eval
uv sync
uv run python -m nltk.downloader punkt punkt_tab  # IFEval tokenizers
uv run python -m lamobench.datasets --all          # build fixed subsets (seed 2027)
uv run python -m lamobench.needle --fetch-filler  # cache Wikipedia filler
uv run python -m lamobench.needle --model LiquidAI/LFM3-1.7B-MLX-4bit
uv run python -m lamobench.run_quality --model lfm3-1.7b --quant int4 --dataset gsm8k
uv run python -m lamobench.run_quality --model lfm3-1.7b --quant int4 --dataset gsm8k --kv-bits 8
uv run python -m lamobench.run_quality --all      # full night matrix
uv run python -m lamobench.stats --raw results/raw/*.jsonl --out results/tables/summary.csv
# summary.csv: accuracy, 95% bootstrap CI, format_error/truncated; also writes
# deltas.csv next to it: Δ vs BF16 in pp, relative loss, exact McNemar p-value.
uv run python -m lamobench.plots --summary results/tables/summary.csv \
  --raw results/raw/*.jsonl \
  --perf 'results/perf/*/samples.jsonl' \
  --long-run 'results/perf/*/long_run.jsonl' \
  --out results/plots
uv run pytest
```

Offline runs work with `HF_HUB_OFFLINE=1`: KMMLU and HAE-RAE config lists are
saved in `configs/datasets.yaml`, and `run_quality` / `parity` select the
pinned snapshot from the HF cache. If a pinned snapshot is missing, download
it with `hf download <repo_id> --revision <revision>` before the run. Pass `--model-dir <snapshot>/<commit>` to
force a local checkpoint; a snapshot directory named by another commit hash
fails with a revision mismatch error. `--allow-revision-mismatch` is the
explicit escape hatch for old cached snapshots.

### Datasets and licenses

| Dataset | Source | Size | License |
|---|---|---|---|
| GSM8K (test) | `openai/gsm8k` | 250 | MIT |
| MMLU | `cais/mmlu` | 300, stratified by subject | MIT |
| KMMLU | `HAERAE-HUB/KMMLU` | 300, stratified by subject | CC BY-NC-SA 4.0 (research use) |
| HAE-RAE Bench 1.1 | `HAERAE-HUB/HAE_RAE_BENCH_1.1` | 200, stratified by task (11 multiple-choice subsets; free-form `lyrics_denoising` and `proverbs_denoising` excluded) | CC BY-NC-SA 4.0 (research use) |
| IFEval | `google/IFEval` | 250 | Apache 2.0 |
| Needle-in-a-haystack | own generator, Wikipedia filler (CC BY-SA) | 3 lengths × 10 depths × 3 languages = 90 | generated data |
| Legacy Suite 2.0 | old 24 tasks from `eb339cb^` | 24 | regression only |

Revisions are pinned in `configs/datasets.yaml` and `configs/models.yaml`.
The official IFEval checker is vendored under `instruction_following_eval/`
from `google-research/google-research` (Apache 2.0, commit in
`SOURCE_COMMIT.txt`); it is not rewritten.

### Scorers

Every scorer returns `{"status": "correct" | "wrong" | "format_error",
"extracted": ..., "reason": ...}`. `format_error` means the answer broke the
requested format; `wrong` means the format was valid and the answer is wrong.
Normalization uses Unicode NFKC + `casefold()` and keeps letters of any script
(Korean, Cyrillic, Arabic, ...).

- **GSM8K:** only the final `Answer: <number>` line counts. Numbers accept
  spaces, thousands separators, currency and `.0` (`1 800`, `1,800`, `$18.00`,
  `1800.0`). A comma followed by a space (`Answer: 3, 4`) is a `format_error`,
  not `34`.
- **MMLU / KMMLU / HAE-RAE:** log-likelihood over choices is the main mode
  (no format dependence); generation mode requires a single letter `A`–`D`
  (or `(A)`), anything else is `format_error`.
- **IFEval:** official strict checker; prompt-level and instruction-level
  accuracy.
- **Needle:** exact secret code as a whole token.

### Raw record

```json
{"run_id": "...", "protocol_version": "1.2.0", "scorer_version": "1.0.0",
 "model": "lfm3-1.7b", "quant": "int4", "dataset": "gsm8k", "item_id": "gsm8k:12",
 "subject": null, "mode": "generation", "prompt_hash": "...", "max_tokens": 512,
 "gold": "#### 18", "output": "...", "status": "correct", "extracted": "18",
 "reason": "number matches", "truncated": false, "gen_tokens": 143, "seconds": 2.1}
```

Every run writes its manifest next to the JSONL (`results/raw/<run_id>.json`),
not in a shared manifests directory. Raw JSONL, manifests, tables and plots are
tracked in git; `.gitignore` only excludes `.venv`, `__pycache__` and pytest
caches.

## Part B: device performance

Build and run on macOS with an optimized Release build:

```bash
xcodebuild build -project LamoMLX.xcodeproj -scheme LamoMLX -configuration Release -destination 'platform=macOS'
LamoMLX.app/Contents/MacOS/LamoMLX --perf-bench perf-config.json
# Sandboxed macOS cannot read arbitrary paths; stdin works:
LamoMLX.app/Contents/MacOS/LamoMLX --perf-bench - < perf-config.json
```

`PerfRunner` stops with `PERF FAILED` on Debug builds (`-Onone` decodes about
6x slower); pass `--allow-debug` only for UI checks. The manifest records
`build_configuration` and `optimization_level`.

On iOS pass the same flag through the scheme's Arguments (or set
`LAMOMLX_PERF_CONFIG` to the JSON text). The app checks that
the checkpoint is already downloaded and never downloads weights during a
measurement. On sandboxed macOS the app uses its container HF cache
(`Library/Caches/huggingface/hub`), not `~/.cache/huggingface/hub`, so download
the pinned variant in the app first. Results go to
`Documents/PerfRuns/<run_id>/` (`samples.jsonl`, `long_run.jsonl`,
`manifest.json`); on iOS a share sheet opens at the end. Set `output_dir` in
the config to write a run into the repository, e.g.
`Benchmarks/eval/results/perf`; the run gets its own `perf-<timestamp>/`
subdirectory. `plots.py` maps Swift variant ids and display titles
(`LiquidAI/LFM3-1.7B-MLX-4bit`, `4-bit`, `BF16`, ...) to the quality names
(`lfm3-1.7b`, `int4`, `bf16`, ...) when it joins the tables.

`perf-config.json`:

```json
{
  "variants": ["LiquidAI/LFM3-1.7B-MLX-4bit"],
  "prefill_tokens": [128, 1024, 4096, 8192],
  "decode_tokens": 256,
  "warmups": 1,
  "reps": 10,
  "seed": 2027,
  "long_run_seconds": 600,
  "long_run_sample_seconds": 5,
  "cooldown_seconds": 5,
  "kv_bits": null
}
```

Protocol (quality protocol `1.2.0`, Swift protocol `1.3.0`, manifest `1.1.0`):

- Prefill is a fixed token length (128 / 1024 / 4096 / 8192) built from
  neutral text and cut by the model's own tokenizer. No `PromptComposition`,
  no system prompt, no tools, no history.
- Decode is exactly 256 tokens via `TokenIterator`, without stopping on EOS.
- 1 warmup (not recorded) + 10 measured repetitions per point; median, p10,
  p90 and IQR are computed later.
- Model and scenario order is shuffled with a seed.
- `Memory.peakMemory = 0` before every measurement; MLX active/cache/peak and
  `phys_footprint` are recorded separately.
- Energy is not measured. Up to Swift protocol 1.2.0 it came from `task_energy`,
  which counts the CPU and not the GPU: on an M4 Pro, 1.5 s of full GPU load
  added 0.06 J and the same time of CPU load 5.7 J. Joules in older result
  files say nothing about inference.
- Variants are pinned to HF commit revisions in `ModelVariant.swift` (all six
  LFM3-1.7B quants match `configs/models.yaml`; int4 is `91f340…`). Pinned
  variants require the exact snapshot; the manifest records that revision.
- Thermal state is recorded before and after every measurement. If it is above
  `.nominal`, the runner waits for cool-down (timeout 120 s) before the
  repetition. Every measured repetition also ends with a fixed pause
  (`cooldown_seconds`, default 5 s). Total wait is in `cooldown_wait_s`.
- The 10-minute long-run test decodes continuously and samples every 5 s. The
  iterator has a 4096-token budget; on restart, the prompt prefill window is
  excluded from the accounting; tok/s covers decode tokens only. Battery level, Low Power Mode and charging state are
  sampled.

### Parity check

```bash
# 1. Swift side: 50 prompts from a JSONL file with {"item_id", "prompt"}
#    (stdin avoids the macOS sandbox path restriction)
LamoMLX.app/Contents/MacOS/LamoMLX --parity-check - --out swift.jsonl --max-tokens 512 < parity_prompts.jsonl
# 2. Python side (same --max-tokens on both sides)
cd Benchmarks/eval
uv run python -m lamobench.parity --swift swift.jsonl --model lfm3-1.7b --quant int4 --max-tokens 512
```

Pass `--model-dir <snapshot>` to the Python side for offline/pinned runs; a
mismatched snapshot fails unless `--allow-revision-mismatch` is set. On macOS
the app prints every row as `PARITY_ROW <json>` to stdout, so `swift.jsonl` can
also be collected from stdout when the container path is not readable.
`LAMOMLX_PARITY_INPUT` can carry the JSONL text instead of stdin.

Both sides stop before appending any stop token: all `eos_token_id` entries
from the snapshot's `generation_config.json` (int or list), the tokenizer EOS
and `<|im_end|>`. The Swift side uses an empty system prompt, network tools
off, no `search_memory` provider, greedy decoding (`temperature = 0`,
`topK = 1`) and `enable_thinking = false`. The report compares the prompt token
count, the first 32 token IDs, the full token sequence, the answer text and
the scorer status.

Measured on 2026-12-18 with 50 prompts (25 GSM8K + 25 MMLU), one 4-bit
checkpoint (`91f340…`), `--max-tokens 128`, protocol 1.2.0:

| Check | Match |
|---|---|
| Prompt token count | 50/50 |
| First 32 token IDs | 45/50 (90%) |
| Full token sequence / text | 27/50 (54%) |
| Scorer status | 50/50 (100%) |

Prompt tokenization and the chat template are identical. The residual
divergence starts between generated tokens 11 and 114 and does not change the
scorer status. It comes from numerical differences between the pinned
`mlx-swift-lm @ dd8fa1f` and `mlx-lm @ bd0c171d` implementations and their
Metal kernels, not from BOS, the template or `PromptComposition`. Python
`mlx` is pinned to `0.32.5`, the MLX core bundled in `mlx-swift 0.33.1`;
the Swift manifest records both versions.

## Rules

- _KV-cache:_ `--kv-bits 8|4 --quantized-kv-start N` is passed to `mlx-lm`.
  For LFM3 the pinned `mlx-lm` raises `RotatingKVCache Quantization NYI` because
  its sliding-attention layers use `RotatingKVCache`. Checked in Swift on LFM3
  4-bit (`mlx-swift-lm @ dd8fa1f`): `RotatingKVCache` quantization is also not
  implemented and is silently skipped, so only `full_attention` layers are
  quantized. At 4096-token prefill, `kv_bits=8` lowered active memory by about
  25 MB but left peak memory and speed unchanged. Do not compare KV-quantized
  Python and Swift runs on LFM3; RQ4 needs another model or a plan change.
- Raw JSONL, manifests, tables and plots are tracked in git.
- Do not compute one overall score across categories.
- Do not measure decode on answers that decide when to stop.
- Do not compare runs with different protocol, manifest or scorer versions:
  every result file carries the versions.
- Do not publish numbers without confidence intervals and measurement
  conditions.
