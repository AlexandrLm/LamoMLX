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
import json
from pathlib import Path
from typing import Any, Iterable

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
import pandas as pd  # noqa: E402

QUANT_ORDER = ["bf16", "int8", "int6", "int5", "int4", "optiq-4bit"]


def _ordered(values: Iterable[str]) -> list[str]:
    present = list(dict.fromkeys(values))
    known = [q for q in QUANT_ORDER if q in present]
    return known + [q for q in present if q not in known]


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
) -> Path:
    """Accuracy vs J/token and vs peak memory from Part B."""
    if perf.empty or summary.empty:
        return out
    perf = perf[perf.get("warmup", False) == False]  # noqa: E712
    grouped = perf.groupby(["model", "quant"]).agg(
        energy_per_token=("energy_decode_j", "median"),
        decode_tokens=("decode_tokens", "median"),
        peak_bytes=("mlx_peak_bytes", "median"),
    ).reset_index()
    grouped["j_per_token"] = grouped["energy_per_token"] / grouped["decode_tokens"]
    merged = summary.merge(grouped, on=["model", "quant"], how="inner")
    if merged.empty:
        return out
    fig, axes = plt.subplots(1, 2, figsize=(11, 4.5))
    for ax, x, label in (
        (axes[0], "j_per_token", "J / token"),
        (axes[1], "peak_bytes", "MLX peak bytes"),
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


def main(argv: Iterable[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Plot benchmark results")
    parser.add_argument("--summary", required=True)
    parser.add_argument("--raw", nargs="*", default=[])
    parser.add_argument("--perf", default=None)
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
        perf = pd.read_json(args.perf, lines=True)
        plot_pareto(summary, perf, out / "pareto.png")
    print(f"plots written to {out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
