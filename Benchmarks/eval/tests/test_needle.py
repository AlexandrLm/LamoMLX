import json

from lamobench.needle import (
    WhitespaceTokenizer,
    build_haystack_tokens,
    generate_code,
    generate_items,
    insert_needle,
)


def _filler_dir(tmp_path):
    paragraphs = [
        "alpha beta gamma delta epsilon zeta eta theta iota kappa",
        "lambda mu nu xi omicron pi rho sigma tau upsilon",
        "phi chi psi omega one two three four five six seven",
        "eight nine ten eleven twelve thirteen fourteen fifteen",
    ]
    for lang in ("en", "ko", "ru"):
        path = tmp_path / f"{lang}.jsonl"
        with open(path, "w", encoding="utf-8") as handle:
            for i, text in enumerate(paragraphs):
                handle.write(
                    json.dumps({"source": f"test:{i}", "text": f"{lang} {text}"}) + "\n"
                )
    return tmp_path


def test_generate_code_shape():
    import random

    code = generate_code(random.Random(1))
    assert len(code) == 8
    assert code[2] == "-" and code[5] == "-"


def test_haystack_has_exact_token_length():
    tokenizer = WhitespaceTokenizer()
    filler = ["one two three", "four five six", "seven eight nine"]
    tokens = build_haystack_tokens(filler, 25, tokenizer, __import__("random").Random(1))
    assert len(tokens) == 25


def test_insert_needle_depth():
    haystack = list(range(100))
    needle = [999]
    assert insert_needle(haystack, needle, 10)[10] == 999
    assert insert_needle(haystack, needle, 90)[90] == 999
    assert len(insert_needle(haystack, needle, 50)) == 101


class CharTokenizer:
    """Character tokenizer that decodes exactly what encode saw, no spaces added."""

    def encode(self, text):
        return [ord(char) for char in text]

    def decode(self, token_ids):
        return "".join(chr(token) for token in token_ids)


def test_needle_and_paragraphs_keep_whitespace(tmp_path):
    filler_dir = tmp_path / "char"
    filler_dir.mkdir()
    (filler_dir / "en.jsonl").write_text(
        json.dumps({"source": "test", "text": "Around the valley the river runs."}) + "\n",
        encoding="utf-8",
    )
    tokenizer = CharTokenizer()
    items = generate_items(
        tokenizer,
        lengths=(120,),
        depths=(50,),
        languages=("en",),
        seed=2027,
        filler_dir=filler_dir,
    )
    prompt = items[0]["prompt"]
    assert "Remember it. " in prompt
    assert "Remember it.Around" not in prompt
    # Paragraphs are separated, not glued together.
    assert "runs.Around" not in prompt


def test_generate_items_deterministic_and_contains_needle(tmp_path):
    filler_dir = _filler_dir(tmp_path)
    tokenizer = WhitespaceTokenizer()
    first = generate_items(
        tokenizer,
        lengths=(40,),
        depths=(10, 50),
        languages=("en",),
        seed=2027,
        filler_dir=filler_dir,
    )
    second = generate_items(
        tokenizer,
        lengths=(40,),
        depths=(10, 50),
        languages=("en",),
        seed=2027,
        filler_dir=filler_dir,
    )
    assert [item["id"] for item in first] == [
        "needle:en:40:10",
        "needle:en:40:50",
    ]
    assert [item["code"] for item in first] == [item["code"] for item in second]
    for item in first:
        assert item["code"] in item["prompt"]
        assert item["haystack_tokens"] == 40
        assert item["prompt_tokens"] >= 40
