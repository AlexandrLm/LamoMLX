# LFM3-1.7B quantization benchmark

*One-page summary · protocol 1.2.0 · 18 December 2026 · six checkpoints, seven datasets, Mac (Apple M4 Pro)*

## Findings

- **8-bit and 6-bit preserve every measured ability.** No paired difference against BF16 is significant on any dataset (all p ≥ 0.38); the largest gap is 2.4 pp on IFEval at 6-bit (p = 0.392).
- **5-bit breaks math first.** GSM8K drops by 7.2 pp (69.6% vs 76.8%, p = 0.004), with more format errors (28.8% vs 20.4%) and truncated answers (32.8% vs 23.2%). IFEval, MMLU, KMMLU and HAE-RAE stay flat.
- **Ordinary 4-bit loses instruction following and Korean knowledge too.** IFEval −8.8 pp (p = 0.005), KMMLU −5.7 pp (p = 0.043), GSM8K −6.4 pp (p = 0.014). OptiQ 4-bit keeps IFEval (p = 1.000) and KMMLU (p = 0.080) but still loses 6.8 pp on GSM8K (p = 0.003).
- **English MMLU is the most stable task** (within 1.3 pp at every precision, p ≥ 0.39). We find no consistent Korean-only penalty except on KMMLU at ordinary 4-bit.
- **Needle-in-a-haystack does not separate checkpoints:** 90/90 correct at 2048, 4096 and 8192 tokens for every checkpoint.

## System cost on a Mac (M4 Pro, Release build)

| Checkpoint | Peak MLX MB, 8192 tokens | `phys_footprint` MB, 1024 tokens | Prefill tok/s, 1024 → 8192 |
|---|---:|---:|---:|
| BF16 | 3739 | 3690 | 1534 → 1772 |
| 8-bit | 2475 | 2126 | 1537 → 1656 |
| 6-bit | 2095 | 1698 | 1507 → 1541 |
| 5-bit | 1927 | 1502 | 1599 → 1586 |
| 4-bit | 1775 | 1283 | 1534 → 1668 |
| OptiQ 4-bit | 2050 | 1630 | 1661 → 1674 |

**Memory halves at 4-bit** (3739 → 1775 MB at 8192 tokens, 2.1×), while prefill throughput stays at 1.5–1.8k tokens/s for every checkpoint. Decode speed and energy varied by up to 3.5× within one checkpoint on the shared test desktop (two throughput regimes, about 55 and 130–200 tokens/s) and are not used for ranking; a dedicated idle-host rerun is planned. The energy counter turned out to leave out the GPU and is dropped from protocol 1.3.0.

## Recommendation

Use **6-bit** as the safest quality-preserving default. **5-bit** is acceptable when math formatting matters less. Test **ordinary 4-bit** specifically on instruction following and Korean knowledge before deployment; **OptiQ 4-bit** avoids those two drops but still loses math.

## Read more

- Full report: `REPORT.md` · `report.html` · `report.pdf`
- Raw data, tables and plots: `eval/results/` (`raw/`, `tables/`, `plots/`, `perf/`)
- Protocol and commands: `README.md` in this folder
