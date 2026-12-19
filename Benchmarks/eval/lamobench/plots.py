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
import numpy as np  # noqa: E402
import pandas as pd  # noqa: E402

QUANT_ORDER = ["bf16", "int8", "int6", "int5", "int4", "optiq-4bit"]
DATASET_ORDER = ["gsm8k", "mmlu", "kmmlu", "hae-rae", "ifeval", "needle", "legacy"]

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
QUANT_LABELS = {
    "bf16": "BF16",
    "int8": "8-bit",
    "int6": "6-bit",
    "int5": "5-bit",
    "int4": "4-bit",
    "optiq-4bit": "OptiQ 4-bit",
}
DATASET_LABELS = {
    "gsm8k": "GSM8K (math)",
    "mmlu": "MMLU (EN)",
    "kmmlu": "KMMLU (KO)",
    "hae-rae": "HAE-RAE (KO)",
    "ifeval": "IFEval",
    "needle": "Needle",
    "legacy": "Legacy",
}

INK = "#1a1d23"
ACCENT = "#1f3a68"
MUTED = "#5b6270"
GRID = "#d9dee8"
QUANT_COLORS = {
    "bf16": "#1f3a68",
    "int8": "#3f6fb5",
    "int6": "#2f8f8a",
    "int5": "#d99a2b",
    "int4": "#c94c5b",
    "optiq-4bit": "#7b5ea7",
}
DATASET_COLORS = {
    "gsm8k": "#c94c5b",
    "mmlu": "#1f3a68",
    "kmmlu": "#d99a2b",
    "hae-rae": "#2f8f8a",
    "ifeval": "#7b5ea7",
    "needle": "#5b6270",
    "legacy": "#8f6b4a",
}


def _apply_style() -> None:
    """Set a single matplotlib style for all report figures."""
    plt.rcParams.update(
        {
            "font.family": "sans-serif",
            "font.sans-serif": ["Helvetica Neue", "Arial", "DejaVu Sans"],
            "font.size": 9.5,
            "axes.titlesize": 11.5,
            "axes.titleweight": "bold",
            "axes.labelsize": 9.5,
            "axes.edgecolor": "#8b93a1",
            "axes.linewidth": 0.8,
            "axes.labelcolor": INK,
            "text.color": INK,
            "xtick.color": MUTED,
            "ytick.color": MUTED,
            "xtick.labelsize": 8.5,
            "ytick.labelsize": 8.5,
            "axes.spines.top": False,
            "axes.spines.right": False,
            "axes.grid": True,
            "grid.color": GRID,
            "grid.linewidth": 0.6,
            "grid.alpha": 0.6,
            "figure.facecolor": "white",
            "savefig.facecolor": "white",
            "legend.frameon": False,
            "legend.fontsize": 9,
        }
    )


_apply_style()


def _ordered(values: Iterable[str]) -> list[str]:
    present = list(dict.fromkeys(values))
    known = [q for q in QUANT_ORDER if q in present]
    return known + [q for q in present if q not in known]


def _dataset_order(values: Iterable[str]) -> list[str]:
    present = list(dict.fromkeys(values))
    known = [d for d in DATASET_ORDER if d in present]
    return known + [d for d in present if d not in known]


def _quant_label(quant: str) -> str:
    return QUANT_LABELS.get(quant, quant)


def _dataset_label(dataset: str) -> str:
    return DATASET_LABELS.get(dataset, dataset)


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
    frame = frame.loc[_dataset_order(frame.index)]
    frame = frame[[q for q in _ordered(frame.columns)]]
    fig, ax = plt.subplots(figsize=(1.25 * len(frame.columns) + 2.4, 0.62 * len(frame) + 1.9))
    image = ax.imshow(
        frame.values, cmap="RdBu", vmin=-40, vmax=40, aspect="auto", interpolation="nearest"
    )
    ax.set_xticks(range(len(frame.columns)), [_quant_label(q) for q in frame.columns])
    ax.set_yticks(range(len(frame.index)), [_dataset_label(d) for d in frame.index])
    ax.grid(False)
    for spine in ax.spines.values():
        spine.set_visible(False)
    ax.tick_params(length=0, colors=INK)
    for i in range(frame.shape[0]):
        for j in range(frame.shape[1]):
            value = frame.values[i, j]
            if pd.notna(value):
                color = "white" if abs(value) > 26 else INK
                weight = "bold" if abs(value) >= 5 else "normal"
                ax.text(
                    j,
                    i,
                    f"{value:+.1f}",
                    ha="center",
                    va="center",
                    fontsize=9.5,
                    color=color,
                    fontweight=weight,
                )
    colorbar = fig.colorbar(image, ax=ax, fraction=0.035, pad=0.03)
    colorbar.set_label("Δ accuracy vs BF16 (percentage points)")
    colorbar.outline.set_visible(False)
    colorbar.ax.tick_params(length=0, colors=MUTED)
    ax.set_title(
        "Δ accuracy vs BF16: what breaks first",
        loc="left",
        color=ACCENT,
        pad=16,
    )
    fig.text(
        0.01,
        0.015,
        "Negative = loss vs BF16. Bold cells drop by 5 percentage points or more.",
        fontsize=8,
        color=MUTED,
    )
    fig.tight_layout(rect=(0, 0.035, 1, 1))
    out.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, dpi=200)
    plt.close(fig)
    return out


def plot_mmlu_vs_kmmlu(summary: pd.DataFrame, out: Path) -> Path:
    """Drop on MMLU vs KMMLU by quantization."""
    fig, ax = plt.subplots(figsize=(8.2, 4.3))
    styles = (
        ("mmlu", "o", QUANT_COLORS["bf16"], "MMLU (English)"),
        ("kmmlu", "s", QUANT_COLORS["int4"], "KMMLU (Korean)"),
    )
    plotted = False
    for dataset, marker, color, label in styles:
        frame = summary[summary["dataset"] == dataset]
        if frame.empty:
            continue
        base = frame[frame["quant"] == "bf16"]["accuracy"]
        if base.empty:
            continue
        base_acc = float(base.iloc[0])
        frame = frame.set_index("quant").reindex(_ordered(frame["quant"]))
        delta = (frame["accuracy"] - base_acc) * 100
        x = np.arange(len(delta))
        ax.plot(
            x,
            delta.values,
            marker=marker,
            color=color,
            markersize=6.5,
            linewidth=1.9,
            label=label,
            zorder=3,
        )
        offset = -15 if dataset == "mmlu" else 8
        for xi, value in zip(x, delta.values):
            if pd.notna(value) and abs(value) >= 0.05:
                ax.annotate(
                    f"{value:+.1f}",
                    (xi, value),
                    textcoords="offset points",
                    xytext=(0, offset),
                    ha="center",
                    fontsize=8,
                    color=color,
                    fontweight="bold",
                )
        plotted = True
    if not plotted:
        plt.close(fig)
        return out
    quants = _ordered(summary["quant"].unique())
    ax.set_xticks(range(len(quants)), [_quant_label(q) for q in quants])
    ax.axhline(0, color="#8b93a1", linewidth=0.9, zorder=1)
    ax.set_ylabel("Δ accuracy vs BF16 (percentage points)")
    ax.set_xlabel("Weight precision")
    ax.set_title("English MMLU vs Korean KMMLU by precision", loc="left", color=ACCENT, pad=14)
    ax.legend(loc="lower left")
    ax.margins(x=0.06, y=0.18)
    fig.tight_layout()
    out.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, dpi=200)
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
    lengths = sorted(frame["length"].unique())
    counts = (
        frame.groupby(["length", "quant"])["correct"].agg(["sum", "count"]).reset_index()
    )
    fig, ax = plt.subplots(figsize=(1.25 * len(quants) + 1.8, 0.56 * len(lengths) + 1.9))
    for i, length in enumerate(lengths):
        for j, quant in enumerate(quants):
            part = counts[(counts["length"] == length) & (counts["quant"] == quant)]
            if part.empty:
                continue
            hit = int(part.iloc[0]["sum"])
            total = int(part.iloc[0]["count"])
            perfect = hit == total
            ax.add_patch(
                plt.Rectangle(
                    (j - 0.44, i - 0.4),
                    0.88,
                    0.8,
                    facecolor="#e7f1ea" if perfect else "#fbe9e7",
                    edgecolor="#b9d4c2" if perfect else "#e0a79f",
                    linewidth=0.8,
                    zorder=1,
                )
            )
            ax.text(
                j,
                i,
                f"{hit}/{total}",
                ha="center",
                va="center",
                fontsize=10,
                color="#22553a" if perfect else "#8a2f25",
                fontweight="bold",
                zorder=2,
            )
    ax.set_xlim(-0.5, len(quants) - 0.5)
    ax.set_ylim(len(lengths) - 0.5, -0.5)
    ax.set_xticks(range(len(quants)), [_quant_label(q) for q in quants])
    ax.set_yticks(range(len(lengths)), [f"{n} tokens" for n in lengths])
    ax.grid(False)
    for spine in ax.spines.values():
        spine.set_visible(False)
    ax.tick_params(length=0, colors=INK)
    ax.set_title(
        f"Needle-in-a-haystack: {int(frame['correct'].sum())}/{len(frame)} correct for every checkpoint",
        loc="left",
        color=ACCENT,
        pad=14,
    )
    ax.set_xlabel("Weight precision")
    fig.text(
        0.01,
        0.015,
        "Correct answers per haystack length, summed over 10 depths and 3 languages (EN/KO/RU).",
        fontsize=8,
        color=MUTED,
    )
    fig.tight_layout(rect=(0, 0.04, 1, 1))
    out.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, dpi=200)
    plt.close(fig)
    return out


def plot_pareto(
    summary: pd.DataFrame,
    perf: pd.DataFrame,
    out: Path,
    prefill_tokens: int | None = 1024,
) -> Path:
    """Accuracy vs peak memory, plus decode throughput and energy spread."""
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
    grouped = (
        perf.groupby(["model", "quant"])
        .agg(
            decode_tok_per_s=("decode_tok_per_s", "median"),
            j_per_token=("j_per_token", "median"),
            peak_bytes=("mlx_peak_bytes", "median"),
        )
        .reset_index()
    )
    merged = summary.merge(grouped, on=["model", "quant"], how="inner")
    if merged.empty:
        return out
    merged["peak_mb"] = merged["peak_bytes"] / 1e6
    quants = _ordered(perf["quant"].unique())
    fig, axes = plt.subplots(1, 3, figsize=(16.2, 4.7))

    # Panel 1: accuracy vs peak memory. Checkpoints are ordered by peak memory
    # so every label stays readable.
    ax = axes[0]
    mem_by_quant = merged.groupby("quant")["peak_mb"].median()
    ordered_by_mem = [q for q in quants if q in mem_by_quant.index]
    ordered_by_mem.sort(key=lambda q: -mem_by_quant[q])
    positions = {q: i for i, q in enumerate(ordered_by_mem)}
    for dataset in _dataset_order(merged["dataset"].unique()):
        part = merged[merged["dataset"] == dataset].copy()
        part = part[part["quant"].isin(positions)]
        if part.empty:
            continue
        part["x"] = part["quant"].map(positions)
        part = part.sort_values("x")
        color = DATASET_COLORS.get(dataset, MUTED)
        ax.plot(
            part["x"],
            part["accuracy"] * 100,
            color=color,
            marker="o",
            markersize=4.6,
            linewidth=1.7,
            alpha=0.9,
            zorder=3,
        )
        first = part.iloc[0]
        ax.annotate(
            _dataset_label(dataset),
            (first["x"], first["accuracy"] * 100),
            textcoords="offset points",
            xytext=(-7, 0),
            ha="right",
            va="center",
            fontsize=7.6,
            color=color,
            fontweight="bold",
        )
    ax.set_xlim(-1.15, len(ordered_by_mem) - 0.7)
    ax.set_xticks(
        range(len(ordered_by_mem)),
        [
            f"{_quant_label(q)}\n{mem_by_quant[q]:.0f} MB"
            for q in ordered_by_mem
        ],
        fontsize=7.8,
    )
    ax.set_xlabel("Peak MLX memory at 1024-token prompt (left = more memory)")
    ax.set_ylabel("Accuracy, %")
    ax.set_title("Accuracy vs peak MLX memory", loc="left", color=ACCENT, pad=12)
    ax.grid(axis="x", visible=False)

    # Panels 2 and 3: spread of decode throughput and energy per token.
    legends = (
        (
            axes[1],
            "decode_tok_per_s",
            "Decode tokens / s",
            "Decode throughput (unstable host)",
            "Samples per checkpoint at a 1024-token prompt; spread shows bimodal speed.",
        ),
        (
            axes[2],
            "j_per_token",
            "J / token",
            "Decode energy per token (provisional)",
            "Derived from the process task_energy counter; not cross-checked.",
        ),
    )
    rng = np.random.default_rng(2027)
    for ax, column, ylabel, title, _note in legends:
        present = [q for q in quants if q in set(perf["quant"])]
        for x, quant in enumerate(present):
            values = perf.loc[perf["quant"] == quant, column].dropna().to_numpy()
            if values.size == 0:
                continue
            jitter = rng.uniform(-0.16, 0.16, size=values.size)
            ax.scatter(
                x + jitter,
                values,
                s=16,
                color=QUANT_COLORS.get(quant, MUTED),
                alpha=0.55,
                edgecolors="none",
                zorder=2,
            )
            median = float(np.median(values))
            ax.hlines(
                median,
                x - 0.26,
                x + 0.26,
                color=INK,
                linewidth=1.6,
                zorder=4,
            )
            ax.annotate(
                f"{median:.3f}" if column == "j_per_token" else f"{median:.0f}",
                (x + 0.28, median),
                fontsize=7.8,
                va="center",
                color=INK,
                fontweight="bold",
            )
        ax.set_xticks(range(len(present)), [_quant_label(q) for q in present])
        ax.set_xlabel("Weight precision")
        ax.set_ylabel(ylabel)
        ax.set_title(title, loc="left", color=ACCENT, pad=12)
        ax.grid(axis="x", visible=False)
        ax.margins(x=0.12)

    fig.tight_layout(w_pad=2.4)
    out.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, dpi=200)
    plt.close(fig)
    return out


def plot_long_run(long_run: pd.DataFrame, out: Path) -> Path:
    """Decode tokens/s over time from the continuous long-run test."""
    if long_run.empty:
        return out
    long_run = normalize_perf(long_run)
    long_run = long_run.copy()
    long_run["label"] = long_run["model"] + " " + long_run["quant"].astype(str)
    fig, ax = plt.subplots(figsize=(9.4, 4.4))
    for label, part in long_run.groupby("label", sort=False):
        # `elapsed_s` is the length of one sampling window, not a cumulative
        # timestamp; keep file order (chronological) and accumulate it.
        part = part.copy()
        part["elapsed_total_s"] = part["elapsed_s"].cumsum()
        quant = str(part["quant"].iloc[0])
        color = QUANT_COLORS.get(quant, ACCENT)
        display = f"LFM3 {_quant_label(quant)}"
        ax.plot(
            part["elapsed_total_s"],
            part["tokens_per_second"],
            label=display,
            color=color,
            linewidth=1.8,
        )
        # Mark the first sustained switch from the fast band (>100 tok/s) to
        # the slow band, if a run shows one.
        values = part["tokens_per_second"].to_numpy()
        times = part["elapsed_total_s"].to_numpy()
        if values.size and values[0] > 100:
            slow = np.where(values < 100)[0]
            for index in slow:
                if index + 2 < values.size and np.all(values[index : index + 3] < 100):
                    ax.axvline(
                        times[index],
                        color=color,
                        linewidth=0.8,
                        linestyle=":",
                        alpha=0.7,
                    )
                    ax.annotate(
                        f"{display}: drops at ~{times[index]:.0f} s",
                        (times[index], values[index - 1]),
                        textcoords="offset points",
                        xytext=(8, 4),
                        fontsize=8,
                        color=color,
                    )
                    break
    ax.set_xlabel("Elapsed seconds")
    ax.set_ylabel("Decode tokens / s")
    ax.set_title(
        "600-second continuous decode: 4-bit vs BF16",
        loc="left",
        color=ACCENT,
        pad=12,
    )
    ax.set_xlim(0, float(long_run.groupby("label")["elapsed_s"].sum().max()) + 5)
    ax.legend(loc="upper right")
    fig.tight_layout()
    out.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, dpi=200)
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
