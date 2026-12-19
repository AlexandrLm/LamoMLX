from lamobench.datasets import (
    apply_subset,
    dataset_specs,
    normalize_item,
    select_subset,
    write_subset,
)


def _items(n=100, subjects=("math", "history", "biology")):
    return [
        {
            "id": f"t:{i}",
            "index": i,
            "subject": subjects[i % len(subjects)],
        }
        for i in range(n)
    ]


def test_dataset_specs_store_config_lists_for_offline_runs():
    specs = dataset_specs()
    assert specs["kmmlu"].config_list is not None
    assert "Accounting" in specs["kmmlu"].config_list
    assert len(specs["kmmlu"].config_list) == 45
    assert specs["hae-rae"].config_list is not None
    assert len(specs["hae-rae"].config_list) == 13
    assert specs["hae-rae"].exclude_configs == [
        "lyrics_denoising",
        "proverbs_denoising",
    ]


def test_subset_is_deterministic():
    items = _items()
    first = select_subset(items, 20, seed=2027)
    second = select_subset(list(reversed(items)), 20, seed=2027)
    assert [item["id"] for item in first] == [item["id"] for item in second]
    assert len(first) == 20


def test_subset_different_seed_differs():
    items = _items()
    first = {item["id"] for item in select_subset(items, 20, seed=2027)}
    second = {item["id"] for item in select_subset(items, 20, seed=2028)}
    assert first != second


def test_stratified_subset_keeps_subject_balance():
    items = _items(300)
    chosen = select_subset(items, 30, seed=2027, stratify_key="subject")
    counts = {}
    for item in chosen:
        counts[item["subject"]] = counts.get(item["subject"], 0) + 1
    assert counts == {"biology": 10, "history": 10, "math": 10}


def test_subset_file_roundtrip(tmp_path):
    items = _items(30)
    chosen = select_subset(items, 10, seed=2027)
    write_subset("demo", chosen, tmp_path)
    kept = apply_subset(items, "demo", tmp_path)
    assert [item["id"] for item in kept] == [item["id"] for item in chosen]


def test_normalize_mmlu_and_kmmlu():
    mmlu = normalize_item(
        "mmlu",
        {"question": "Q", "choices": ["a", "b", "c", "d"], "answer": 1, "subject": "math"},
        0,
        None,
        {"question": "question", "choices": "choices", "answer": "answer", "subject": "subject"},
    )
    assert mmlu["gold"] == "B"
    assert mmlu["gold_index"] == 1

    kmmlu = normalize_item(
        "kmmlu",
        {"question": "질문", "A": "1", "B": "2", "C": "3", "D": "4", "answer": 2, "Category": "Math"},
        0,
        "Math",
        {"question": "question", "choices": ["A", "B", "C", "D"], "answer": "answer", "subject": "Category"},
    )
    assert kmmlu["gold"] == "B"
    assert kmmlu["gold_index"] == 1
    assert kmmlu["choices"] == ["1", "2", "3", "4"]


def test_normalize_hae_rae():
    item = normalize_item(
        "hae-rae",
        {
            "query": "질문",
            "options": "['추석', '제사', '성묘', '백일', '장례']",
            "answer": "(B)",
        },
        0,
        "general_knowledge",
        {"question": "query", "options": "options", "answer": "answer", "subject": "config"},
    )
    assert item["gold"] == "B"
    assert item["gold_index"] == 1
    assert item["choices"][0] == "추석"
    assert item["subject"] == "general_knowledge"


def test_normalize_hae_rae_pipe_options():
    item = normalize_item(
        "hae-rae",
        {
            "query": "질문",
            "options": "갑 | 을 | 병 | 정 | 무",
            "answer": "(E)",
        },
        0,
        "general_knowledge",
        {"question": "query", "options": "options", "answer": "answer", "subject": "config"},
    )
    assert item["choices"] == ["갑", "을", "병", "정", "무"]
    assert item["gold"] == "E"
    assert item["gold_index"] == 4
