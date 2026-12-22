import json
import random
import re

from lamobench.needle import WhitespaceTokenizer
from lamobench.ruler import (
    DEFAULT_TASKS,
    _build_essay_prompt,
    generate_items,
)
from lamobench.scorers import CORRECT, FORMAT_ERROR, WRONG, score_ruler
from lamobench.stats import summarize_records


class CharTokenizer:
    """Character tokenizer: exact token counts, no merging."""

    def encode(self, text):
        return [ord(char) for char in text]

    def decode(self, token_ids):
        return "".join(chr(token) for token in token_ids)


def _filler_dir(tmp_path):
    paragraphs = [
        "alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu",
        "nu xi omicron pi rho sigma tau upsilon phi chi psi omega one two",
        "three four five six seven eight nine ten eleven twelve thirteen",
        "fourteen fifteen sixteen seventeen eighteen nineteen twenty today",
    ]
    for i, text in enumerate(paragraphs):
        (tmp_path / f"p{i}.txt").write_text(text, encoding="utf-8")
    path = tmp_path / "en.jsonl"
    with open(path, "w", encoding="utf-8") as handle:
        for i, text in enumerate(paragraphs):
            handle.write(json.dumps({"source": f"test:{i}", "text": text}) + "\n")
    return path


def test_score_ruler_partial_and_all():
    assert score_ruler("codes 123 and 456", ["123", "456"])["status"] == CORRECT
    partial = score_ruler("code 123 only", ["123", "456"])
    assert partial["status"] == WRONG
    assert partial["extracted"]["score"] == 0.5
    assert score_ruler("", ["123"])["status"] == FORMAT_ERROR


def test_summarize_records_reports_partial_score_mean():
    records = [
        {"status": "correct", "truncated": False, "extracted": {"score": 1.0}},
        {"status": "wrong", "truncated": False, "extracted": {"score": 0.5}},
        {"status": "wrong", "truncated": False, "extracted": {"score": 0.0}},
    ]
    summary = summarize_records(records)
    assert summary["score_mean"] == 0.5


def test_essay_prompt_stays_within_budget_and_contains_insertions():
    tokenizer = CharTokenizer()
    filler = [f"paragraph number {i} " + "word " * 20 for i in range(6)]
    para_tokens = [len(tokenizer.encode("\n\n" + p)) for p in filler]
    prompt, tokens = _build_essay_prompt(
        filler=filler,
        para_tokens=para_tokens,
        template=lambda context: "Question\n" + context + "\nEnd?",
        target_tokens=900,
        tokenizer=tokenizer,
        rng=random.Random(1),
        insertions=["needle one", "needle two"],
    )
    assert tokens == len(tokenizer.encode(prompt))
    assert tokens <= 900
    assert "needle one" in prompt and "needle two" in prompt
    # The budget is used, not just the minimum.
    assert tokens > 500
    assert "\n\n" in prompt
    assert re.search(r"Question\n", prompt)


def test_generate_items_is_deterministic_and_answers_are_in_context(tmp_path):
    filler_dir = tmp_path / "filler"
    filler_dir.mkdir()
    # Copy the real English filler: it also supplies the word bank and SQuAD
    # is not used when qa_1 is not requested.
    real = open("data/needle_filler/en.jsonl", encoding="utf-8").read()
    (filler_dir / "en.jsonl").write_text(real, encoding="utf-8")
    tokenizer = WhitespaceTokenizer()
    tasks = ("niah_single_1", "niah_multikey_2", "vt", "cwe", "fwe")
    first = generate_items(
        tokenizer,
        lengths=(600,),
        samples=1,
        tasks=tasks,
        seed=2027,
        filler_dir=filler_dir,
    )
    second = generate_items(
        tokenizer,
        lengths=(600,),
        samples=1,
        tasks=tasks,
        seed=2027,
        filler_dir=filler_dir,
    )
    assert [item["id"] for item in first] == [item["id"] for item in second]
    assert [item["answers"] for item in first] == [item["answers"] for item in second]
    assert {item["task"] for item in first} == set(tasks)
    for item in first:
        assert item["prompt_tokens"] <= 600
        assert item["answers"]
        if item["task"] != "cwe":
            # For NIAH/VT/FWE the answer is stated somewhere in the prompt.
            for answer in item["answers"]:
                assert answer.lower() in item["prompt"].lower(), item["id"]
        else:
            for answer in item["answers"]:
                assert f". {answer}" in item["prompt"], item["id"]


def test_default_tasks_cover_ruler_families():
    for task in (
        "niah_single_1",
        "niah_multikey_1",
        "niah_multikey_2",
        "niah_multivalue",
        "niah_multiquery",
        "vt",
        "cwe",
        "fwe",
        "qa_1",
    ):
        assert task in DEFAULT_TASKS
