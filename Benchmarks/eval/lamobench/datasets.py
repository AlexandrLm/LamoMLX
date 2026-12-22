"""Dataset loading and deterministic fixed subsets.

Subsets are selected once with `seed = 2027` and saved as JSONL IDs in
`data/subsets/<dataset>.jsonl`. The runner reads those IDs, so a rerun uses the
same items even if the upstream dataset changes.

`datasets` is imported lazily: tests and scoring do not need it.
"""

from __future__ import annotations

import argparse
import json
import random
import zlib
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterable

import yaml

from . import SEED
from .scorers import parse_options

LETTERS = "ABCDEFGH"
EVAL_ROOT = Path(__file__).resolve().parent.parent


@dataclass
class DatasetSpec:
    name: str
    hf_id: str | None = None
    config: str | None = None
    configs: str | None = None
    # Explicit config names so an offline run never calls the Hub.
    config_list: list[str] | None = None
    # Configs loaded from the Hub list but not sampled (e.g. free-form
    # generative subsets that have no answer choices).
    exclude_configs: list[str] | None = None
    exclude_subjects: list[str] | None = None
    split: str = "test"
    revision: str | None = None
    size: int = 0
    mode: str = "generation"
    max_tokens: int = 512
    stratify: str | None = None
    fields: dict[str, Any] = field(default_factory=dict)
    generator: str | None = None
    file: str | None = None
    regression_only: bool = False
    extra: dict[str, Any] = field(default_factory=dict)


def load_yaml(path: str | Path) -> dict[str, Any]:
    with open(path, encoding="utf-8") as handle:
        return yaml.safe_load(handle) or {}


def load_configs(config_dir: str | Path | None = None) -> dict[str, Any]:
    root = Path(config_dir) if config_dir else EVAL_ROOT / "configs"
    return {
        "models": load_yaml(root / "models.yaml"),
        "datasets": load_yaml(root / "datasets.yaml"),
        "run": load_yaml(root / "run.yaml"),
    }


def dataset_specs(config_dir: str | Path | None = None) -> dict[str, DatasetSpec]:
    raw = load_configs(config_dir)["datasets"]
    specs: dict[str, DatasetSpec] = {}
    for name, entry in raw.get("datasets", {}).items():
        known = {
            "hf_id", "config", "configs", "config_list", "exclude_configs",
            "exclude_subjects", "split", "revision", "size", "mode", "max_tokens",
            "stratify", "fields", "generator", "file", "regression_only",
        }
        config_list = entry.get("config_list")
        exclude_configs = entry.get("exclude_configs")
        exclude_subjects = entry.get("exclude_subjects")
        specs[name] = DatasetSpec(
            name=name,
            hf_id=entry.get("hf_id"),
            config=entry.get("config"),
            configs=entry.get("configs"),
            config_list=[str(x) for x in config_list] if config_list else None,
            exclude_configs=(
                [str(x) for x in exclude_configs] if exclude_configs else None
            ),
            exclude_subjects=(
                [str(x) for x in exclude_subjects] if exclude_subjects else None
            ),
            split=entry.get("split", "test"),
            revision=entry.get("revision"),
            size=int(entry.get("size", 0)),
            mode=entry.get("mode", "generation"),
            max_tokens=int(entry.get("max_tokens", 512)),
            stratify=entry.get("stratify"),
            fields=dict(entry.get("fields", {})),
            generator=entry.get("generator"),
            file=entry.get("file"),
            regression_only=bool(entry.get("regression_only", False)),
            extra={k: v for k, v in entry.items() if k not in known},
        )
    return specs


# ---------------------------------------------------------------------------
# Normalization


def _field(row: dict[str, Any], fields: dict[str, Any], key: str) -> Any:
    name = fields.get(key)
    if name is None:
        return None
    return row.get(name)


def normalize_item(
    dataset: str,
    row: dict[str, Any],
    index: int,
    config_name: str | None,
    fields: dict[str, Any],
) -> dict[str, Any]:
    """Turn one raw dataset row into the common item shape."""
    item: dict[str, Any] = {
        "id": f"{dataset}:{index}",
        "index": index,
        "dataset": dataset,
        "subject": None,
    }
    subject = _field(row, fields, "subject")
    if subject is None:
        subject = config_name
    item["subject"] = subject

    if dataset == "gsm8k":
        item["question"] = row[fields.get("question", "question")]
        item["gold"] = str(row[fields.get("answer", "answer")])
        return item

    if dataset in ("mmlu", "mmmlu-en"):
        item["question"] = row[fields.get("question", "question")]
        item["choices"] = [str(c) for c in row[fields.get("choices", "choices")]]
        answer = int(row[fields.get("answer", "answer")])
        item["gold_index"] = answer
        item["gold"] = LETTERS[answer]
        return item

    if dataset == "mmmlu-ko":
        item["question"] = row[fields.get("question", "Question")]
        choices_field = fields.get("choices", ["A", "B", "C", "D"])
        item["choices"] = [str(row[c]) for c in choices_field]
        letter = str(row[fields.get("answer", "Answer")]).strip().upper()
        item["gold"] = letter
        item["gold_index"] = LETTERS.index(letter) if letter in LETTERS else -1
        return item

    if dataset == "kmmlu":
        item["question"] = row[fields.get("question", "question")]
        choices_field = fields.get("choices", ["A", "B", "C", "D"])
        item["choices"] = [str(row[c]) for c in choices_field]
        # KMMLU answers are 1-based (1 = A).
        answer = int(row[fields.get("answer", "answer")])
        item["gold_index"] = answer - 1
        item["gold"] = LETTERS[answer - 1]
        return item

    if dataset == "hae-rae":
        item["question"] = row[fields.get("question", "query")]
        options = parse_options(row.get(fields.get("options", "options")))
        item["options"] = options
        item["choices"] = options
        raw_answer = str(row[fields.get("answer", "answer")]).strip()
        letter = raw_answer.strip("() ").upper()
        item["gold"] = letter
        item["gold_index"] = LETTERS.index(letter) if letter in LETTERS else -1
        return item

    if dataset == "ifeval":
        item["prompt"] = row[fields.get("prompt", "prompt")]
        item["instruction_id_list"] = list(
            row[fields.get("instruction_id_list", "instruction_id_list")]
        )
        item["kwargs"] = list(row[fields.get("kwargs", "kwargs")])
        item["key"] = row.get(fields.get("key", "key"), index)
        return item

    if dataset in ("needle", "ruler"):
        item.update(row)
        return item

    if dataset == "legacy":
        item.update(row)
        return item

    raise ValueError(f"unknown dataset: {dataset}")


def load_raw_items(spec: DatasetSpec) -> list[dict[str, Any]]:
    """Load every item of a dataset (before subset selection)."""
    if spec.generator == "needle":
        raise ValueError(
            "needle items are generated with a model tokenizer: "
            "run `python -m lamobench.needle --model <repo>`"
        )
    if spec.generator == "ruler":
        raise ValueError(
            "ruler items are generated with a model tokenizer: "
            "run `python -m lamobench.ruler --model <repo>`"
        )

    if spec.file:
        path = Path(spec.file)
        if not path.is_absolute():
            path = EVAL_ROOT / path
        text = path.read_text(encoding="utf-8")
        if path.suffix == ".jsonl":
            rows = [json.loads(line) for line in text.splitlines() if line.strip()]
        else:
            rows = json.loads(text)
        return [
            normalize_item(spec.name, row, i, None, spec.fields)
            for i, row in enumerate(rows)
        ]

    from datasets import get_dataset_config_names, load_dataset

    rows: list[tuple[dict[str, Any], str | None]] = []
    if spec.configs == "all":
        # Prefer the committed config list: `get_dataset_config_names` talks to
        # the Hub and returns a bogus `['default']` when offline.
        configs = spec.config_list
        if not configs:
            configs = get_dataset_config_names(spec.hf_id, revision=spec.revision)
        excluded = set(spec.exclude_configs or [])
        for config_name in configs:
            if config_name in excluded:
                continue
            split = load_dataset(
                spec.hf_id,
                config_name,
                split=spec.split,
                revision=spec.revision,
            )
            for row in split:
                rows.append((dict(row), config_name))
    else:
        split = load_dataset(
            spec.hf_id,
            spec.config,
            split=spec.split,
            revision=spec.revision,
        )
        for row in split:
            rows.append((dict(row), spec.config))

    items = [
        normalize_item(spec.name, row, i, config_name, spec.fields)
        for i, (row, config_name) in enumerate(rows)
    ]
    if spec.exclude_subjects:
        excluded = set(spec.exclude_subjects)
        # Keep the original row index in the item id, so paired datasets
        # (MMMLU English and Korean) share ids after the same exclusion.
        items = [item for item in items if str(item.get("subject")) not in excluded]
    return items


# ---------------------------------------------------------------------------
# Deterministic subset selection


def _allocate(groups: dict[str, list[int]], size: int) -> dict[str, int]:
    """Largest-remainder allocation, capped by group size."""
    total = sum(len(v) for v in groups.values())
    size = min(size, total)
    quotas: dict[str, int] = {}
    remainders: list[tuple[float, str]] = []
    for key in sorted(groups):
        exact = size * len(groups[key]) / total
        quotas[key] = min(len(groups[key]), int(exact))
        remainders.append((exact - int(exact), key))
    assigned = sum(quotas.values())
    order = sorted(remainders, key=lambda pair: (-pair[0], pair[1]))
    while assigned < size:
        progressed = False
        for _, key in order:
            if assigned >= size:
                break
            if quotas[key] < len(groups[key]):
                quotas[key] += 1
                assigned += 1
                progressed = True
        if not progressed:
            break
    return quotas


def select_subset(
    items: list[dict[str, Any]],
    size: int,
    seed: int = SEED,
    stratify_key: str | None = None,
) -> list[dict[str, Any]]:
    """Deterministic subsample, optionally stratified by `stratify_key`.

    Items are sorted by id first, so the result does not depend on the order
    the upstream loader returned them in.
    """
    ordered = sorted(items, key=lambda item: str(item["id"]))
    if size <= 0 or size >= len(ordered):
        return ordered

    if not stratify_key:
        rng = random.Random(seed)
        chosen = rng.sample(range(len(ordered)), size)
        return [ordered[i] for i in sorted(chosen)]

    groups: dict[str, list[int]] = {}
    for index, item in enumerate(ordered):
        key = str(item.get(stratify_key) or "unknown")
        groups.setdefault(key, []).append(index)

    quotas = _allocate(groups, size)
    chosen_indices: list[int] = []
    for key in sorted(groups):
        quota = quotas[key]
        if quota <= 0:
            continue
        rng = random.Random(seed + zlib.crc32(key.encode("utf-8")))
        chosen_indices.extend(rng.sample(groups[key], quota))
    chosen_indices.sort()
    return [ordered[i] for i in chosen_indices]


def subset_path(name: str, out_dir: str | Path | None = None) -> Path:
    root = Path(out_dir) if out_dir else EVAL_ROOT / "data" / "subsets"
    return root / f"{name}.jsonl"


def write_subset(
    name: str,
    items: list[dict[str, Any]],
    out_dir: str | Path | None = None,
) -> Path:
    path = subset_path(name, out_dir)
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        for item in items:
            handle.write(
                json.dumps(
                    {
                        "id": item["id"],
                        "index": item.get("index"),
                        "subject": item.get("subject"),
                    },
                    ensure_ascii=False,
                )
                + "\n"
            )
    return path


def read_subset(name: str, out_dir: str | Path | None = None) -> list[dict[str, Any]]:
    path = subset_path(name, out_dir)
    if not path.exists():
        return []
    with open(path, encoding="utf-8") as handle:
        return [json.loads(line) for line in handle if line.strip()]


def apply_subset(
    items: list[dict[str, Any]],
    name: str,
    out_dir: str | Path | None = None,
) -> list[dict[str, Any]]:
    """Keep only the items listed in the committed subset file."""
    saved = read_subset(name, out_dir)
    if not saved:
        return items
    by_id = {item["id"]: item for item in items}
    return [by_id[entry["id"]] for entry in saved if entry["id"] in by_id]


def build_subset(
    name: str,
    config_dir: str | Path | None = None,
    out_dir: str | Path | None = None,
    seed: int | None = None,
) -> Path:
    specs = dataset_specs(config_dir)
    spec = specs[name]
    if spec.generator == "needle":
        raise ValueError("needle subsets are written by lamobench.needle")
    if spec.generator == "ruler":
        raise ValueError("ruler subsets are written by lamobench.ruler")
    items = load_raw_items(spec)
    chosen = select_subset(
        items,
        spec.size,
        seed=seed if seed is not None else SEED,
        stratify_key=spec.stratify,
    )
    return write_subset(name, chosen, out_dir)


def main(argv: Iterable[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Build fixed dataset subsets")
    parser.add_argument("--dataset", action="append", help="dataset name")
    parser.add_argument("--all", action="store_true", help="all HF datasets")
    parser.add_argument("--config-dir", default=None)
    parser.add_argument("--out-dir", default=None)
    parser.add_argument("--seed", type=int, default=SEED)
    args = parser.parse_args(list(argv) if argv is not None else None)

    specs = dataset_specs(args.config_dir)
    names = args.dataset or (
        [n for n, s in specs.items() if s.hf_id and not s.generator]
        if args.all
        else []
    )
    if not names:
        parser.error("pass --dataset <name> or --all")
    for name in names:
        path = build_subset(name, args.config_dir, args.out_dir, args.seed)
        count = sum(1 for _ in open(path, encoding="utf-8"))
        print(f"{name}: {count} items -> {path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
