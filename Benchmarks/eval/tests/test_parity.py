from lamobench.parity import compare


def test_compare_reports_exact_match():
    swift = [
        {
            "item_id": "gsm8k:1",
            "prompt_tokens": 10,
            "token_ids": [1, 2, 3],
            "output": "Answer: 18",
        }
    ]
    python = [
        {
            "item_id": "gsm8k:1",
            "prompt_tokens": 10,
            "token_ids": [1, 2, 3],
            "output": "Answer: 18",
        }
    ]
    report = compare(swift, python)
    assert report["n"] == 1
    assert report["prompt_tokens_match"] == 1
    assert report["first32_match"] == 1
    assert report["full_token_match"] == 1
    assert report["text_match"] == 1
    assert report["mismatches"] == []


def test_compare_locates_first_divergence():
    swift = [
        {
            "item_id": "mmlu:2",
            "prompt_tokens": 10,
            "token_ids": [1, 2, 3, 4],
            "output": "C",
        }
    ]
    python = [
        {
            "item_id": "mmlu:2",
            "prompt_tokens": 11,
            "token_ids": [1, 2, 9, 4],
            "output": "D",
        }
    ]
    report = compare(swift, python)
    assert report["prompt_tokens_match"] == 0
    assert report["first32_match"] == 0
    assert report["full_token_match"] == 0
    assert report["text_match"] == 0
    assert len(report["mismatches"]) == 1
    assert report["mismatches"][0]["first_divergence"] == 2
