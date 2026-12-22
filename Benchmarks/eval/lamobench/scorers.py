"""Strict scorers for the quality benchmark.

Every scorer returns a dict:

    {"status": "correct" | "wrong" | "format_error",
     "extracted": <normalized answer or None>,
     "reason": "<short explanation>"}

`format_error` means the answer did not follow the requested format, so the
model may know the answer but failed to present it. `wrong` means the format
was valid and the answer is incorrect. Keeping these apart matters for
quantization research: a broken format is not the same failure as a wrong fact.
"""

from __future__ import annotations

import ast
import json
import re
import unicodedata
from decimal import Decimal, InvalidOperation
from typing import Any, Iterable, Sequence

CORRECT = "correct"
WRONG = "wrong"
FORMAT_ERROR = "format_error"

# Letters and digits of any script, plus whitespace. No `a-zа-я` ranges:
# Korean, Japanese, Arabic and other scripts must survive normalization.
_WORD_RE = re.compile(r"[^\W_]+", re.UNICODE)
_NUMBER_RE = re.compile(r"[-+]?\d[\d\s,\u00a0\u202f]*(?:\.\d+)?")
_ANSWER_LINE_RE = re.compile(
    r"(?im)^\s*(?:\*\*)?Answer(?:\*\*)?\s*:\s*(.+?)\s*$"
)
_MC_RE = re.compile(r"^\(?([A-H])\)?(?![A-Za-z0-9])")


def _result(status: str, extracted: Any = None, reason: str = "") -> dict:
    return {"status": status, "extracted": extracted, "reason": reason}


def normalize_text(text: str) -> str:
    """NFKC + casefold, keep letters and digits of any script."""
    if not text:
        return ""
    folded = unicodedata.normalize("NFKC", text).casefold()
    return " ".join(_WORD_RE.findall(folded))


def normalize_number(value: str | int | float | Decimal) -> Decimal | None:
    """Parse a number written with spaces, thousands separators or currency.

    Handles `1 800`, `1,800`, `1800.0`, `$18.00`, `−5` (Unicode minus).
    A comma is always a thousands separator; a dot is the decimal point.
    """
    if isinstance(value, Decimal):
        return value
    if isinstance(value, (int, float)):
        return Decimal(str(value))
    text = unicodedata.normalize("NFKC", str(value)).strip()
    if not text:
        return None
    text = text.replace("\u2212", "-").replace("\u2013", "-")
    # `3, 4` is a list of two numbers, not 34. A comma followed by space
    # between digits must stay a format error instead of gluing numbers.
    if re.search(r"\d,\s+\d", text):
        return None
    # Drop currency symbols and common suffixes.
    text = re.sub(r"[$€£¥₩₽₹]", "", text)
    text = text.replace("\u00a0", "").replace("\u202f", "").replace(" ", "")
    text = text.replace(",", "")
    text = text.strip()
    if not text:
        return None
    try:
        return Decimal(text)
    except InvalidOperation:
        return None


def extract_number(text: str) -> Decimal | None:
    """First number in `text`, normalized. Returns None when there is none."""
    if not text:
        return None
    match = _NUMBER_RE.search(unicodedata.normalize("NFKC", text))
    if not match:
        return None
    return normalize_number(match.group(0))


def extract_gold_number(gold: str) -> Decimal | None:
    """GSM8K gold answers end with `#### <number>`; plain numbers also work."""
    if "####" in gold:
        gold = gold.rsplit("####", 1)[1]
    return extract_number(gold)


# ---------------------------------------------------------------------------
# GSM8K


def score_gsm8k(output: str, gold: str) -> dict:
    """Only the final `Answer: <number>` line counts.

    No line -> format_error. A line without a number -> format_error.
    The number is compared numerically, so `1800.0 == 1800` and `1,800 == 1800`.
    """
    # Markdown bold around the label (`**Answer:** 18`) is still the same line.
    cleaned = (output or "").replace("**", "")
    matches = _ANSWER_LINE_RE.findall(cleaned)
    if not matches:
        return _result(FORMAT_ERROR, None, "no 'Answer:' line")
    line = matches[-1].strip()
    extracted = extract_number(line)
    if extracted is None:
        return _result(FORMAT_ERROR, None, f"no number in 'Answer: {line}'")
    expected = extract_gold_number(gold)
    if expected is None:
        return _result(FORMAT_ERROR, str(extracted), "gold answer has no number")
    if extracted == expected:
        return _result(CORRECT, str(extracted), "number matches")
    return _result(WRONG, str(extracted), f"expected {expected}")


# ---------------------------------------------------------------------------
# Multiple choice


def score_mc_generation(
    output: str, gold_letter: str, allowed: str = "ABCD"
) -> dict:
    """Strict single-letter answer: `A`, `(A)`, `A.` or `A)`.

    Prose before the letter is a format error, not a wrong answer.
    """
    text = (output or "").strip()
    if not text:
        return _result(FORMAT_ERROR, None, "empty output")
    match = _MC_RE.match(text)
    if not match or match.group(1) not in allowed:
        return _result(
            FORMAT_ERROR,
            None,
            f"answer is not a single letter {allowed[0]}-{allowed[-1]}",
        )
    letter = match.group(1)
    expected = (gold_letter or "").strip().upper()
    if letter == expected:
        return _result(CORRECT, letter, "letter matches")
    return _result(WRONG, letter, f"expected {expected}")


def score_mc_loglikelihood(choice_scores: Sequence[float], gold_index: int) -> dict:
    """Pick the choice with the highest log-likelihood.

    `choice_scores` is one log-likelihood per choice in A/B/C/D order.
    This mode cannot produce a format error: the model never writes a letter.
    """
    if not choice_scores:
        return _result(FORMAT_ERROR, None, "no choices")
    best = max(range(len(choice_scores)), key=lambda i: choice_scores[i])
    letter = "ABCDEFGH"[best] if best < 8 else str(best)
    if best == gold_index:
        return _result(CORRECT, letter, "highest log-likelihood")
    expected = "ABCDEFGH"[gold_index] if gold_index < 8 else str(gold_index)
    return _result(WRONG, letter, f"expected {expected}")


# ---------------------------------------------------------------------------
# Needle in a haystack


def score_needle(output: str, code: str) -> dict:
    """The secret code must appear as a whole token, exact case."""
    text = (output or "").strip()
    if not text:
        return _result(FORMAT_ERROR, None, "empty output")
    pattern = r"(?<![A-Za-z0-9])" + re.escape(code) + r"(?![A-Za-z0-9])"
    if re.search(pattern, text):
        return _result(CORRECT, code, "code found")
    return _result(WRONG, None, f"code {code} not found")


# ---------------------------------------------------------------------------
# RULER


def score_ruler(output: str, answers: Sequence[str]) -> dict:
    """RULER string_match_all: fraction of reference answers found in output.

    Matching is case-insensitive substring matching, as in NVIDIA/RULER
    `string_match_all`. `status` is `correct` only when every reference answer
    is found; partial recall stays in `extracted.score` for the RULER metric.
    """
    text = (output or "").strip()
    if not text:
        return _result(FORMAT_ERROR, None, "empty output")
    folded = unicodedata.normalize("NFKC", text).casefold()
    refs = [str(answer) for answer in answers]
    matched = [
        answer
        for answer in refs
        if unicodedata.normalize("NFKC", answer).casefold() in folded
    ]
    total = len(refs)
    ratio = len(matched) / total if total else 0.0
    extracted = {"matched": len(matched), "total": total, "score": round(ratio, 6)}
    if total and len(matched) == total:
        return _result(CORRECT, extracted, "all answers found")
    missing = [answer for answer in refs if answer not in matched]
    return _result(WRONG, extracted, "missing: " + ", ".join(missing[:3]))


# ---------------------------------------------------------------------------
# IFEval (official checker)


def ensure_ifeval_resources() -> None:
    """Download the NLTK tokenizers the official IFEval checker needs."""
    import nltk

    for resource in ("tokenizers/punkt", "tokenizers/punkt_tab"):
        try:
            nltk.data.find(resource)
        except LookupError:
            nltk.download(resource.split("/")[-1], quiet=True)


def score_ifeval(output: str, item: dict) -> dict:
    """Run the official Google IFEval strict checker on one response.

    `item` needs `prompt`, `instruction_id_list` and `kwargs` (the dataset
    fields). Returns `correct` only when every instruction is followed.
    """
    from instruction_following_eval import evaluation_lib

    example = evaluation_lib.InputExample(
        key=item.get("key", 0),
        instruction_id_list=list(item["instruction_id_list"]),
        prompt=item["prompt"],
        kwargs=list(item["kwargs"]),
    )
    result = evaluation_lib.test_instruction_following_strict(
        example, {example.prompt: output or ""}
    )
    followed = list(result.follow_instruction_list)
    extracted = {
        "follow_all": bool(result.follow_all_instructions),
        "follow_instruction_list": followed,
    }
    if result.follow_all_instructions:
        return _result(CORRECT, extracted, "all instructions followed")
    failed = [
        instruction_id
        for instruction_id, ok in zip(example.instruction_id_list, followed)
        if not ok
    ]
    return _result(WRONG, extracted, "failed: " + ", ".join(failed))


# ---------------------------------------------------------------------------
# Legacy 24 tasks (regression only)


def _legacy_normalized(text: str) -> str:
    return normalize_text(text).replace("ё", "е")


def _legacy_numbers(text: str) -> list[int]:
    source = text.replace("−", "-")
    return [int(m) for m in re.findall(r"-?[0-9]+", source)]


def _legacy_json_payload(answer: str, strict: bool) -> str | None:
    text = (answer or "").strip()
    if text.startswith("```"):
        text = text.replace("```json", "").replace("```", "").strip()
    if strict:
        if not (text.startswith("{") and text.endswith("}")):
            return None
        return text
    start, end = text.find("{"), text.rfind("}")
    if start < 0 or end < start:
        return None
    return text[start : end + 1]


def _legacy_json(answer: str, fields: dict[str, str], strict: bool) -> bool:
    payload = _legacy_json_payload(answer, strict)
    if payload is None:
        return False
    try:
        obj = json.loads(payload)
    except json.JSONDecodeError:
        return False
    if not isinstance(obj, dict):
        return False
    for key, expected in fields.items():
        if key not in obj:
            return False
        actual = obj[key]
        if isinstance(actual, (dict, list)):
            return False
        if _legacy_normalized(str(actual)) != _legacy_normalized(expected):
            return False
    return True


def score_legacy(output: str, task: dict) -> dict:
    """Strict version of the old Suite 2.0 checks.

    Kept only for regression and sanity checks; the 24 tasks are not part of
    the main conclusions.
    """
    check = task["check"]
    kind = check["type"]
    text = output or ""
    normalized = _legacy_normalized(text)
    words = normalized.split()

    if kind == "number":
        ok = int(check["value"]) in _legacy_numbers(text)
        return _result(CORRECT if ok else WRONG, None, "legacy number")
    if kind == "finalNumber":
        numbers = _legacy_numbers(text)
        ok = bool(numbers) and numbers[-1] == int(check["value"])
        return _result(CORRECT if ok else WRONG, numbers[-1] if numbers else None, "legacy finalNumber")
    if kind == "contains":
        ok = _legacy_normalized(check["value"]) in normalized
        return _result(CORRECT if ok else WRONG, None, "legacy contains")
    if kind == "oneOf":
        options = [_legacy_normalized(o) for o in check["options"]]
        if not normalized:
            return _result(FORMAT_ERROR, None, "empty output")
        # Strict: the whole answer or its first word must be an option.
        # "да, ... нет" must not pass as "нет" just because the word appears.
        ok = normalized in options or (bool(words) and words[0] in options)
        return _result(CORRECT if ok else WRONG, None, "legacy oneOf")
    if kind == "allWords":
        ok = bool(normalized) and all(
            _legacy_normalized(w) in normalized for w in check["words"]
        )
        return _result(CORRECT if ok else WRONG, None, "legacy allWords")
    if kind == "boundedWords":
        ok = (
            bool(normalized)
            and len(words) <= int(check["maxWords"])
            and all(_legacy_normalized(w) in normalized for w in check["words"])
        )
        return _result(CORRECT if ok else WRONG, None, "legacy boundedWords")
    if kind == "exact":
        ok = normalized == _legacy_normalized(check["value"])
        return _result(CORRECT if ok else WRONG, normalized, "legacy exact")
    if kind == "wordCount":
        ok = len(words) == int(check["count"])
        return _result(CORRECT if ok else WRONG, len(words), "legacy wordCount")
    if kind == "json":
        ok = _legacy_json(text, check["fields"], strict=False)
        return _result(CORRECT if ok else WRONG, None, "legacy json")
    if kind == "jsonStrict":
        ok = _legacy_json(text, check["fields"], strict=True)
        return _result(CORRECT if ok else WRONG, None, "legacy jsonStrict")
    return _result(FORMAT_ERROR, None, f"unknown legacy check {kind}")


# ---------------------------------------------------------------------------
# Dispatch


def score(dataset: str, output: str, item: dict, mode: str = "generation") -> dict:
    """Score one answer for a dataset.

    `item` is the normalized item dict from `datasets.py` (or a legacy task).
    """
    if dataset == "gsm8k":
        return score_gsm8k(output, item["gold"])
    if dataset in ("mmlu", "kmmlu", "mmmlu-en", "mmmlu-ko", "hae-rae"):
        if mode == "loglikelihood":
            return score_mc_loglikelihood(item["choice_scores"], item["gold_index"])
        allowed = "ABCDE" if dataset == "hae-rae" else "ABCD"
        return score_mc_generation(output, item["gold"], allowed=allowed)
    if dataset == "ifeval":
        return score_ifeval(output, item)
    if dataset == "needle":
        return score_needle(output, item["code"])
    if dataset == "ruler":
        return score_ruler(output, item["answers"])
    if dataset == "legacy":
        return score_legacy(output, item)
    raise ValueError(f"unknown dataset: {dataset}")


def parse_options(raw: Any) -> list[str]:
    """HAE-RAE stores options as a Python list inside a string."""
    if isinstance(raw, list):
        return [str(x) for x in raw]
    if isinstance(raw, str):
        try:
            value = ast.literal_eval(raw)
            if isinstance(value, (list, tuple)):
                return [str(x) for x in value]
        except (ValueError, SyntaxError):
            pass
        # HAE-RAE also stores options as a pipe-separated string.
        if "|" in raw:
            return [part.strip() for part in raw.split("|") if part.strip()]
    return []
