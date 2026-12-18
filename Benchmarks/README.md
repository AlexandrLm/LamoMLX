# LamoMLX benchmarks

Two independent parts:

- **Part A — quality (Python, Mac).** Runs checkpoints with `mlx-lm`, scores
  answers with strict scorers, and writes raw JSONL plus summary tables.
  Accuracy of the same weights under greedy decoding does not depend on the
  device, so it is measured on a Mac.
- **Part B — device performance (Swift).** Measures prefill, decode, memory,
  energy and thermal behaviour inside `InferenceEngine` on macOS and iPhone.

The two parts are linked by the parity check: the same prompts must produce the
same tokens in Python and in the app.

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
uv run python -m lamobench.plots --summary results/tables/summary.csv --raw results/raw/*.jsonl
uv run pytest
```

### Datasets and licenses

| Dataset | Source | Size | License |
|---|---|---|---|
| GSM8K (test) | `openai/gsm8k` | 250 | MIT |
| MMLU | `cais/mmlu` | 300, stratified by subject | MIT |
| KMMLU | `HAERAE-HUB/KMMLU` | 300, stratified by subject | CC BY-NC-SA 4.0 (research use) |
| HAE-RAE Bench 1.1 | `HAERAE-HUB/HAE_RAE_BENCH_1.1` | 200, stratified by task | CC BY-NC-SA 4.0 (research use) |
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
  `1800.0`).
- **MMLU / KMMLU / HAE-RAE:** log-likelihood over choices is the main mode
  (no format dependence); generation mode requires a single letter `A`–`D`
  (or `(A)`), anything else is `format_error`.
- **IFEval:** official strict checker; prompt-level and instruction-level
  accuracy.
- **Needle:** exact secret code as a whole token.

### Raw record

```json
{"run_id": "...", "protocol_version": "1.0.0", "scorer_version": "1.0.0",
 "model": "lfm3-1.7b", "quant": "int4", "dataset": "gsm8k", "item_id": "gsm8k:12",
 "subject": null, "mode": "generation", "prompt_hash": "...", "max_tokens": 512,
 "gold": "#### 18", "output": "...", "status": "correct", "extracted": "18",
 "reason": "number matches", "truncated": false, "gen_tokens": 143, "seconds": 2.1}
```

`results/raw/` is not committed (large); keep it local or in LFS.

## Part B: device performance

Build and run on macOS:

```bash
xcodebuild build -project LamoMLX.xcodeproj -scheme LamoMLX -destination 'platform=macOS'
LamoMLX.app/Contents/MacOS/LamoMLX --perf-bench perf-config.json
# Sandboxed macOS cannot read arbitrary paths; stdin works:
LamoMLX.app/Contents/MacOS/LamoMLX --perf-bench - < perf-config.json
```

On iOS pass the same flag through the scheme's Arguments (or set
`LAMOMLX_PERF_CONFIG` to the JSON text). The app checks that
the checkpoint is already downloaded and never downloads weights during a
measurement. Results go to `Documents/PerfRuns/<run_id>/` (`samples.jsonl`,
`long_run.jsonl`, `manifest.json`); on iOS a share sheet opens at the end.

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
  "kv_bits": null
}
```

Protocol:

- Prefill is a fixed token length (128 / 1024 / 4096 / 8192) built from
  neutral text and cut by the model's own tokenizer. No `PromptComposition`,
  no system prompt, no tools, no history.
- Decode is exactly 256 tokens via `TokenIterator`, without stopping on EOS.
- 1 warmup (not recorded) + 10 measured repetitions per point; median, p10,
  p90 and IQR are computed later.
- Model and scenario order is shuffled with a seed.
- `Memory.peakMemory = 0` before every measurement; MLX active/cache/peak and
  `phys_footprint` are recorded separately.
- Energy (`task_energy`) is measured only around the prefill and decode
  windows, never around model loading; J/token is derived from decode energy.
- Thermal state is recorded before and after every measurement. If it is above
  `.nominal`, the runner waits for cool-down (with a timeout) and records the
  wait.
- Battery level, Low Power Mode and charging state are recorded for the
  10-minute continuous decode test (sample every 5 seconds).

### Parity check

```bash
# 1. Swift side: 50 prompts from a JSONL file with {"item_id", "prompt"}
#    (stdin avoids the macOS sandbox path restriction)
LamoMLX.app/Contents/MacOS/LamoMLX --parity-check - --out swift.jsonl --max-tokens 512 < parity_prompts.jsonl
# 2. Python side (same --max-tokens on both sides)
cd Benchmarks/eval
uv run python -m lamobench.parity --swift swift.jsonl --model lfm3-1.7b --quant int4 --max-tokens 512
```

On macOS the app prints every row as `PARITY_ROW <json>` to stdout, so
`swift.jsonl` can also be collected from stdout when the container path is not
readable. `LAMOMLX_PARITY_INPUT` can carry the JSONL text instead of stdin.

The Swift side uses an empty system prompt, network tools off, no
`search_memory` provider, greedy decoding (`temperature = 0`, `topK = 1`) and
`enable_thinking = false`. The report compares the prompt token count, the
first 32 token IDs, the full token sequence, the answer text and the scorer
status.

Measured on 2026-12-18 with 50 prompts (25 GSM8K + 25 MMLU), one 4-bit
checkpoint, `--max-tokens 128`:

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
  The pinned `mlx-lm` currently raises `RotatingKVCache Quantization NYI`
  for LFM3, so the run stops with a clear error; the flag works for models whose
  cache supports `to_quantized`.
- Do not compute one overall score across categories.
- Do not measure decode on answers that decide when to stop.
- Do not mix weight-loading energy with generation energy.
- Do not compare runs with different protocol, manifest or scorer versions:
  every result file carries the versions.
- Do not publish numbers without confidence intervals and measurement
  conditions.
