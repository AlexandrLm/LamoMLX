import pandas as pd

from lamobench.plots import normalize_perf, plot_pareto
from lamobench.stats import build_deltas


def test_build_deltas_pairs_same_items_against_bf16():
    records = [
        {"model": "lfm3-1.7b", "quant": "bf16", "dataset": "gsm8k", "mode": "generation", "item_id": "a", "status": "correct"},
        {"model": "lfm3-1.7b", "quant": "bf16", "dataset": "gsm8k", "mode": "generation", "item_id": "b", "status": "correct"},
        {"model": "lfm3-1.7b", "quant": "int4", "dataset": "gsm8k", "mode": "generation", "item_id": "a", "status": "correct"},
        {"model": "lfm3-1.7b", "quant": "int4", "dataset": "gsm8k", "mode": "generation", "item_id": "b", "status": "wrong"},
        {"model": "lfm3-1.7b", "quant": "int8", "dataset": "gsm8k", "mode": "generation", "item_id": "a", "status": "correct"},
    ]
    rows = build_deltas(records)
    by_quant = {row["quant"]: row for row in rows}
    assert set(by_quant) == {"int4", "int8"}
    assert by_quant["int4"]["n_paired"] == 2
    assert by_quant["int4"]["delta_pp"] == -50.0
    assert by_quant["int4"]["b"] == 1
    assert by_quant["int8"]["n_paired"] == 1


def test_normalize_perf_maps_swift_labels():
    frame = pd.DataFrame(
        [{"model": "LiquidAI/LFM3-1.7B-MLX-4bit", "quant": "4-bit"}]
    )
    result = normalize_perf(frame)
    assert result.loc[0, "model"] == "lfm3-1.7b"
    assert result.loc[0, "quant"] == "int4"


def test_plot_pareto_writes_file(tmp_path):
    summary = pd.DataFrame(
        [
            {"model": "lfm3-1.7b", "quant": "bf16", "dataset": "gsm8k", "accuracy": 0.8},
            {"model": "lfm3-1.7b", "quant": "int4", "dataset": "gsm8k", "accuracy": 0.7},
        ]
    )
    perf = pd.DataFrame(
        [
            {
                "model": model,
                "quant": quant,
                "warmup": False,
                "prefill_tokens": 1024,
                "decode_tokens": 256,
                "decode_s": 1.0,
                "energy_decode_j": 5.0,
                "mlx_peak_bytes": 2_000_000_000,
            }
            for model, quant in (
                ("LiquidAI/LFM3-1.7B-MLX-bf16", "BF16"),
                ("LiquidAI/LFM3-1.7B-MLX-4bit", "4-bit"),
            )
        ]
    )
    out = plot_pareto(summary, perf, tmp_path / "pareto.png", prefill_tokens=1024)
    assert out.exists() and out.stat().st_size > 0
