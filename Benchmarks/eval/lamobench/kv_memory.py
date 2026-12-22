"""Measure MLX memory for fp16 versus quantized KV cache (RQ4).

For each model and prompt length, prefill a fixed token sequence and decode
two tokens with `mlx-lm` `generate_step`, once with an fp16 cache and once with
a quantized cache (`kv_bits` 8 and 4, group size 64, quantization from token
0). Reports MLX peak and active memory in bytes.

The same prompt token IDs are used for every setting; they are cut from the
local English Wikipedia filler by the model's own tokenizer.

CLI:
    python -m lamobench.kv_memory --out results/tables/kv_memory.csv
"""

from __future__ import annotations

import argparse
import gc
import time
from pathlib import Path
from typing import Any, Iterable

from .datasets import EVAL_ROOT, load_configs
from .manifest import resolve_model_dir

DEFAULT_MODELS = (("qwen3.5-2b", "int4"), ("qwen3.5-4b", "int4"))
DEFAULT_LENGTHS = (4096, 8192, 16384)
DEFAULT_KV_BITS = (None, 8, 4)


def build_prompt_ids(tokenizer: Any, length: int, filler_path: Path) -> list[int]:
    import json

    ids: list[int] = []
    with open(filler_path, encoding="utf-8") as handle:
        paragraphs = [json.loads(line)["text"] for line in handle if line.strip()]
    index = 0
    while len(ids) < length:
        paragraph = paragraphs[index % len(paragraphs)]
        index += 1
        ids.extend(tokenizer.encode("\n\n" + paragraph, add_special_tokens=False))
    return ids[:length]


def measure_once(
    model: Any,
    token_ids: list[int],
    *,
    kv_bits: int | None,
    kv_group_size: int = 64,
    quantized_kv_start: int = 0,
    decode_tokens: int = 2,
) -> dict[str, Any]:
    import mlx.core as mx
    from mlx_lm.generate import generate_step
    from mlx_lm.sample_utils import make_sampler

    prompt = mx.array(token_ids)
    gc.collect()
    mx.clear_cache()
    mx.reset_peak_memory()
    started = time.perf_counter()
    generator = generate_step(
        prompt,
        model,
        max_tokens=decode_tokens,
        sampler=make_sampler(temp=0.0, top_p=1.0, top_k=1),
        kv_bits=kv_bits,
        kv_group_size=kv_group_size,
        quantized_kv_start=quantized_kv_start,
    )
    next(generator)
    peak = int(mx.get_peak_memory())
    active = int(mx.get_active_memory())
    seconds = time.perf_counter() - started
    generator.close()
    del generator, prompt
    gc.collect()
    mx.clear_cache()
    return {
        "peak_bytes": peak,
        "active_bytes": active,
        "peak_mb": round(peak / 1e6, 1),
        "active_mb": round(active / 1e6, 1),
        "seconds": round(seconds, 3),
    }


def run(
    *,
    models: Iterable[tuple[str, str]] = DEFAULT_MODELS,
    lengths: Iterable[int] = DEFAULT_LENGTHS,
    kv_bits_values: Iterable[int | None] = DEFAULT_KV_BITS,
    reps: int = 2,
    config_dir: str | Path | None = None,
    out: str | Path | None = None,
    filler_path: str | Path | None = None,
) -> list[dict[str, Any]]:
    from mlx_lm import load

    configs = load_configs(config_dir)
    filler = Path(filler_path) if filler_path else EVAL_ROOT / "data" / "needle_filler" / "en.jsonl"
    rows: list[dict[str, Any]] = []
    for model_name, quant in models:
        cfg = configs["models"]["models"][model_name]["quants"][quant]
        model_dir = resolve_model_dir(cfg["repo_id"], cfg.get("revision"))
        if model_dir is None:
            raise RuntimeError(
                f"pinned snapshot for {cfg['repo_id']} is not in the local cache"
            )
        model, tokenizer = load(str(model_dir))
        try:
            for length in lengths:
                token_ids = build_prompt_ids(tokenizer, length, filler)
                for kv_bits in kv_bits_values:
                    # One warmup for the same length and cache type.
                    measure_once(model, token_ids, kv_bits=kv_bits)
                    for rep in range(reps):
                        result = measure_once(model, token_ids, kv_bits=kv_bits)
                        rows.append(
                            {
                                "model": model_name,
                                "quant": quant,
                                "prompt_tokens": length,
                                "kv_bits": kv_bits if kv_bits is not None else 16,
                                "kv_group_size": 64 if kv_bits is not None else None,
                                "rep": rep,
                                **result,
                            }
                        )
                        print(
                            f"{model_name}/{quant} len={length} kv={kv_bits} "
                            f"peak={result['peak_mb']} MB active={result['active_mb']} MB "
                            f"({result['seconds']:.2f}s)",
                            flush=True,
                        )
        finally:
            del model, tokenizer
            import mlx.core as mx

            gc.collect()
            mx.clear_cache()
    if out:
        import pandas as pd

        target = Path(out)
        target.parent.mkdir(parents=True, exist_ok=True)
        pd.DataFrame(rows).to_csv(target, index=False)
        print(f"wrote {len(rows)} rows -> {target}")
    return rows


def main(argv: Iterable[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Measure KV-cache memory by precision")
    parser.add_argument("--out", default=str(EVAL_ROOT / "results" / "tables" / "kv_memory.csv"))
    parser.add_argument("--reps", type=int, default=2)
    parser.add_argument("--lengths", type=int, nargs="+", default=list(DEFAULT_LENGTHS))
    parser.add_argument("--kv-bits", type=int, nargs="+", default=[16, 8, 4])
    parser.add_argument("--model", action="append", default=None,
                        help="model:quant, repeatable (default: qwen3.5-2b:int4 and qwen3.5-4b:int4)")
    args = parser.parse_args(list(argv) if argv is not None else None)

    models = DEFAULT_MODELS
    if args.model:
        models = []
        for entry in args.model:
            name, quant = entry.split(":", 1)
            models.append((name, quant))
    kv_values: list[int | None] = [None if bits == 16 else bits for bits in args.kv_bits]
    run(
        models=models,
        lengths=args.lengths,
        kv_bits_values=kv_values,
        reps=args.reps,
        out=args.out,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
