"""Statistics for quality results: bootstrap CI, McNemar, deltas."""

from __future__ import annotations

import argparse
import json
import math
from pathlib import Path
from typing import Any, Iterable, Sequence

import numpy as np
from scipy import stats as scipy_stats

from . import SEED


def accuracy(correct: Sequence[bool]) -> float:
    if not correct:
        return 0.0
    return sum(1 for value in correct if value) / len(correct)


def bootstrap_ci(
    correct: Sequence[bool],
    n_boot: int = 10_000,
    seed: int = SEED,
    alpha: float = 0.05,
) -> tuple[float, float]:
    """Percentile bootstrap 95% CI over examples."""
    values = np.asarray([1.0 if value else 0.0 for value in correct], dtype=float)
    if values.size == 0:
        return (0.0, 0.0)
    rng = np.random.default_rng(seed)
    indices = rng.integers(0, values.size, size=(n_boot, values.size))
    means = values[indices].mean(axis=1)
    low = float(np.quantile(means, alpha / 2))
    high = float(np.quantile(means, 1 - alpha / 2))
    return (low, high)


def mcnemar(
    baseline: Sequence[bool],
    candidate: Sequence[bool],
) -> dict[str, Any]:
    """Exact McNemar test on paired binary outcomes.

    `b` = baseline correct, candidate wrong; `c` = baseline wrong, candidate
    correct. The p-value is the exact two-sided binomial test.
    """
    if len(baseline) != len(candidate):
        raise ValueError("paired outcomes must have the same length")
    b = sum(1 for base, cand in zip(baseline, candidate) if base and not cand)
    c = sum(1 for base, cand in zip(baseline, candidate) if not base and cand)
    discordant = b + c
    if discordant == 0:
        p_value = 1.0
    else:
        # binomtest's two-sided p-value is the exact McNemar p-value.
        p_value = float(scipy_stats.binomtest(min(b, c), discordant, 0.5).pvalue)
    statistic = ((abs(b - c) - 1) ** 2 / discordant) if discordant > 0 else 0.0
    return {
        "b": b,
        "c": c,
        "discordant": discordant,
        "statistic": statistic,
        "p_value": p_value,
    }


def summarize_records(records: Sequence[dict[str, Any]]) -> dict[str, Any]:
    """Accuracy, CI, format-error rate, truncation rate for one group."""
    n = len(records)
    correct = [record["status"] == "correct" for record in records]
    format_errors = [record["status"] == "format_error" for record in records]
    truncated = [bool(record.get("truncated")) for record in records]
    low, high = bootstrap_ci(correct)
    instruction_total = 0
    instruction_passed = 0
    score_total = 0.0
    score_count = 0
    for record in records:
        extracted = record.get("extracted")
        if isinstance(extracted, dict):
            followed = extracted.get("follow_instruction_list")
            if isinstance(followed, list):
                instruction_total += len(followed)
                instruction_passed += sum(1 for ok in followed if ok)
            partial = extracted.get("score")
            if isinstance(partial, (int, float)):
                score_total += float(partial)
                score_count += 1
    return {
        "n": n,
        "correct": sum(correct),
        "accuracy": accuracy(correct),
        "ci_low": low,
        "ci_high": high,
        "format_error_rate": accuracy(format_errors),
        "truncated_rate": accuracy(truncated),
        "instruction_accuracy": (
            instruction_passed / instruction_total if instruction_total else None
        ),
        "n_instructions": instruction_total,
        "score_mean": score_total / score_count if score_count else None,
    }


def compare_to_baseline(
    records: Sequence[dict[str, Any]],
    baseline_records: Sequence[dict[str, Any]],
) -> dict[str, Any]:
    """Delta in percentage points, relative loss, and McNemar p-value."""
    baseline_by_id = {record["item_id"]: record for record in baseline_records}
    pairs = [
        (baseline_by_id[record["item_id"]], record)
        for record in records
        if record["item_id"] in baseline_by_id
    ]
    if not pairs:
        return {}
    base_correct = [base["status"] == "correct" for base, _ in pairs]
    cand_correct = [cand["status"] == "correct" for _, cand in pairs]
    base_acc = accuracy(base_correct)
    cand_acc = accuracy(cand_correct)
    delta_pp = (cand_acc - base_acc) * 100
    relative_loss = (
        (base_acc - cand_acc) / base_acc * 100 if base_acc > 0 else float("nan")
    )
    test = mcnemar(base_correct, cand_correct)
    return {
        "n_paired": len(pairs),
        "baseline_accuracy": base_acc,
        "candidate_accuracy": cand_acc,
        "delta_pp": delta_pp,
        "relative_loss_pct": relative_loss,
        **test,
    }


def load_records(path: str | Path) -> list[dict[str, Any]]:
    records: list[dict[str, Any]] = []
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            if line.strip():
                records.append(json.loads(line))
    return records


def summarize_records_all(records: Sequence[dict[str, Any]]) -> list[dict[str, Any]]:
    """Group records by model, quant, dataset and mode across all files."""
    groups: dict[tuple, list[dict[str, Any]]] = {}
    for record in records:
        key = (
            record.get("model"),
            record.get("quant"),
            record.get("dataset"),
            record.get("mode", "generation"),
        )
        groups.setdefault(key, []).append(record)
    rows: list[dict[str, Any]] = []
    for key in sorted(groups, key=lambda k: tuple(str(x) for x in k)):
        model, quant, dataset, mode = key
        summary = summarize_records(groups[key])
        summary.update(
            {"model": model, "quant": quant, "dataset": dataset, "mode": mode}
        )
        rows.append(summary)
    return rows


def summarize_file(path: str | Path) -> list[dict[str, Any]]:
    """Group one raw JSONL file by model, quant, dataset and mode."""
    return summarize_records_all(load_records(path))


def build_deltas(
    records: Sequence[dict[str, Any]],
    baseline_quant: str = "bf16",
) -> list[dict[str, Any]]:
    """Paired comparison of every quantization against the baseline quant.

    Pairs are built per (model, dataset, mode) on identical item IDs, so the
    McNemar test compares the same examples.
    """
    groups: dict[tuple, list[dict[str, Any]]] = {}
    for record in records:
        key = (
            record.get("model"),
            record.get("quant"),
            record.get("dataset"),
            record.get("mode", "generation"),
        )
        groups.setdefault(key, []).append(record)

    rows: list[dict[str, Any]] = []
    datasets = sorted({key[2] for key in groups if key is not None})
    quant_priority = [
        "bf16", "int8", "int6", "int5", "int4", "optiq-4bit",
    ]
    for model in sorted({key[0] for key in groups}, key=str):
        model_quants = {key[1] for key in groups if key[0] == model}
        if baseline_quant in model_quants:
            model_baseline = baseline_quant
        else:
            # A family without a BF16 checkpoint (distributed only as MLX
            # quants) is compared against its highest precision checkpoint.
            model_baseline = next(
                (quant for quant in quant_priority if quant in model_quants),
                None,
            )
        if model_baseline is None:
            continue
        for dataset in datasets:
            for mode in sorted({key[3] for key in groups}):
                baseline = groups.get((model, model_baseline, dataset, mode))
                if not baseline:
                    continue
                for quant in sorted({key[1] for key in groups}, key=str):
                    if quant in (None, model_baseline):
                        continue
                    candidate = groups.get((model, quant, dataset, mode))
                    if not candidate:
                        continue
                    comparison = compare_to_baseline(candidate, baseline)
                    if not comparison:
                        continue
                    rows.append(
                        {
                            "model": model,
                            "quant": quant,
                            "dataset": dataset,
                            "mode": mode,
                            "baseline_quant": model_baseline,
                            **comparison,
                        }
                    )
    return rows


def main(argv: Iterable[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Summarize raw quality results")
    parser.add_argument("--raw", nargs="+", required=True)
    parser.add_argument("--out", default=None)
    parser.add_argument(
        "--deltas-out",
        default=None,
        help="paired deltas and McNemar p-values (default: deltas.csv next to --out)",
    )
    parser.add_argument("--baseline-quant", default="bf16")
    args = parser.parse_args(list(argv) if argv is not None else None)

    records: list[dict[str, Any]] = []
    for path in args.raw:
        records.extend(load_records(path))
    rows = summarize_records_all(records)
    if args.out:
        import pandas as pd

        out = Path(args.out)
        out.parent.mkdir(parents=True, exist_ok=True)
        pd.DataFrame(rows).to_csv(out, index=False)
        print(f"wrote {len(rows)} rows -> {out}")
        deltas_out = (
            Path(args.deltas_out)
            if args.deltas_out
            else out.with_name("deltas.csv")
        )
        deltas = build_deltas(records, baseline_quant=args.baseline_quant)
        pd.DataFrame(deltas).to_csv(deltas_out, index=False)
        print(f"wrote {len(deltas)} rows -> {deltas_out}")
    else:
        for row in rows:
            print(json.dumps(row, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
