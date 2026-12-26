# What Breaks First? Weight Quantization of a Small On-Device Language Model Across Capabilities

*Technical report · 18 December 2026 · LamoMLX benchmark (protocol 1.2.0)*

## Abstract

We measure how weight quantization affects a 1.7B-parameter language model designed for on-device inference. Six checkpoints of the same model family — BF16, 8-, 6-, 5-, 4-bit, and an optimized 4-bit variant — are evaluated on six public or generated datasets that cover mathematics, English and Korean knowledge, instruction following, and long-context retrieval. All runs use greedy decoding, pinned model revisions, fixed subsamples, strict scorers, 95% bootstrap confidence intervals, and exact paired McNemar tests against BF16. 8-bit and 6-bit match BF16 on every dataset within 2.4 percentage points (all paired p ≥ 0.38). The first significant losses appear at 5-bit and 4-bit: GSM8K falls by 6.4–7.2 points (p ≤ 0.014), and ordinary 4-bit also loses 8.8 points on IFEval (p = 0.005) and 5.7 points on KMMLU (p = 0.043). Instruction following and Korean professional knowledge are therefore more fragile than English knowledge (MMLU stays within 1.3 points at every precision, p ≥ 0.39), while needle-in-a-haystack is at 100% for every checkpoint and does not separate them.

On a Mac with an Apple M4 Pro, peak MLX memory at an 8192-token prompt falls from 3739 MB (BF16) to 1775 MB (4-bit), while prefill throughput stays at 1.5–1.8k tokens/s across checkpoints. Decode throughput and the process energy counter were unstable on the shared test desktop (two throughput regimes, about 55 and 130–200 tokens/s), so we report memory and prefill as the reliable system results and flag speed and energy for a dedicated rerun.

## 1. Introduction

Small language models now run fully on phones and laptops. Weight quantization is the main lever that makes this possible: it reduces model size and memory traffic by a factor of two to four relative to 16-bit weights. The usual aggregate benchmarks report one average score per precision level. That average hides which abilities fail first. A model that keeps its factual knowledge but loses arithmetic or instruction-following ability is not interchangeable with a model that fails in the opposite pattern, even if both have the same average score.

This report asks four questions:

- **RQ1 (capability):** How does accuracy change by ability category as weight precision decreases from BF16 to 4-bit?
- **RQ2 (language):** Does Korean lose more accuracy than English at the same weight precision?
- **RQ3 (system cost):** What do accuracy, speed, memory, and energy per token look like on real Apple Silicon hardware, and does throughput degrade during a sustained decode run?
- **RQ4 (KV cache):** How much memory does KV-cache quantization save and what accuracy does it cost on long context?

We answer RQ1–RQ3 with measured results for LFM3-1.7B on macOS. RQ4 could not be measured on this model: its sliding-attention layers use a rotating KV cache whose quantization is not implemented in the pinned Python and Swift runtimes, and Swift silently skips those layers. We document this limitation and specify the model and runtime for a follow-up test instead of publishing partial KV numbers.

## 2. Related Work

**Post-training quantization.** Integer quantization of weights to 8 or 4 bits is now standard for local inference. LLM.int8() showed that 8-bit weights and activations can preserve quality with careful handling of outliers [1]. GPTQ [2] and AWQ [3] introduced layer-wise weight rounding and activation-aware scaling that make 4-bit models usable. MLX and similar runtimes provide affine group-wise weight quantization and on-device kernels for Apple Silicon.

**Multilingual effects of quantization.** Marchisio et al. [4] reported that quantization affects languages with non-Latin scripts more than English and that degradation depends on the task. Our RQ2 tests whether this effect is visible on a small on-device model with Korean (KMMLU, HAE-RAE) and English (MMLU) evaluations.

**Evaluation.** We use standard datasets: GSM8K [5] for grade-school mathematics, MMLU [6] for English knowledge, KMMLU [7] for Korean professional knowledge, HAE-RAE Bench [8] for Korean language and culture, and IFEval [9] for verifiable instruction following. Long-context retrieval uses a needle-in-a-haystack generator [10] with Wikipedia filler. QLLM-INFER [11] is a recent open benchmark for quantization; its methodology — fixed conditions, multiple precision levels, quality together with system metrics — is close to ours, at a smaller scale on a single device platform.

## 3. Experimental Setup

### 3.1 Model and checkpoints

We evaluate LFM3-1.7B from Liquid AI. The model has 24 layers: 13 convolution layers, 5 sliding-attention layers with a 256-token window, and 6 full-attention layers; hidden size is 2048 and the vocabulary has 128,000 tokens. We use the official MLX checkpoints published on Hugging Face: BF16, 8-bit, 6-bit, 5-bit, 4-bit, and an optimized 4-bit checkpoint from `mlx-community`. Every repository is pinned to a commit hash in `configs/models.yaml`; a cached snapshot with a different hash is rejected by the runner. All checkpoints use the same tokenizer and chat template.

Decoding is greedy (`temperature = 0`, `top_k = 1`, no repetition penalty) with the official chat template and thinking disabled (`enable_thinking = false`). There is no system message. `max_tokens` is 512 for GSM8K, 1024 for IFEval, 32 for needle, and 256 for the legacy sanity set. Multiple-choice tasks use log-likelihood scoring instead of free generation: the prompt ends with the assistant prefix `Answer: (` and we sum the probability of the letter's token spellings. The runner records the total probability mass on all answer letters (`letter_mass`), which is 0.94–1.00 for LFM3 after this prefix.

The Python runner uses `mlx-lm` pinned at commit `bd0c171d` and `mlx` 0.32.5, which matches the MLX core bundled with `mlx-swift` 0.33.1 in the app. All quality runs for this report were produced on an Apple M4 Pro with 24 GB RAM, macOS 27.2.1, Python 3.13.13, and offline Hugging Face caches. Each run writes a manifest with model file hashes, revisions, package versions, generation settings, and the repository commit; raw JSONL records are kept next to it.

### 3.2 Datasets and subsamples

Fixed subsamples were drawn once with seed 2027 and stored as item IDs in `data/subsets/`:

| Dataset | Language | Items | Task | Scoring |
|---|---|---|---|---|
| GSM8K test | English | 250 | Math word problems | Final `Answer: <number>` line; strict numeric comparison |
| MMLU test | English | 300, stratified by subject | Knowledge, 4 choices | Letter log-likelihood |
| KMMLU test | Korean | 300, stratified by subject | Knowledge, 4 choices | Letter log-likelihood |
| HAE-RAE Bench 1.1 | Korean | 200, stratified by task | Language and culture, multiple choice (11 subsets; free-form lyrics/proverbs denoising excluded) | Letter log-likelihood |
| IFEval | English | 250 | Verifiable instruction following | Official strict checker; prompt- and instruction-level accuracy |
| Needle | EN / KO / RU | 90 (3 lengths × 10 depths × 3 languages) | Long-context retrieval | Exact secret code |
| Legacy Suite 2.0 | Russian / English | 24 | Regression only | Existing strict checks |

Needle prompts use different Wikipedia paragraphs, exact token lengths of 2048, 4096, and 8192 tokens as cut by the model tokenizer, needle depths from 0% to 90% in steps of 10%, and questions in the same language as the filler. Legacy tasks are reported only as a regression check and are not used for conclusions. Dataset licenses and pinned dataset revisions are listed in `Benchmarks/README.md`.

### 3.3 Quality statistics

For each model × precision × dataset we report accuracy with a 95% percentile bootstrap confidence interval (10,000 resamples over examples), the format-error rate, the truncation rate, and — for IFEval — instruction-level accuracy. We compare every quantized checkpoint against BF16 on the same item IDs with an exact two-sided McNemar test. We report the paired accuracy difference in percentage points, relative loss, and the discordant pair counts (`b`: BF16 correct and quantized wrong; `c`: BF16 wrong and quantized correct). We do not compute one overall score across categories.

### 3.4 On-device performance protocol

The Swift protocol (version 1.2.0) runs inside `InferenceEngine` with a direct token path that bypasses chat composition, system prompts, tools, and history. Prefill lengths are 128, 1024, 4096, and 8192 tokens built from neutral text and cut by the model tokenizer. Decode uses exactly 256 tokens through `TokenIterator` and does not stop at EOS. Each point has one warmup and ten measured repetitions; models and scenarios are shuffled with seed 2027. Before every repetition the MLX peak memory counter is reset. The protocol separates prefill time, time to first token (TTFT), decode time, MLX active/cache/peak memory, `phys_footprint`, prefill and decode energy from the process `task_energy` counter, thermal state before and after, and cooldown wait. A fixed 5-second pause follows every measured repetition, and the runner waits up to 120 seconds for thermal state to return to nominal.

The long-run test decodes continuously for 600 seconds and samples tokens/s, energy, thermal state, and battery every 5 seconds. Its iterator budget is 4096 tokens; when the iterator restarts, the prompt prefill window is excluded from time, token, and energy accounting. Measurements run on the macOS Release build (`-O`); Debug (`-Onone`) runs are rejected by the runner. The manifest records build configuration, optimization level, package versions, and the app commit.

## 4. Results

### 4.1 Quality: which abilities break first (RQ1)

Table 1 reports accuracy by dataset and checkpoint. Full confidence intervals, format-error rates, truncation rates, and paired tests are in Appendix A and `eval/results/tables/`.

| Dataset | BF16 | 8-bit | 6-bit | 5-bit | 4-bit | OptiQ 4-bit |
|---|---:|---:|---:|---:|---:|---:|
| GSM8K (math, EN) | 76.8% | 76.0% | 76.0% | 69.6% | 70.4% | 70.0% |
| MMLU (knowledge, EN) | 54.3% | 53.7% | 53.0% | 53.0% | 53.0% | 54.0% |
| KMMLU (knowledge, KO) | 31.7% | 31.7% | 31.0% | 30.7% | 26.0% | 35.3% |
| HAE-RAE (language/culture, KO) | 37.5% | 39.0% | 37.5% | 39.5% | 41.0% | 35.5% |
| IFEval, prompt-level (instructions, EN) | 68.8% | 67.6% | 66.4% | 69.2% | 60.0% | 68.8% |
| Needle (long context, EN/KO/RU) | 100.0% | 100.0% | 100.0% | 100.0% | 100.0% | 100.0% |
| Legacy (regression only, n = 24) | 62.5% | 62.5% | 54.2% | 66.7% | 58.3% | 62.5% |

**8-bit and 6-bit preserve every measured ability.** No paired comparison against BF16 is significant at p < 0.05 (smallest p = 0.388, MMLU 6-bit). The largest point estimate is a 2.4-point IFEval drop at 6-bit, well inside its ±6-point confidence interval and not significant (p = 0.392).

**5-bit breaks GSM8K first.** At 5-bit, all non-math datasets stay flat: IFEval is +0.4 points (p = 1.000), MMLU −1.3 (p = 0.557), KMMLU −1.0 (p = 0.711), HAE-RAE +2.0 (p = 0.557). GSM8K alone drops by 7.2 points (69.6% vs 76.8%, p = 0.004; 27 items BF16-correct/5-bit-wrong versus 9 the other way). The drop is accompanied by more format errors (28.8% vs 20.4%) and truncated answers (32.8% vs 23.2%), so part of the loss is failure to finish with a parsable `Answer:` line rather than pure arithmetic failure.

**4-bit loses instruction following and Korean knowledge in addition to math.** Ordinary 4-bit shows three significant drops: IFEval −8.8 points (60.0% vs 68.8%, p = 0.005; instruction-level accuracy 70.0% vs 75.7%; truncated 32.0% vs 17.6%), GSM8K −6.4 points (p = 0.014), and KMMLU −5.7 points (26.0% vs 31.7%, p = 0.043). MMLU stays at 53.0% (−1.3, p = 0.678) and HAE-RAE rises to 41.0% (+3.5, p = 0.311, not significant). The optimized OptiQ 4-bit checkpoint does not reproduce the IFEval or KMMLU losses (IFEval 68.8%, p = 1.000; KMMLU 35.3%, +3.7, p = 0.080) but still loses 6.8 points on GSM8K (p = 0.003).

**Needle does not separate checkpoints.** Every checkpoint gets 90/90 correct at 2048, 4096, and 8192 tokens, across all depths and all three languages. The task is at ceiling for this model on our filler and cannot rank quantization levels at this scale.

**Legacy tasks are a regression check only.** With 24 items the confidence interval is ±15–20 points and no paired difference is significant (all p ≥ 0.625); these scores are excluded from the conclusions.

### 4.2 Language comparison (RQ2)

We see no consistent evidence that Korean degrades more than English at the same precision. At 8, 6, and 5 bits every language gap is within 1.5 points and not significant. At ordinary 4-bit the Korean professional-knowledge task loses 5.7 points (KMMLU, p = 0.043) while English MMLU loses 1.3 (p = 0.678) and Korean HAE-RAE gains 3.5 (p = 0.311, n = 200); OptiQ 4-bit instead improves KMMLU by 3.7 points (p = 0.080). Only one of the two Korean tasks shows a significant 4-bit loss, and the baseline KMMLU score (31.7%) is close to the 25% chance level for four choices, so its confidence interval is wide. Our data are compatible with a larger quantization sensitivity of Korean on knowledge questions at 4-bit, but they do not establish a general Korean penalty across capabilities.

### 4.3 Speed, memory, and energy on a Mac

All six matrix runs used the Release build (`-O`), protocol 1.2.0, one warmup and ten measured repetitions per scenario, shuffled order, a 5-second pause after each repetition, and no preflight warnings. The host is a Mac16,8 (Apple M4 Pro, 24 GB RAM) with macOS 27.2.1. Every sample reported nominal thermal state before and after; one 5-bit repetition waited 85.9 seconds for the thermal state to return to nominal. The runs took place on a shared desktop, not on a dedicated idle test machine.

| Checkpoint | Peak MLX MB, 1024 | Peak MLX MB, 8192 | `phys_footprint` MB, 1024 | Prefill tok/s, 1024 | Prefill tok/s, 8192 |
|---|---:|---:|---:|---:|---:|
| BF16 | 3642 | 3739 | 3690 | 1534 | 1772 |
| 8-bit | 2339 | 2475 | 2126 | 1537 | 1656 |
| 6-bit | 2000 | 2095 | 1698 | 1507 | 1541 |
| 5-bit | 1803 | 1927 | 1502 | 1599 | 1586 |
| 4-bit | 1634 | 1775 | 1283 | 1534 | 1668 |
| OptiQ 4-bit | 1953 | 2050 | 1630 | 1661 | 1674 |

**Memory is the clean system result.** At an 8192-token prompt, peak MLX memory falls from 3739 MB at BF16 to 1775 MB at 4-bit — 2.1× less — and to 2050 MB at OptiQ 4-bit. At 1024 tokens the BF16-to-4-bit drop is 3642 to 1634 MB (2.2×). Process footprint follows the same order: 3690 MB at BF16, 2126 MB at 8-bit, 1698 MB at 6-bit, 1502 MB at 5-bit, 1283 MB at 4-bit, and 1630 MB at OptiQ 4-bit (all at 1024 tokens). The optimized 4-bit checkpoint uses more memory than plain 4-bit and sits between 5-bit and 6-bit, despite the same nominal 4-bit weight width.

**Prefill throughput is stable and roughly precision-independent.** For prompts of 1024–8192 tokens, median prefill speed is 1.5–1.8k tokens/s for every checkpoint, within about 10% noise; the 128-token prompt is dominated by fixed overhead (469 tokens/s for BF16, 929–1127 tokens/s for the quantized checkpoints). Time to first token equals prefill time at these sizes: about 0.65–0.68 s for 1024 tokens and 4.6–5.0 s for 8192 tokens.

**Decode throughput is not usable for ranking on this host.** The same checkpoint alternated between two throughput bands, about 55 tokens/s and 130–200 tokens/s, within a single run (4-bit: 53.5–201.9 tokens/s across 40 samples; BF16: 51.4–66.8; 8-bit: 48.8–120.8; 6-bit: 45.6–143.2; 5-bit: 26.0–163.0; OptiQ 4-bit: 47.3–154.2). The slow band appears at every precision, including BF16 and 4-bit, and does not follow prompt length. Because the test Mac was shared with other desktop work, we do not interpret these differences as quantization effects and recommend repeating Part B on an idle machine before quoting decode speed.

**Energy is provisional.** Process `task_energy` counters gave median 0.0025–0.018 J per decode token across checkpoints and scenarios, with implied decode power of only 0.1–2.1 W that varied with the throughput band. We could not cross-check them with `powermetrics`, and the values are not stable enough for precision comparisons; they are included in the raw files but are not used for conclusions. **Correction, 26 December 2026:** `task_energy` does not count the GPU, where MLX does its work (1.5 s of full GPU load on this Mac added 0.06 J, the same time of CPU load 5.7 J). The joules above are CPU energy only and say nothing about the cost of inference.

![Accuracy delta from BF16](eval/results/plots/heatmap_delta.png)

*Figure 1. Accuracy delta from BF16 in percentage points for every checkpoint and dataset (`eval/results/plots/heatmap_delta.png`).*

![MMLU vs KMMLU](eval/results/plots/mmlu_vs_kmmlu.png)

*Figure 2. English MMLU versus Korean KMMLU accuracy relative to BF16; no consistent Korean-only loss appears (`eval/results/plots/mmlu_vs_kmmlu.png`).*

![Pareto view](eval/results/plots/pareto.png)

*Figure 3. Accuracy versus peak MLX memory, decode throughput, and energy per token at a 1024-token prompt (`eval/results/plots/pareto.png`). Read the speed panel with the caveats above and ignore the energy panel, which counts the CPU only; the memory panel is the stable one.*

![Needle accuracy](eval/results/plots/needle.png)

*Figure 4. Needle accuracy by haystack length and checkpoint: 30/30 correct in every cell, 90/90 for every checkpoint (`eval/results/plots/needle.png`).*

### 4.4 Long continuous decode

We ran the 600-second continuous decode test on the 4-bit and BF16 checkpoints (1024-token prompt, 256-token iterator restarts with prompt windows excluded, one sample every 5 seconds, thermal state nominal for all 125 samples of both runs). The 4-bit checkpoint decoded 43,780 tokens in 598.7 seconds (73.1 tokens/s on average): its first 93 seconds ran at about 184 tokens/s, then it switched to about 55 tokens/s and stayed in the 50–56 range until the end. BF16 decoded 33,452 tokens in 598.9 seconds (55.9 tokens/s on average) and stayed between 45.8 and 62.1 tokens/s throughout. Neither run showed progressive decay below about 50 tokens/s and thermal state never left nominal, but the 4-bit early-to-late drop is the same bimodal regime seen in the matrix runs. The long-run data therefore support a stable throughput floor of about 50–56 tokens/s on this host, not a precision ranking.

![Long-run decode throughput](eval/results/plots/long_run.png)

*Figure 5. Decode throughput over the 600-second long run for 4-bit and BF16 (`eval/results/plots/long_run.png`).*

## 5. Discussion and Limitations

**Scope of the model set.** This report covers one model family, LFM3-1.7B, and six checkpoints derived from it. The optimized 4-bit checkpoint is a different quantization recipe, not a different base model. Conclusions about which capability breaks first should be checked on additional model families before they are generalized.

**Subsample size.** Each dataset has 200–300 items, so confidence intervals for accuracy are roughly ±4–6 percentage points. McNemar tests on paired items are more sensitive than independent intervals, but small effects can remain non-significant. Needle has 90 items total (10 per length × depth cell across languages), so its per-cell resolution is coarse.

**Contamination.** GSM8K, MMLU, KMMLU, HAE-RAE, and IFEval are public and may be present in pretraining data. Relative differences between quantization levels on the same items are more trustworthy than absolute scores.

**Parity between Python and the app.** On 50 shared prompts (25 GSM8K and 25 MMLU), Python and Swift agreed on prompt token counts for 50/50 prompts, on the first 32 generated token IDs for 45/50 (90%), on the full token sequence for 27/50, and on the scorer status for 50/50. The divergence starts between generated tokens 11 and 114 and comes from numerical differences between the pinned `mlx-lm` and `mlx-swift-lm` implementations and their Metal kernels, not from BOS, the chat template, or prompt composition. Accuracy measured in Python is therefore a close but not exact proxy for the app.

**RQ4 and KV-cache quantization.** LFM3-1.7B mixes convolution, sliding-attention, and full-attention layers. The sliding layers use `RotatingKVCache`; the pinned Python `mlx-lm` raises `NotImplementedError` for KV-cache quantization on that cache type. In Swift, `mlx-swift-lm @ dd8fa1f` also lacks quantization for `RotatingKVCache`, and the engine's partial-quantization path silently skips those layers. At a 4096-token prefill with `kv_bits=8`, only the 6 full-attention layers were quantized: MLX active memory fell by about 25 MB (1033 to 1007 MB), while peak memory and speed were unchanged. Because the two runtimes quantize different layer sets, their KV results cannot be compared. We exclude KV quantization on LFM3 from the results and plan RQ4 on Qwen3.5-2B-4bit, where Python `mlx-lm` supports `kv_bits=8` (verified on 18 December 2026); that model has only 6 full-attention layers out of 24, which must be considered when interpreting memory savings.

**iPhone measurements.** This run contains macOS measurements only. The physical iPhone protocol (same scenarios, Release build, airplane mode, fixed brightness, battery logging, 600-second long run) is defined in the app but was not executed for this report because no unattended physical device was available. iPhone numbers should be added before quoting mobile energy or throttling claims.

**Energy measurement.** App energy comes from the per-process `task_energy` counter around the prefill and decode windows. We did not cross-check it with `powermetrics` or Instruments in this run because `powermetrics` requires an interactive administrator password on the measurement Mac. A later check showed that the counter leaves out the GPU, so the values are not usable even as relative comparisons. Protocol 1.3.0 no longer records energy.

## 6. Conclusion

On LFM3-1.7B, weight quantization costs capability unevenly. 8-bit and 6-bit are safe across all measured tasks (no significant paired difference from BF16, all p ≥ 0.38). The first significant loss appears at 5-bit on GSM8K (−7.2 points, p = 0.004), partly through more format errors and truncation. Ordinary 4-bit loses instruction following (IFEval −8.8 points, p = 0.005) and Korean professional knowledge (KMMLU −5.7, p = 0.043) in addition to math; the optimized OptiQ 4-bit checkpoint avoids the IFEval and KMMLU drops but still loses 6.8 points on GSM8K (p = 0.003). English MMLU is the most stable task (within 1.3 points at every precision, p ≥ 0.39), needle retrieval is at ceiling (100% for every checkpoint), and we find no consistent Korean-only penalty except on KMMLU at ordinary 4-bit. On the system side, peak MLX memory at an 8192-token prompt halves from 3739 MB at BF16 to 1775 MB at 4-bit; prefill throughput stays near 1.5–1.8k tokens/s. Decode speed and energy need a dedicated idle-host rerun because they varied by up to 3.5× within a checkpoint on the shared desktop. For deployment, 6-bit is the safest quality-preserving default, 5-bit is acceptable if math formatting matters less, and ordinary 4-bit should be tested specifically on instruction-following and Korean knowledge before use.

## Appendix A. Full tables

### A.1 Accuracy, confidence intervals, and error rates

| Dataset | Quant | n | Accuracy, % (95% CI) | Format error, % | Truncated, % | Instruction acc., % |
|---|---|---:|---|---:|---:|---:|
| gsm8k | bf16 | 250 | 76.8 (71.6–82.0) | 20.4 | 23.2 | — |
| gsm8k | int8 | 250 | 76.0 (70.8–81.2) | 21.6 | 23.2 | — |
| gsm8k | int6 | 250 | 76.0 (70.8–81.2) | 21.2 | 24.8 | — |
| gsm8k | int5 | 250 | 69.6 (64.0–75.2) | 28.8 | 32.8 | — |
| gsm8k | int4 | 250 | 70.4 (64.8–76.0) | 27.2 | 32.4 | — |
| gsm8k | optiq-4bit | 250 | 70.0 (64.0–75.6) | 28.0 | 29.6 | — |
| mmlu | bf16 | 300 | 54.3 (48.7–60.0) | 0.0 | 0.0 | — |
| mmlu | int8 | 300 | 53.7 (48.0–59.3) | 0.0 | 0.0 | — |
| mmlu | int6 | 300 | 53.0 (47.3–58.7) | 0.0 | 0.0 | — |
| mmlu | int5 | 300 | 53.0 (47.3–58.7) | 0.0 | 0.0 | — |
| mmlu | int4 | 300 | 53.0 (47.3–58.7) | 0.0 | 0.0 | — |
| mmlu | optiq-4bit | 300 | 54.0 (48.3–59.7) | 0.0 | 0.0 | — |
| kmmlu | bf16 | 300 | 31.7 (26.3–37.0) | 0.0 | 0.0 | — |
| kmmlu | int8 | 300 | 31.7 (26.3–37.0) | 0.0 | 0.0 | — |
| kmmlu | int6 | 300 | 31.0 (26.0–36.3) | 0.0 | 0.0 | — |
| kmmlu | int5 | 300 | 30.7 (25.3–36.0) | 0.0 | 0.0 | — |
| kmmlu | int4 | 300 | 26.0 (21.3–31.0) | 0.0 | 0.0 | — |
| kmmlu | optiq-4bit | 300 | 35.3 (30.0–40.7) | 0.0 | 0.0 | — |
| hae-rae | bf16 | 200 | 37.5 (31.0–44.5) | 0.0 | 0.0 | — |
| hae-rae | int8 | 200 | 39.0 (32.5–46.0) | 0.0 | 0.0 | — |
| hae-rae | int6 | 200 | 37.5 (31.0–44.0) | 0.0 | 0.0 | — |
| hae-rae | int5 | 200 | 39.5 (32.5–46.5) | 0.0 | 0.0 | — |
| hae-rae | int4 | 200 | 41.0 (34.0–48.0) | 0.0 | 0.0 | — |
| hae-rae | optiq-4bit | 200 | 35.5 (29.0–42.0) | 0.0 | 0.0 | — |
| ifeval | bf16 | 250 | 68.8 (63.2–74.4) | 0.0 | 17.6 | 75.7 |
| ifeval | int8 | 250 | 67.6 (62.0–73.2) | 0.0 | 19.2 | 75.7 |
| ifeval | int6 | 250 | 66.4 (60.4–72.4) | 0.0 | 16.4 | 76.5 |
| ifeval | int5 | 250 | 69.2 (63.2–74.8) | 0.0 | 15.6 | 76.2 |
| ifeval | int4 | 250 | 60.0 (54.0–66.0) | 0.0 | 32.0 | 70.0 |
| ifeval | optiq-4bit | 250 | 68.8 (63.2–74.4) | 0.0 | 18.0 | 76.8 |
| needle | bf16 | 90 | 100.0 (100.0–100.0) | 0.0 | 0.0 | — |
| needle | int8 | 90 | 100.0 (100.0–100.0) | 0.0 | 0.0 | — |
| needle | int6 | 90 | 100.0 (100.0–100.0) | 0.0 | 0.0 | — |
| needle | int5 | 90 | 100.0 (100.0–100.0) | 0.0 | 0.0 | — |
| needle | int4 | 90 | 100.0 (100.0–100.0) | 0.0 | 0.0 | — |
| needle | optiq-4bit | 90 | 100.0 (100.0–100.0) | 0.0 | 0.0 | — |
| legacy | bf16 | 24 | 62.5 (41.7–79.2) | 0.0 | 0.0 | — |
| legacy | int8 | 24 | 62.5 (41.7–79.2) | 0.0 | 4.2 | — |
| legacy | int6 | 24 | 54.2 (33.3–75.0) | 0.0 | 0.0 | — |
| legacy | int5 | 24 | 66.7 (45.8–83.3) | 0.0 | 0.0 | — |
| legacy | int4 | 24 | 58.3 (37.5–79.2) | 0.0 | 8.3 | — |
| legacy | optiq-4bit | 24 | 62.5 (41.7–79.2) | 0.0 | 0.0 | — |

### A.2 Paired comparisons against BF16 (exact two-sided McNemar)

`b` = BF16 correct and quantized wrong; `c` = BF16 wrong and quantized correct; relative loss is positive when accuracy decreases.

| Dataset | Quant | Δ vs BF16, pp | Relative loss, % | b | c | p-value |
|---|---|---:|---:|---:|---:|---:|
| gsm8k | int8 | −0.8 | +1.0 | 7 | 5 | 0.774 |
| gsm8k | int6 | −0.8 | +1.0 | 12 | 10 | 0.832 |
| gsm8k | int5 | −7.2 | +9.4 | 27 | 9 | 0.004 |
| gsm8k | int4 | −6.4 | +8.3 | 27 | 11 | 0.014 |
| gsm8k | optiq-4bit | −6.8 | +8.9 | 24 | 7 | 0.003 |
| mmlu | int8 | −0.7 | +1.2 | 3 | 1 | 0.625 |
| mmlu | int6 | −1.3 | +2.5 | 8 | 4 | 0.388 |
| mmlu | int5 | −1.3 | +2.5 | 15 | 11 | 0.557 |
| mmlu | int4 | −1.3 | +2.5 | 28 | 24 | 0.678 |
| mmlu | optiq-4bit | −0.3 | +0.6 | 15 | 14 | 1.000 |
| kmmlu | int8 | +0.0 | +0.0 | 3 | 3 | 1.000 |
| kmmlu | int6 | −0.7 | +2.1 | 6 | 4 | 0.754 |
| kmmlu | int5 | −1.0 | +3.2 | 16 | 13 | 0.711 |
| kmmlu | int4 | −5.7 | +17.9 | 40 | 23 | 0.043 |
| kmmlu | optiq-4bit | +3.7 | −11.6 | 11 | 22 | 0.080 |
| hae-rae | int8 | +1.5 | −4.0 | 1 | 4 | 0.375 |
| hae-rae | int6 | +0.0 | +0.0 | 5 | 5 | 1.000 |
| hae-rae | int5 | +2.0 | −5.3 | 11 | 15 | 0.557 |
| hae-rae | int4 | +3.5 | −9.3 | 14 | 21 | 0.311 |
| hae-rae | optiq-4bit | −2.0 | +5.3 | 14 | 10 | 0.541 |
| ifeval | int8 | −1.2 | +1.7 | 11 | 8 | 0.648 |
| ifeval | int6 | −2.4 | +3.5 | 20 | 14 | 0.392 |
| ifeval | int5 | +0.4 | −0.6 | 18 | 19 | 1.000 |
| ifeval | int4 | −8.8 | +12.8 | 39 | 17 | 0.005 |
| ifeval | optiq-4bit | +0.0 | +0.0 | 16 | 16 | 1.000 |
| needle | int8 | +0.0 | +0.0 | 0 | 0 | 1.000 |
| needle | int6 | +0.0 | +0.0 | 0 | 0 | 1.000 |
| needle | int5 | +0.0 | +0.0 | 0 | 0 | 1.000 |
| needle | int4 | +0.0 | +0.0 | 0 | 0 | 1.000 |
| needle | optiq-4bit | +0.0 | +0.0 | 0 | 0 | 1.000 |
| legacy | int8 | +0.0 | +0.0 | 0 | 0 | 1.000 |
| legacy | int6 | −8.3 | +13.3 | 3 | 1 | 0.625 |
| legacy | int5 | +4.2 | −6.7 | 1 | 2 | 1.000 |
| legacy | int4 | −4.2 | +6.7 | 2 | 1 | 1.000 |
| legacy | optiq-4bit | +0.0 | +0.0 | 1 | 1 | 1.000 |

Source CSV files: `eval/results/tables/summary.csv` and `eval/results/tables/deltas.csv`.

## References

[1] T. Dettmers, M. Lewis, Y. Belkada, L. Zettlemoyer. LLM.int8(): 8-bit Matrix Multiplication for Transformers at Scale. NeurIPS 2022.

[2] E. Frantar, S. Ashkboos, T. Hoefler, D. Alistarh. GPTQ: Accurate Post-Training Quantization for Generative Pre-trained Transformers. ICLR 2023.

[3] J. Lin et al. AWQ: Activation-aware Weight Quantization for LLM Compression and Acceleration. MLSys 2024.

[4] K. Marchisio et al. How Does Quantization Affect Multilingual LLMs? arXiv:2407.03211, 2024.

[5] K. Cobbe, V. Kosaraju, M. Bavarian, et al. Training Verifiers to Solve Math Word Problems. arXiv:2110.14168, 2021.

[6] D. Hendrycks, C. Burns, S. Basart, A. Zou, M. Mazeika, D. Song, J. Steinhardt. Measuring Massive Multitask Language Understanding. ICLR 2021.

[7] G. Son et al. KMMLU: Measuring Massive Multitask Korean Benchmark. arXiv:2402.11548, 2024.

[8] G. Son et al. HAE-RAE Bench: Evaluation of Korean Knowledge in Language Models. arXiv:2309.02706, 2023.

[9] J. Zhou, T. Lu, S. Mishra, S. Brahma, S. Basu, Y. Luan, D. Zhou, L. Hou. Instruction-Following Evaluation for Large Language Models. arXiv:2311.07911, 2023.

[10] G. Kamradt. Needle in a Haystack: Pressure Testing LLMs. 2023. https://github.com/gkamradt/LLMTest_NeedleInAHaystack

[11] Dnotitia and Hanyang University AIHA Lab. QLLM-INFER: open benchmark for LLM quantization. 2025.
