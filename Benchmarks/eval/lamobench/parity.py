"""Python <-> Swift parity check.

The Swift app writes one JSONL line per prompt with `item_id`, `output` and
`token_ids` (see `--parity-check <file>` in LamoMLX). This module runs the same
prompts through mlx-lm with the same chat template, greedy decoding and
`enable_thinking=False`, then compares:

- the first 32 generated token IDs;
- the answer text (after whitespace normalization);
- the scorer status.

CLI:
    python -m lamobench.parity --swift results/parity/swift.jsonl \
        --model lfm3-1.7b --quant int4 --out results/parity/python.jsonl
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
from typing import Any, Iterable

from . import SEED
from .datasets import dataset_specs, load_configs
from .manifest import resolve_model_dir
from .prompts import build_prompt
from .run_quality import QualityRunner
from .scorers import score


def load_jsonl(path: str | Path) -> list[dict[str, Any]]:
    with open(path, encoding="utf-8") as handle:
        return [json.loads(line) for line in handle if line.strip()]


def eos_token_ids(
    tokenizer: Any, model_dir: str | Path | None = None
) -> set[int]:
    """Full stop-token list from generation_config.json and the tokenizer.

    `eos_token_id` in `generation_config.json` may be an int or a list. The
    tokenizer EOS and `<|im_end|>` (LFM3's end-of-turn token) are added too so
    Python and Swift stop on the same tokens before appending one to the row.
    """
    ids: set[int] = set()
    if model_dir:
        config_path = Path(model_dir) / "generation_config.json"
        if config_path.exists():
            try:
                payload = json.loads(config_path.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError):
                payload = {}
            raw = payload.get("eos_token_id")
            if isinstance(raw, int):
                ids.add(raw)
            elif isinstance(raw, (list, tuple)):
                ids.update(int(x) for x in raw if isinstance(x, int))
    tokenizer_eos = getattr(tokenizer, "eos_token_id", None)
    if isinstance(tokenizer_eos, int):
        ids.add(tokenizer_eos)
    elif isinstance(tokenizer_eos, (list, tuple)):
        ids.update(int(x) for x in tokenizer_eos if isinstance(x, int))
    convert = getattr(tokenizer, "convert_tokens_to_ids", None)
    if callable(convert):
        try:
            im_end = convert("<|im_end|>")
        except Exception:
            im_end = None
        if isinstance(im_end, int) and im_end >= 0:
            unk = getattr(tokenizer, "unk_token_id", None)
            if im_end != unk:
                ids.add(im_end)
    return ids


def run_python_side(
    items: list[dict[str, Any]],
    runner: QualityRunner,
    max_tokens: int,
    stop_token_ids: set[int] | None = None,
) -> list[dict[str, Any]]:
    """Generate with mlx-lm and return token IDs plus text."""
    from mlx_lm import stream_generate
    from mlx_lm.sample_utils import make_sampler

    sampler = make_sampler(temp=0.0, top_p=1.0, top_k=1)
    stops = (
        stop_token_ids
        if stop_token_ids is not None
        else eos_token_ids(runner.tokenizer, runner.model_dir)
    )
    results: list[dict[str, Any]] = []
    for item in items:
        prompt = item["prompt"]
        text_prompt = runner.apply_chat_template(prompt)
        prompt_tokens = len(
            runner.tokenizer.encode(text_prompt, add_special_tokens=False)
        )
        chunks: list[str] = []
        token_ids: list[int] = []
        for response in stream_generate(
            runner.model,
            runner.tokenizer,
            prompt=text_prompt,
            max_tokens=max_tokens,
            sampler=sampler,
        ):
            token = int(response.token)
            # The Swift side stops before appending any stop token; match it so
            # the first-32-token comparison is about content, not the terminator.
            if token in stops:
                break
            chunks.append(response.text)
            token_ids.append(token)
        results.append(
            {
                "item_id": item["item_id"],
                "prompt_tokens": prompt_tokens,
                "output": "".join(chunks),
                "token_ids": token_ids,
            }
        )
    return results


def compare(
    swift_rows: list[dict[str, Any]],
    python_rows: list[dict[str, Any]],
    *,
    dataset: str | None = None,
    items_by_id: dict[str, dict[str, Any]] | None = None,
) -> dict[str, Any]:
    python_by_id = {row["item_id"]: row for row in python_rows}
    total = 0
    prompt_tokens_match = 0
    first32_match = 0
    full_token_match = 0
    text_match = 0
    status_match = 0
    mismatches: list[dict[str, Any]] = []
    for swift in swift_rows:
        item_id = swift["item_id"]
        python = python_by_id.get(item_id)
        if python is None:
            continue
        total += 1
        swift_all = list(swift.get("token_ids", []))
        python_all = list(python.get("token_ids", []))
        prompt_ok = swift.get("prompt_tokens") == python.get("prompt_tokens")
        swift_tokens = swift_all[:32]
        python_tokens = python_all[:32]
        tokens_ok = swift_tokens == python_tokens
        full_tokens_ok = swift_all == python_all
        first_divergence = next(
            (
                i
                for i, (a, b) in enumerate(zip(swift_all, python_all))
                if a != b
            ),
            None,
        )
        text_ok = " ".join(swift.get("output", "").split()) == " ".join(
            python.get("output", "").split()
        )
        status_ok = True
        if items_by_id and item_id in items_by_id:
            # A mixed parity file can hold GSM8K and MMLU prompts; the item_id
            # prefix is the dataset name unless --dataset overrides it.
            item_dataset = dataset or item_id.split(":", 1)[0]
            try:
                swift_status = score(
                    item_dataset, swift.get("output", ""), items_by_id[item_id]
                )
                python_status = score(
                    item_dataset, python.get("output", ""), items_by_id[item_id]
                )
            except ValueError:
                status_ok = True
            else:
                status_ok = swift_status["status"] == python_status["status"]
        prompt_tokens_match += int(prompt_ok)
        first32_match += int(tokens_ok)
        full_token_match += int(full_tokens_ok)
        text_match += int(text_ok)
        status_match += int(status_ok)
        if not (
            prompt_ok
            and tokens_ok
            and full_tokens_ok
            and text_ok
            and status_ok
        ):
            mismatches.append(
                {
                    "item_id": item_id,
                    "prompt_tokens_ok": prompt_ok,
                    "tokens_ok": tokens_ok,
                    "full_tokens_ok": full_tokens_ok,
                    "first_divergence": first_divergence,
                    "text_ok": text_ok,
                    "status_ok": status_ok,
                    "swift_head": swift_tokens[:8],
                    "python_head": python_tokens[:8],
                    "swift_len": len(swift_all),
                    "python_len": len(python_all),
                    "swift_output": swift.get("output", "")[:200],
                    "python_output": python.get("output", "")[:200],
                }
            )
    return {
        "n": total,
        "prompt_tokens_match": prompt_tokens_match,
        "first32_match": first32_match,
        "full_token_match": full_token_match,
        "text_match": text_match,
        "status_match": status_match,
        "prompt_tokens_match_rate": prompt_tokens_match / total if total else 0.0,
        "first32_match_rate": first32_match / total if total else 0.0,
        "full_token_match_rate": full_token_match / total if total else 0.0,
        "text_match_rate": text_match / total if total else 0.0,
        "status_match_rate": status_match / total if total else 0.0,
        "mismatches": mismatches,
    }


def main(argv: Iterable[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Python <-> Swift parity check")
    parser.add_argument("--swift", required=True, help="JSONL written by the app")
    parser.add_argument(
        "--prompts",
        default=None,
        help="optional JSONL with item_id/prompt when the Swift rows omit prompt",
    )
    parser.add_argument("--model", default="lfm3-1.7b")
    parser.add_argument("--quant", default="int4")
    parser.add_argument("--dataset", default=None)
    parser.add_argument("--max-tokens", type=int, default=512)
    parser.add_argument("--model-dir", default=None)
    parser.add_argument("--allow-revision-mismatch", action="store_true")
    parser.add_argument("--config-dir", default=None)
    parser.add_argument("--out", default=None)
    parser.add_argument("--report", default=None)
    args = parser.parse_args(list(argv) if argv is not None else None)

    configs = load_configs(args.config_dir)
    model_cfg = configs["models"]["models"][args.model]
    quant_cfg = model_cfg["quants"][args.quant]
    pinned_revision = quant_cfg.get("revision")
    resolved_model_dir = resolve_model_dir(
        quant_cfg["repo_id"],
        pinned_revision,
        args.model_dir,
        allow_revision_mismatch=args.allow_revision_mismatch,
    )
    runner = QualityRunner(
        quant_cfg["repo_id"],
        pinned_revision,
        model_dir=resolved_model_dir,
        enable_thinking=False,
        temperature=0.0,
        top_p=1.0,
        top_k=1,
        repetition_penalty=1.0,
    )
    if resolved_model_dir is None:
        resolved_model_dir = resolve_model_dir(
            quant_cfg["repo_id"],
            pinned_revision,
            None,
            allow_revision_mismatch=args.allow_revision_mismatch,
        )
        runner.model_dir = resolved_model_dir
    swift_rows = load_jsonl(args.swift)
    if args.prompts:
        prompts = {row["item_id"]: row["prompt"] for row in load_jsonl(args.prompts)}
        for row in swift_rows:
            row.setdefault("prompt", prompts.get(row["item_id"], ""))
    python_rows = run_python_side(swift_rows, runner, args.max_tokens)
    if args.out:
        out = Path(args.out)
        out.parent.mkdir(parents=True, exist_ok=True)
        with open(out, "w", encoding="utf-8") as handle:
            for row in python_rows:
                handle.write(json.dumps(row, ensure_ascii=False) + "\n")

    items_by_id: dict[str, dict[str, Any]] = {}
    specs = dataset_specs(args.config_dir)
    if args.dataset:
        names = [args.dataset]
    else:
        names = sorted(
            {
                row["item_id"].split(":", 1)[0]
                for row in swift_rows
                if row["item_id"].split(":", 1)[0] in specs
            }
        )
    from .datasets import load_raw_items, subset_path

    for name in names:
        spec = specs[name]
        if spec.generator == "needle":
            path = subset_path("needle")
            if not path.exists():
                continue
            items = [
                json.loads(line)
                for line in path.read_text(encoding="utf-8").splitlines()
                if line.strip()
            ]
        else:
            items = load_raw_items(spec)
        for item in items:
            items_by_id[item["id"]] = item
    report = compare(
        swift_rows,
        python_rows,
        dataset=args.dataset,
        items_by_id=items_by_id,
    )
    if args.report:
        Path(args.report).write_text(
            json.dumps(report, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )
    print(json.dumps({k: v for k, v in report.items() if k != "mismatches"}, indent=2))
    print(f"mismatches: {len(report['mismatches'])}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
