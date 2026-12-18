from lamobench.stats import (
    accuracy,
    bootstrap_ci,
    compare_to_baseline,
    mcnemar,
    summarize_records,
    summarize_records_all,
)


def test_bootstrap_ci_contains_known_accuracy():
    correct = [True] * 80 + [False] * 20
    low, high = bootstrap_ci(correct, n_boot=2000, seed=2027)
    assert low < 0.8 < high
    assert 0.7 < low < 0.78
    assert 0.82 < high < 0.9


def test_bootstrap_ci_is_deterministic():
    correct = [True, False, True, True, False, True]
    assert bootstrap_ci(correct, n_boot=500, seed=7) == bootstrap_ci(
        correct, n_boot=500, seed=7
    )


def test_bootstrap_ci_empty():
    assert bootstrap_ci([]) == (0.0, 0.0)


def test_mcnemar_detects_drop():
    baseline = [True] * 100
    candidate = [False] * 5 + [True] * 95
    result = mcnemar(baseline, candidate)
    assert result["b"] == 5
    assert result["c"] == 0
    assert result["p_value"] < 0.1


def test_mcnemar_identical_is_one():
    baseline = [True, False, True, False]
    result = mcnemar(baseline, baseline)
    assert result["b"] == 0
    assert result["c"] == 0
    assert result["p_value"] == 1.0


def test_summarize_records_rates():
    records = [
        {"status": "correct", "truncated": False},
        {"status": "wrong", "truncated": True},
        {"status": "format_error", "truncated": False},
        {"status": "correct", "truncated": False},
    ]
    summary = summarize_records(records)
    assert summary["n"] == 4
    assert summary["accuracy"] == 0.5
    assert summary["format_error_rate"] == 0.25
    assert summary["truncated_rate"] == 0.25
    assert summary["ci_low"] <= 0.5 <= summary["ci_high"]


def test_summarize_records_ifeval_instruction_accuracy():
    records = [
        {
            "status": "wrong",
            "truncated": False,
            "extracted": {"follow_all": False, "follow_instruction_list": [True, False]},
        },
        {
            "status": "correct",
            "truncated": False,
            "extracted": {"follow_all": True, "follow_instruction_list": [True]},
        },
    ]
    summary = summarize_records(records)
    assert summary["n_instructions"] == 3
    assert abs(summary["instruction_accuracy"] - 2 / 3) < 1e-9


def test_summarize_records_all_merges_same_group():
    records = [
        {"model": "m", "quant": "int4", "dataset": "gsm8k", "status": "correct"},
        {"model": "m", "quant": "int4", "dataset": "gsm8k", "status": "wrong"},
        {"model": "m", "quant": "int4", "dataset": "mmlu", "status": "correct"},
    ]
    rows = summarize_records_all(records)
    by_dataset = {row["dataset"]: row for row in rows}
    assert by_dataset["gsm8k"]["n"] == 2
    assert by_dataset["gsm8k"]["accuracy"] == 0.5
    assert by_dataset["mmlu"]["n"] == 1


def test_compare_to_baseline_delta_and_loss():
    baseline = [
        {"item_id": "a", "status": "correct"},
        {"item_id": "b", "status": "correct"},
        {"item_id": "c", "status": "wrong"},
        {"item_id": "d", "status": "correct"},
    ]
    candidate = [
        {"item_id": "a", "status": "correct"},
        {"item_id": "b", "status": "wrong"},
        {"item_id": "c", "status": "wrong"},
        {"item_id": "d", "status": "correct"},
    ]
    result = compare_to_baseline(candidate, baseline)
    assert result["n_paired"] == 4
    assert abs(result["delta_pp"] - (-25.0)) < 1e-9
    assert abs(result["relative_loss_pct"] - 33.3333333) < 1e-4
    assert result["b"] == 1
    assert result["c"] == 0
