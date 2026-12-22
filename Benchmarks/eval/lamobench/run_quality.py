"""Run quality evaluation: model x quant x dataset -> raw JSONL.

Greedy decoding, no repetition penalty, thinking disabled, official chat
template. Every answer is written to `results/raw/<run_id>.jsonl`; a rerun
skips item IDs that are already present, so an interrupted night run resumes.

CLI:
    python -m lamobench.run_quality --model lfm3-1.7b --quant int4 --dataset gsm8k
    python -m lamobench.run_quality --all
"""

from __future__ import annotations

import argparse
import json
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Iterable

from . import PROTOCOL_VERSION, SCORER_VERSION, SEED
from .datasets import (
    EVAL_ROOT,
    DatasetSpec,
    apply_subset,
    dataset_specs,
    load_configs,
    load_raw_items,
    subset_path,
)
from .manifest import (
    build_manifest,
    find_cached_model_dir,
    offline_mode,
    resolve_model_dir,
    sha256_file,
    sha256_text,
    write_manifest,
)
from .prompts import MC_ANSWER_PREFIX, build_prompt, chat_messages, mc_letters
from .scorers import ensure_ifeval_resources, score

RAW_DIR = EVAL_ROOT / "results" / "raw"


def make_run_id(
    model: str,
    quant: str,
    dataset: str,
    mode: str,
    seed: int,
    *,
    resume: bool = True,
    kv_bits: int | None = None,
) -> str:
    """Stable id so an interrupted run resumes in the same JSONL file."""
    kv_suffix = f"-kv{kv_bits}" if kv_bits else ""
    base = (
        f"{model}-{quant}-{dataset}-{mode}-s{seed}{kv_suffix}-v{PROTOCOL_VERSION}"
    )
    if resume:
        return base
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    return f"{base}-{stamp}"


def _load_existing(path: Path) -> set[str]:
    if not path.exists():
        return set()
    done: set[str] = set()
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            if not line.strip():
                continue
            try:
                done.add(json.loads(line)["item_id"])
            except (json.JSONDecodeError, KeyError):
                continue
    return done


class QualityRunner:
    """Thin wrapper around mlx-lm with greedy generation and log-likelihood."""

    def __init__(
        self,
        repo_id: str,
        revision: str | None,
        *,
        model_dir: str | Path | None = None,
        enable_thinking: bool = False,
        temperature: float = 0.0,
        top_p: float = 1.0,
        top_k: int = 1,
        repetition_penalty: float = 1.0,
        kv_bits: int | None = None,
        kv_group_size: int = 64,
        quantized_kv_start: int = 0,
    ) -> None:
        from mlx_lm import load

        if model_dir:
            self.model, self.tokenizer = load(str(model_dir))
            self.model_dir = Path(model_dir)
        else:
            self.model, self.tokenizer = load(repo_id, revision=revision)
            self.model_dir = None
        self.enable_thinking = enable_thinking
        self.temperature = temperature
        self.top_p = top_p
        self.top_k = top_k
        self.repetition_penalty = repetition_penalty
        self.kv_bits = kv_bits
        self.kv_group_size = kv_group_size
        self.quantized_kv_start = quantized_kv_start

    def apply_chat_template(self, prompt: str) -> str:
        messages = chat_messages(prompt)
        kwargs: dict[str, Any] = {
            "tokenize": False,
            "add_generation_prompt": True,
        }
        if self.enable_thinking is not None:
            kwargs["enable_thinking"] = self.enable_thinking
        try:
            return self.tokenizer.apply_chat_template(messages, **kwargs)
        except TypeError:
            # Some tokenizers do not accept `enable_thinking`.
            kwargs.pop("enable_thinking", None)
            return self.tokenizer.apply_chat_template(messages, **kwargs)

    def generate(self, prompt: str, max_tokens: int) -> dict[str, Any]:
        from mlx_lm import stream_generate
        from mlx_lm.sample_utils import make_logits_processors, make_sampler

        text_prompt = self.apply_chat_template(prompt)
        sampler = make_sampler(
            temp=self.temperature,
            top_p=self.top_p,
            top_k=self.top_k,
        )
        logits_processors = None
        if self.repetition_penalty != 1.0:
            logits_processors = make_logits_processors(
                repetition_penalty=self.repetition_penalty
            )
        kv_kwargs: dict[str, Any] = {}
        if self.kv_bits is not None:
            kv_kwargs = {
                "kv_bits": self.kv_bits,
                "kv_group_size": self.kv_group_size,
                "quantized_kv_start": self.quantized_kv_start,
            }
        started = time.perf_counter()
        chunks: list[str] = []
        gen_tokens = 0
        finish_reason = None
        try:
            for response in stream_generate(
                self.model,
                self.tokenizer,
                prompt=text_prompt,
                max_tokens=max_tokens,
                sampler=sampler,
                logits_processors=logits_processors,
                **kv_kwargs,
            ):
                chunks.append(response.text)
                gen_tokens = response.generation_tokens
                finish_reason = response.finish_reason
        except NotImplementedError as error:
            # LFM3 uses RotatingKVCache, whose quantization is not implemented
            # in the pinned mlx-lm. Fail before writing a partial record.
            raise RuntimeError(
                "KV cache quantization is not supported for this model: "
                f"{error}"
            ) from error
        seconds = time.perf_counter() - started
        output = "".join(chunks)
        truncated = finish_reason == "length" or gen_tokens >= max_tokens
        return {
            "output": output,
            "gen_tokens": gen_tokens,
            "seconds": seconds,
            "truncated": truncated,
            "finish_reason": finish_reason,
        }

    def letter_loglikelihoods(self, prompt: str, letters: str) -> list[float]:
        """Log-probability of each answer letter as the first answer token.

        The prompt asks for a single letter, so the letter is what gets scored,
        as lm-evaluation-harness does for MMLU. The assistant turn is
        prefilled with `MC_ANSWER_PREFIX` so the next token is the letter. Scoring the full choice text
        instead favors short choices and makes languages with different
        token lengths (MMLU vs KMMLU) incomparable.
        """
        import mlx.core as mx
        import numpy as np

        text_prompt = self.apply_chat_template(prompt) + MC_ANSWER_PREFIX
        prompt_ids = self.tokenizer.encode(text_prompt, add_special_tokens=False)
        logits = self.model(mx.array(prompt_ids)[None, :])
        last = logits[0, -1, :].astype(mx.float32)
        log_probs = last - mx.logsumexp(last, keepdims=True)
        mx.eval(log_probs)
        token_ids = [letter_token_ids(self.tokenizer, letter) for letter in letters]
        return letter_scores(np.array(log_probs), token_ids)


def letter_token_ids(tokenizer: Any, letter: str) -> list[int]:
    """Single-token spellings of `letter` an answer can start with (`A`, ` A`)."""
    ids: list[int] = []
    for text in (letter, " " + letter):
        encoded = tokenizer.encode(text, add_special_tokens=False)
        if len(encoded) == 1 and encoded[0] not in ids:
            ids.append(int(encoded[0]))
    if not ids:
        raise ValueError(f"letter {letter!r} is not a single token")
    return ids


def letter_mass(scores: list[float]) -> float:
    """Total probability of the answer letters, in [0, 1]."""
    import math

    return float(sum(math.exp(score) for score in scores))


def letter_scores(log_probs: Any, token_ids: list[list[int]]) -> list[float]:
    """log P(letter): log-sum-exp over the letter's spellings.

    The spellings are different tokens at the same position, so their
    probabilities add up. Letters must not share a token.
    """
    import numpy as np

    seen: set[int] = set()
    for ids in token_ids:
        if seen.intersection(ids):
            raise ValueError("two letters share a token")
        seen.update(ids)
    row = np.asarray(log_probs, dtype=np.float64)
    return [float(np.logaddexp.reduce(row[ids])) for ids in token_ids]


def _gold_fields(spec: DatasetSpec, item: dict[str, Any]) -> dict[str, Any]:
    if spec.name == "gsm8k":
        return {"gold": item["gold"]}
    if spec.name in ("mmlu", "kmmlu", "mmmlu-en", "mmmlu-ko", "hae-rae"):
        return {"gold": item["gold"], "gold_index": item["gold_index"]}
    if spec.name == "ruler":
        return {
            "gold": " | ".join(item["answers"]),
            "answers": item["answers"],
            "ruler_task": item["task"],
            "target_tokens": item.get("target_tokens"),
            "sample": item.get("sample"),
        }
    if spec.name == "needle":
        return {
            "gold": item["code"],
            "target_tokens": item.get("target_tokens"),
            "depth_pct": item.get("depth_pct"),
            "language": item.get("language"),
        }
    if spec.name == "ifeval":
        return {
            "gold": None,
            "instruction_id_list": item["instruction_id_list"],
            "kwargs": item["kwargs"],
        }
    if spec.name == "legacy":
        return {"gold": item["check"]}
    return {"gold": None}


def run_one(
    runner: QualityRunner,
    spec: DatasetSpec,
    item: dict[str, Any],
    *,
    run_id: str,
    model: str,
    quant: str,
    mode: str,
    max_tokens: int,
    kv_bits: int | None = None,
) -> dict[str, Any]:
    prompt = build_prompt(spec.name, item, mode)
    record: dict[str, Any] = {
        "run_id": run_id,
        "protocol_version": PROTOCOL_VERSION,
        "scorer_version": SCORER_VERSION,
        "model": model,
        "quant": quant,
        "kv_bits": kv_bits,
        "dataset": spec.name,
        "item_id": item["id"],
        "subject": item.get("subject"),
        "mode": mode,
        "prompt_hash": sha256_text(prompt),
        "max_tokens": max_tokens,
    }
    record.update(_gold_fields(spec, item))

    if mode == "loglikelihood":
        letters = mc_letters(spec.name, item)
        started = time.perf_counter()
        scores = runner.letter_loglikelihoods(prompt, letters)
        record.update(
            {
                "output": "",
                "mc_scoring": "letter",
                "mc_answer_prefix": MC_ANSWER_PREFIX,
                # Total probability of all letters. Low mass means the model
                # wanted to write something else and the pick is unreliable.
                "letter_mass": letter_mass(scores),
                "choice_scores": scores,
                "gen_tokens": 0,
                "seconds": time.perf_counter() - started,
                "truncated": False,
            }
        )
        scored = score(
            spec.name,
            "",
            {**item, "choice_scores": scores},
            mode="loglikelihood",
        )
    else:
        generated = runner.generate(prompt, max_tokens)
        record.update(
            {
                "output": generated["output"],
                "gen_tokens": generated["gen_tokens"],
                "seconds": generated["seconds"],
                "truncated": generated["truncated"],
                "finish_reason": generated["finish_reason"],
            }
        )
        scored = score(spec.name, generated["output"], item, mode="generation")

    record.update(
        {
            "status": scored["status"],
            "extracted": scored["extracted"],
            "reason": scored["reason"],
        }
    )
    return record


def run_dataset(
    *,
    model: str,
    quant: str,
    dataset: str,
    config_dir: str | Path | None = None,
    out_dir: str | Path | None = None,
    subset_dir: str | Path | None = None,
    mode: str | None = None,
    limit: int | None = None,
    max_tokens: int | None = None,
    seed: int = SEED,
    resume: bool = True,
    model_dir: str | Path | None = None,
    kv_bits: int | None = None,
    kv_group_size: int = 64,
    quantized_kv_start: int = 0,
    allow_revision_mismatch: bool = False,
    runner: QualityRunner | None = None,
) -> Path:
    configs = load_configs(config_dir)
    model_cfg = configs["models"]["models"][model]
    quant_cfg = model_cfg["quants"][quant]
    spec = dataset_specs(config_dir)[dataset]
    run_cfg = configs["run"]

    effective_mode = mode or spec.mode
    effective_max_tokens = max_tokens or spec.max_tokens or run_cfg.get("max_tokens", 512)

    if spec.generator in ("needle", "ruler"):
        generated_path = subset_path(dataset, subset_dir)
        if not generated_path.exists():
            raise FileNotFoundError(
                f"{dataset} subset is missing: run `python -m lamobench.{dataset} "
                f"--model <repo> --out data/subsets/{dataset}.jsonl` first"
            )
        items = [
            json.loads(line)
            for line in generated_path.read_text(encoding="utf-8").splitlines()
            if line.strip()
        ]
    else:
        items = load_raw_items(spec)
        items = apply_subset(items, dataset, subset_dir)
    if limit is not None:
        items = items[:limit]

    raw_dir = Path(out_dir) if out_dir else RAW_DIR
    raw_dir.mkdir(parents=True, exist_ok=True)
    run_id = make_run_id(
        model,
        quant,
        dataset,
        effective_mode,
        seed,
        resume=resume,
        kv_bits=kv_bits,
    )
    raw_path = raw_dir / f"{run_id}.jsonl"

    done = _load_existing(raw_path) if resume else set()
    pending = [item for item in items if item["id"] not in done]
    print(
        f"[{model}/{quant}/{dataset}/{effective_mode}] "
        f"{len(items)} items, {len(done)} done, {len(pending)} pending"
    )
    if not pending:
        return raw_path

    if spec.name == "ifeval":
        ensure_ifeval_resources()

    pinned_revision = quant_cfg.get("revision")
    resolved_model_dir = resolve_model_dir(
        quant_cfg["repo_id"],
        pinned_revision,
        model_dir,
        allow_revision_mismatch=allow_revision_mismatch,
    )

    if runner is None:
        if resolved_model_dir is None and offline_mode():
            raise RuntimeError(
                f"pinned snapshot {pinned_revision} for {quant_cfg['repo_id']} "
                "is not in the local cache and HF_HUB_OFFLINE is set; "
                "download it or pass --model-dir"
            )
        runner = QualityRunner(
            quant_cfg["repo_id"],
            pinned_revision,
            model_dir=resolved_model_dir,
            enable_thinking=bool(
                model_cfg.get("enable_thinking", run_cfg.get("enable_thinking", False))
            ),
            temperature=float(run_cfg.get("temperature", 0.0)),
            top_p=float(run_cfg.get("top_p", 1.0)),
            top_k=int(run_cfg.get("top_k", 1)),
            repetition_penalty=float(run_cfg.get("repetition_penalty", 1.0)),
            kv_bits=kv_bits,
            kv_group_size=kv_group_size,
            quantized_kv_start=quantized_kv_start,
        )
        if resolved_model_dir is None:
            resolved_model_dir = find_cached_model_dir(
                quant_cfg["repo_id"], pinned_revision
            )
            resolve_model_dir(
                quant_cfg["repo_id"],
                pinned_revision,
                resolved_model_dir,
                allow_revision_mismatch=allow_revision_mismatch,
            )

    subset_file = subset_path(dataset, subset_dir)
    manifest = build_manifest(
        model=model,
        quant=quant,
        repo_id=quant_cfg["repo_id"],
        revision=quant_cfg.get("revision", ""),
        model_dir=resolved_model_dir,
        generation_config={
            "temperature": float(run_cfg.get("temperature", 0.0)),
            "top_p": float(run_cfg.get("top_p", 1.0)),
            "top_k": int(run_cfg.get("top_k", 1)),
            "repetition_penalty": float(run_cfg.get("repetition_penalty", 1.0)),
            "enable_thinking": bool(
                model_cfg.get(
                    "enable_thinking", run_cfg.get("enable_thinking", False)
                )
            ),
            "max_tokens": effective_max_tokens,
            "mode": effective_mode,
            "kv_bits": kv_bits,
            "quantized_kv_start": quantized_kv_start if kv_bits else None,
        },
        seed=seed,
        dataset=dataset,
        subset_sha256=sha256_file(subset_file) if subset_file.exists() else None,
        repo_root=EVAL_ROOT.parent.parent,
        extra={"run_id": run_id},
    )
    # Keep the manifest next to its JSONL so custom --out-dir runs are
    # self-contained and default trial manifests no longer pile up elsewhere.
    write_manifest(raw_dir / f"{run_id}.json", manifest)

    with open(raw_path, "a", encoding="utf-8") as handle:
        for index, item in enumerate(pending, start=1):
            record = run_one(
                runner,
                spec,
                item,
                run_id=run_id,
                model=model,
                quant=quant,
                mode=effective_mode,
                max_tokens=effective_max_tokens,
                kv_bits=kv_bits,
            )
            handle.write(json.dumps(record, ensure_ascii=False) + "\n")
            handle.flush()
            print(
                f"  {index}/{len(pending)} {item['id']} "
                f"{record['status']} ({record['seconds']:.2f}s)"
            )
            _release_mlx_cache()
    return raw_path


def _release_mlx_cache() -> None:
    """Drop unused Metal buffers between items.

    A long benchmark run on a machine with other apps open can otherwise
    accumulate MLX cache memory until macOS kills the process (SIGKILL).
    """
    import gc

    gc.collect()
    try:
        import mlx.core as mx

        mx.clear_cache()
    except Exception:
        pass


def run_all(
    *,
    config_dir: str | Path | None = None,
    out_dir: str | Path | None = None,
    subset_dir: str | Path | None = None,
    limit: int | None = None,
    seed: int = SEED,
    resume: bool = True,
    kv_bits: int | None = None,
    kv_group_size: int = 64,
    quantized_kv_start: int = 0,
    allow_revision_mismatch: bool = False,
) -> list[Path]:
    configs = load_configs(config_dir)
    run_cfg = configs["run"]
    models_cfg = configs["models"]["models"]
    paths: list[Path] = []
    for model in run_cfg.get("models", []):
        available = models_cfg.get(model, {}).get("quants", {})
        for quant in run_cfg.get("quants", []):
            if quant not in available:
                continue
            for dataset in run_cfg.get("datasets", []):
                paths.append(
                    run_dataset(
                        model=model,
                        quant=quant,
                        dataset=dataset,
                        config_dir=config_dir,
                        out_dir=out_dir,
                        subset_dir=subset_dir,
                        limit=limit,
                        seed=seed,
                        resume=resume,
                        kv_bits=kv_bits,
                        kv_group_size=kv_group_size,
                        quantized_kv_start=quantized_kv_start,
                        allow_revision_mismatch=allow_revision_mismatch,
                    )
                )
    return paths


def main(argv: Iterable[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Run quality benchmark")
    parser.add_argument("--model", default="lfm3-1.7b")
    parser.add_argument("--quant", default="int4")
    parser.add_argument("--dataset", default="gsm8k")
    parser.add_argument("--all", action="store_true", help="run the full matrix")
    parser.add_argument("--mode", choices=["generation", "loglikelihood"], default=None)
    parser.add_argument("--limit", type=int, default=None)
    parser.add_argument("--max-tokens", type=int, default=None)
    parser.add_argument("--seed", type=int, default=SEED)
    parser.add_argument("--config-dir", default=None)
    parser.add_argument("--out-dir", default=None)
    parser.add_argument("--subset-dir", default=None)
    parser.add_argument(
        "--model-dir",
        default=None,
        help="local checkpoint directory (offline run, skips HF download)",
    )
    parser.add_argument("--no-resume", action="store_true")
    parser.add_argument(
        "--kv-bits",
        type=int,
        default=None,
        help="quantize the KV cache to this many bits (e.g. 8 or 4)",
    )
    parser.add_argument("--kv-group-size", type=int, default=64)
    parser.add_argument("--quantized-kv-start", type=int, default=0)
    parser.add_argument(
        "--allow-revision-mismatch",
        action="store_true",
        help="allow a cached snapshot that differs from the pinned revision",
    )
    args = parser.parse_args(list(argv) if argv is not None else None)

    if args.all:
        run_all(
            config_dir=args.config_dir,
            out_dir=args.out_dir,
            subset_dir=args.subset_dir,
            limit=args.limit,
            seed=args.seed,
            resume=not args.no_resume,
            kv_bits=args.kv_bits,
            kv_group_size=args.kv_group_size,
            quantized_kv_start=args.quantized_kv_start,
            allow_revision_mismatch=args.allow_revision_mismatch,
        )
    else:
        run_dataset(
            model=args.model,
            quant=args.quant,
            dataset=args.dataset,
            config_dir=args.config_dir,
            out_dir=args.out_dir,
            subset_dir=args.subset_dir,
            mode=args.mode,
            limit=args.limit,
            max_tokens=args.max_tokens,
            seed=args.seed,
            resume=not args.no_resume,
            model_dir=args.model_dir,
            kv_bits=args.kv_bits,
            kv_group_size=args.kv_group_size,
            quantized_kv_start=args.quantized_kv_start,
            allow_revision_mismatch=args.allow_revision_mismatch,
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
