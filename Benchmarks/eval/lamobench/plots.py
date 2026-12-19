"""Plots for quality and performance results.

Inputs:
- `results/tables/summary.csv` from `lamobench.stats` (quality summary);
- raw quality JSONL for needle accuracy by length and depth;
- perf JSONL from the app (`Documents/PerfRuns/<run_id>/samples.jsonl`).

CLI:
    python -m lamobench.plots --summary results/tables/summary.csv \
        --raw results/raw/*.jsonl --perf perf/samples.jsonl --out results/plots
"""

from __future__ import annotations

import argparse
import glob
import json
from pathlib import Path
from typing import Any, Iterable

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
import pandas as pd  # noqa: E402

QUANT_ORDER = ["bf16", "int8", "int6", "int5", "int4", "optiq-4bit"]

# Swift PerfSample uses the variant id and its display title. Map them to the
# quality benchmark names (`lfm3-1.7b`, `int4`) before joining tables.
MODEL_IDS = {
    "LiquidAI/LFM3-1.7B-MLX-4bit": "lfm3-1.7b",
    "mlx-community/LFM3-1.7B-OptiQ-4bit": "lfm3-1.7b",
    "LiquidAI/LFM3-1.7B-MLX-5bit": "lfm3-1.7b",
    "LiquidAI/LFM3-1.7B-MLX-6bit": "lfm3-1.7b",
    "LiquidAI/LFM3-1.7B-MLX-8bit": "lfm3-1.7b",
    "LiquidAI/LFM3-1.7B-MLX-bf16": "lfm3-1.7b",
}
QUANT_TITLES = {
    "4-bit": "int4",
    "OptiQ 4-bit": "optiq-4bit",
    "5-bit": "int5",
    "6-bit": "int6",
    "8-bit": "int8",
    "BF16": "bf16",
}


def _ordered(values: Iterable[str]) -> list[str]:
    present = list(dict.fromkeys(values))
    known = [q for q in QUANT_ORDER if q in present]
    return known + [q for q in present if q not in known]


def normalize_perf(perf: pd.DataFrame) -> pd.DataFrame:
    """Map Swift model ids and quant titles to quality names."""
    frame = perf.copy()
    if "model" in frame.columns:
        frame["model"] = frame["model"].replace(MODEL_IDS)
    if "quant" in frame.columns:
        frame["quant"] = frame["quant"].replace(QUANT_TITLES)
    return frame


def plot_heatmap_delta(summary: pd.DataFrame, out: Path) -> Path:
    """Category x quantization heatmap of delta from BF16, in pp."""
    baseline = summary[summary["quant"] == "bf16"].set_index("dataset")["accuracy"]
    rows: dict[str, dict[str, float]] = {}
    for _, row in summary.iterrows():
        if row["quant"] == "bf16":
            continue
        base = baseline.get(row["dataset"])
        if base is None:
            continue
        rows.setdefault(row["dataset"], {})[row["quant"]] = (
            row["accuracy"] - base
        ) * 100
    frame = pd.DataFrame(rows).T
    frame = frame[[q for q in _ordered(frame.columns)]]
    fig, ax = plt.subplots(figsize=(1.4 * len(frame.columns) + 2, 0.6 * len(frame) + 2))
    image = ax.imshow(frame.values, cmap="RdBu", vmin=-40, vmax=40, aspect="auto")
    ax.set_xticks(range(len(frame.columns)), frame.columns)
    ax.set_yticks(range(len(frame.index)), frame.index)
    for i in range(frame.shape[0]):
        for j in range(frame.shape[1]):
            value = frame.values[i, j]
            if pd.notna(value):
                ax.text(j, i, f"{value:+.1f}", ha="center", va="center", fontsize=9)
    fig.colorbar(image, ax=ax, label="Δ accuracy vs BF16, pp")
    ax.set_title("Accuracy delta from BF16")
    fig.tight_layout()
    out.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, dpi=150)
    plt.close(fig)
    return out


def plot_mmlu_vs_kmmlu(summary: pd.DataFrame, out: Path) -> Path:
    """Drop on MMLU vs KMMLU by quantization."""
    fig, ax = plt.subplots(figsize=(8, 4.5))
    for dataset, marker in (("mmlu", "o"), ("kmmlu", "s")):
        frame = summary[summary["dataset"] == dataset]
        if frame.empty:
            continue
        base = frame[frame["quant"] == "bf16"]["accuracy"]
        if base.empty:
            continue
        base_acc = float(base.iloc[0])
        frame = frame.set_index("quant").reindex(_ordered(frame["quant"]))
        delta = (frame["accuracy"] - base_acc) * 100
        ax.plot(delta.index, delta.values, marker=marker, label=dataset.upper())
    ax.axhline(0, color="gray", linewidth=0.8)
    ax.set_ylabel("Δ accuracy vs BF16, pp")
    ax.set_title("MMLU vs KMMLU by quantization")
    ax.legend()
    fig.tight_layout()
    out.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, dpi=150)
    plt.close(fig)
    return out


def plot_needle(raw_records: list[dict[str, Any]], out: Path) -> Path:
    """Needle accuracy by length and depth for each quantization."""
    rows = [r for r in raw_records if r.get("dataset") == "needle"]
    if not rows:
        return out
    frame = pd.DataFrame(rows)
    frame["correct"] = frame["status"] == "correct"
    frame["length"] = frame["item_id"].str.split(":").str[2].astype(int)
    frame["depth"] = frame["item_id"].str.split(":").str[3].astype(int)
    quants = _ordered(frame["quant"].unique())
    fig, axes = plt.subplots(
        1, len(quants), figsize=(4.2 * len(quants), 3.8), sharey=True
    )
    if len(quants) == 1:
        axes = [axes]
    for ax, quant in zip(axes, quants):
        part = frame[frame["quant"] == quant]
        pivot = part.pivot_table(
            index="length", columns="depth", values="correct", aggfunc="mean"
        )
        image = ax.imshow(pivot.values, vmin=0, vmax=1, cmap="viridis", aspect="auto")
        ax.set_xticks(range(len(pivot.columns)), pivot.columns)
        ax.set_yticks(range(len(pivot.index)), pivot.index)
        ax.set_xlabel("depth, %")
        ax.set_title(quant)
    axes[0].set_ylabel("haystack tokens")
    fig.colorbar(image, ax=axes, label="accuracy")
    out.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, dpi=150, bbox_inches="tight")
    plt.close(fig)
    return out


def plot_pareto(
    summary: pd.DataFrame,
    perf: pd.DataFrame,
    out: Path,
    prefill_tokens: int | None = 1024,
) -> Path:
    """Accuracy vs decode tokens/s, J/token and peak memory from Part B."""
    if perf.empty or summary.empty:
        return out
    perf = normalize_perf(perf)
    if "warmup" in perf.columns:
        perf = perf[perf["warmup"] == False]  # noqa: E712
    if prefill_tokens is not None and "prefill_tokens" in perf.columns:
        selected = perf[perf["prefill_tokens"] == prefill_tokens]
        if not selected.empty:
            perf = selected
    perf = perf.copy()
    perf["decode_tok_per_s"] = perf["decode_tokens"] / perf["decode_s"].clip(lower=1e-9)
    perf["j_per_token"] = perf["energy_decode_j"] / perf["decode_tokens"].clip(lower=1)
    grouped = perf.groupby(["model", "quant"]).agg(
        decode_tok_per_s=("decode_tok_per_s", "median"),
        j_per_token=("j_per_token", "median"),
        peak_bytes=("mlx_peak_bytes", "median"),
    ).reset_index()
    merged = summary.merge(grouped, on=["model", "quant"], how="inner")
    if merged.empty:
        return out
    fig, axes = plt.subplots(1, 3, figsize=(16, 4.5))
    for ax, x, label in (
        (axes[0], "decode_tok_per_s", "decode tokens / s"),
        (axes[1], "j_per_token", "J / token"),
        (axes[2], "peak_bytes", "MLX peak bytes"),
    ):
        for _, row in merged.iterrows():
            ax.scatter(row[x], row["accuracy"], s=40)
            ax.annotate(
                f"{row['dataset']} {row['quant']}",
                (row[x], row["accuracy"]),
                fontsize=7,
                xytext=(3, 3),
                textcoords="offset points",
            )
        ax.set_xlabel(label)
        ax.set_ylabel("accuracy")
    fig.tight_layout()
    out.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, dpi=150)
    plt.close(fig)
    return out


def plot_long_run(long_run: pd.DataFrame, out: Path) -> Path:
    """Decode tokens/s over time from the continuous long-run test."""
    if long_run.empty:
        return out
    long_run = normalize_perf(long_run)
    long_run = long_run.copy()
    long_run["label"] = long_run["model"] + " " + long_run["quant"].astype(str)
    fig, ax = plt.subplots(figsize=(9, 4.5))
    for label, part in long_run.groupby("label", sort=False):
        # `elapsed_s` is the length of one sampling window, not a cumulative
        # timestamp; keep file order (chronological) and accumulate it.
        part = part.copy()
        part["elapsed_total_s"] = part["elapsed_s"].cumsum()
        ax.plot(
            part["elapsed_total_s"], part["tokens_per_second"], label=label
        )
    ax.set_xlabel("elapsed seconds")
    ax.set_ylabel("decode tokens / s")
    ax.set_title("Long-run decode throughput")
    ax.legend()
    fig.tight_layout()
    out.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, dpi=150)
    plt.close(fig)
    return out


def main(argv: Iterable[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Plot benchmark results")
    parser.add_argument("--summary", required=True)
    parser.add_argument("--raw", nargs="*", default=[])
    parser.add_argument("--perf", default=None)
    parser.add_argument(
        "--long-run",
        nargs="*",
        default=[],
        help="long_run.jsonl files or globs from the app",
    )
    parser.add_argument(
        "--perf-prefill",
        type=int,
        default=1024,
        help="prefill length used for the Pareto plot (default: 1024)",
    )
    parser.add_argument("--out", default="results/plots")
    args = parser.parse_args(list(argv) if argv is not None else None)

    out = Path(args.out)
    summary = pd.read_csv(args.summary)
    plot_heatmap_delta(summary, out / "heatmap_delta.png")
    plot_mmlu_vs_kmmlu(summary, out / "mmlu_vs_kmmlu.png")
    raw_records: list[dict[str, Any]] = []
    for path in args.raw:
        with open(path, encoding="utf-8") as handle:
            raw_records.extend(json.loads(line) for line in handle if line.strip())
    if raw_records:
        plot_needle(raw_records, out / "needle.png")
    if args.perf:
        perf_paths = args.perf if isinstance(args.perf, list) else [args.perf]
        perf_frames = []
        for path in perf_paths:
            files = sorted(glob.glob(path)) if any(c in path for c in "*?[") else [Path(path)]
            for file in files:
                perf_frames.append(pd.read_json(file, lines=True))
        if perf_frames:
            perf = pd.concat(perf_frames, ignore_index=True)
            plot_pareto(
                summary,
                perf,
                out / "pareto.png",
                prefill_tokens=args.perf_prefill,
            )
    long_run_frames = []
    for path in args.long_run or []:
        files = sorted(glob.glob(path)) if any(c in path for c in "*?[") else [Path(path)]
        for file in files:
            frame = pd.read_json(file, lines=True)
            if not frame.empty:
                long_run_frames.append(frame)
    if long_run_frames:
        plot_long_run(
            pd.concat(long_run_frames, ignore_index=True), out / "long_run.png"
        )
    print(f"plots written to {out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
