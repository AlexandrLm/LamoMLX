"""Needle-in-a-haystack generator.

The filler is a mix of different real Wikipedia paragraphs (EN, KO, RU), not
one repeated paragraph. The haystack length is measured in tokens of the
model's own tokenizer: 2K / 4K / 8K. The needle is placed at 10%..90% depth,
and the needle, question and filler share the same language.
"""

from __future__ import annotations

import argparse
import json
import random
import time
import urllib.error
import urllib.parse
import urllib.request
import zlib
from pathlib import Path
from typing import Any, Iterable, Protocol, Sequence

from . import SEED

EVAL_ROOT = Path(__file__).resolve().parent.parent
FILLER_DIR = EVAL_ROOT / "data" / "needle_filler"

WIKI_TITLES: dict[str, list[str]] = {
    "en": [
        "Photosynthesis", "Roman Empire", "Great Barrier Reef", "Silk Road",
        "Mount Everest", "Marie Curie", "Amazon rainforest",
        "Industrial Revolution", "Jazz", "Antarctica", "Leonardo da Vinci",
        "Pacific Ocean", "Coffee", "Ancient Egypt", "Printing press",
        "Volcano", "Bicycle", "Moon", "Tea", "Chess",
    ],
    "ru": [
        "Фотосинтез", "Римская империя", "Большой Барьерный риф",
        "Великий шёлковый путь", "Джомолунгма", "Мария Кюри", "Амазонка",
        "Промышленная революция", "Джаз", "Антарктида",
        "Леонардо да Винчи", "Тихий океан", "Кофе", "Древний Египет",
        "Книгопечатание", "Вулкан", "Велосипед", "Луна", "Чай", "Шахматы",
    ],
    "ko": [
        "광합성", "로마 제국", "그레이트배리어리프", "실크로드", "에베레스트산",
        "마리 퀴리", "아마존 우림", "산업 혁명", "재즈", "남극",
        "레오나르도 다 빈치", "태평양", "커피", "고대 이집트", "인쇄술",
        "화산", "자전거", "달", "차", "체스",
    ],
}

NEEDLE_TEMPLATES: dict[str, dict[str, str]] = {
    "en": {
        "needle": "Important note: the secret code for this document is {code}. Remember it.",
        "question": "What is the secret code in the document? Answer with the code only.",
    },
    "ru": {
        "needle": "Важное примечание: секретный код этого документа — {code}. Запомните его.",
        "question": "Какой секретный код в документе? Ответьте только кодом.",
    },
    "ko": {
        "needle": "중요한 메모: 이 문서의 비밀 코드는 {code}입니다. 기억하세요.",
        "question": "문서에 있는 비밀 코드는 무엇입니까? 코드만 답하세요.",
    },
}


class TokenizerLike(Protocol):
    def encode(self, text: str) -> list[int]: ...
    def decode(self, token_ids: list[int]) -> str: ...


class WhitespaceTokenizer:
    """Deterministic tokenizer for tests: one token per whitespace word."""

    def __init__(self) -> None:
        self._vocab: dict[str, int] = {}
        self._inverse: list[str] = []

    def encode(self, text: str) -> list[int]:
        ids: list[int] = []
        for word in text.split():
            if word not in self._vocab:
                self._vocab[word] = len(self._inverse)
                self._inverse.append(word)
            ids.append(self._vocab[word])
        return ids

    def decode(self, token_ids: list[int]) -> str:
        return " ".join(self._inverse[i] for i in token_ids)


class MlxTokenizerAdapter:
    """Wraps a Hugging Face / mlx-lm tokenizer."""

    def __init__(self, tokenizer: Any) -> None:
        self.tokenizer = tokenizer

    def encode(self, text: str) -> list[int]:
        try:
            return list(self.tokenizer.encode(text, add_special_tokens=False))
        except TypeError:
            return list(self.tokenizer.encode(text))

    def decode(self, token_ids: list[int]) -> str:
        return self.tokenizer.decode(token_ids)


def generate_code(rng: random.Random) -> str:
    letters = "ABCDEFGHJKLMNPQRSTUVWXYZ"
    digits = "0123456789"
    return (
        f"{rng.choice(letters)}{rng.choice(digits)}-"
        f"{rng.choice(letters)}{rng.choice(letters)}-"
        f"{rng.choice(digits)}{rng.choice(digits)}"
    )


def fetch_filler(
    languages: Sequence[str] = ("en", "ko", "ru"),
    out_dir: str | Path = FILLER_DIR,
    min_chars: int = 200,
) -> dict[str, int]:
    """Download Wikipedia extracts and cache paragraphs as JSONL."""
    root = Path(out_dir)
    root.mkdir(parents=True, exist_ok=True)
    counts: dict[str, int] = {}
    for lang in languages:
        titles = WIKI_TITLES[lang]
        paragraphs: list[dict[str, str]] = []
        for start in range(0, len(titles), 5):
            batch = titles[start : start + 5]
            query = urllib.parse.urlencode(
                {
                    "action": "query",
                    "prop": "extracts",
                    "explaintext": "1",
                    "redirects": "1",
                    "format": "json",
                    "titles": "|".join(batch),
                }
            )
            url = f"https://{lang}.wikipedia.org/w/api.php?{query}"
            request = urllib.request.Request(
                url,
                headers={
                    "User-Agent": "LamoMLX-benchmark/0.1 (local research; contact: local)",
                    "Accept-Encoding": "identity",
                },
            )
            payload = None
            for attempt in range(4):
                try:
                    with urllib.request.urlopen(request, timeout=30) as response:
                        payload = json.load(response)
                    break
                except urllib.error.HTTPError as error:
                    if error.code == 429 and attempt < 3:
                        time.sleep(5 * (attempt + 1))
                        continue
                    raise
            if payload is None:
                raise RuntimeError(f"no response for {lang} batch")
            for page in payload.get("query", {}).get("pages", {}).values():
                title = page.get("title", "")
                extract = page.get("extract", "")
                for paragraph in extract.split("\n"):
                    text = paragraph.strip()
                    if len(text) >= min_chars:
                        paragraphs.append(
                            {
                                "source": f"https://{lang}.wikipedia.org/wiki/{title}",
                                "text": text,
                            }
                        )
        path = root / f"{lang}.jsonl"
        with open(path, "w", encoding="utf-8") as handle:
            for entry in paragraphs:
                handle.write(json.dumps(entry, ensure_ascii=False) + "\n")
        counts[lang] = len(paragraphs)
    return counts


def load_filler(lang: str, filler_dir: str | Path = FILLER_DIR) -> list[str]:
    path = Path(filler_dir) / f"{lang}.jsonl"
    if not path.exists():
        raise FileNotFoundError(
            f"missing filler for {lang}: {path}. "
            "Run `python -m lamobench.needle --fetch-filler` first."
        )
    with open(path, encoding="utf-8") as handle:
        return [
            json.loads(line)["text"]
            for line in handle
            if line.strip()
        ]


def build_haystack_tokens(
    filler: Sequence[str],
    target_tokens: int,
    tokenizer: TokenizerLike,
    rng: random.Random,
) -> list[int]:
    """Concatenate different paragraphs until exactly `target_tokens`."""
    if target_tokens <= 0:
        return []
    if not filler:
        raise ValueError("filler is empty")
    tokens: list[int] = []
    pool = list(filler)
    while len(tokens) < target_tokens:
        rng.shuffle(pool)
        for paragraph in pool:
            # A separator keeps paragraphs from gluing together when the
            # tokenizer sees the decoded concatenation (`word.Next`).
            tokens.extend(tokenizer.encode("\n\n" + paragraph))
            if len(tokens) >= target_tokens:
                break
    return tokens[:target_tokens]


def insert_needle(
    haystack_tokens: Sequence[int],
    needle_tokens: Sequence[int],
    depth_pct: int,
) -> list[int]:
    """Insert the needle at `depth_pct` percent of the haystack."""
    position = int(len(haystack_tokens) * depth_pct / 100)
    position = max(0, min(len(haystack_tokens), position))
    return list(haystack_tokens[:position]) + list(needle_tokens) + list(haystack_tokens[position:])


def generate_items(
    tokenizer: TokenizerLike,
    *,
    lengths: Sequence[int] = (2048, 4096, 8192),
    depths: Sequence[int] = (0, 10, 20, 30, 40, 50, 60, 70, 80, 90),
    languages: Sequence[str] = ("en", "ko", "ru"),
    seed: int = SEED,
    filler_dir: str | Path = FILLER_DIR,
) -> list[dict[str, Any]]:
    """Build the full 3 lengths x 10 depths x 3 languages grid."""
    items: list[dict[str, Any]] = []
    for lang in languages:
        filler = load_filler(lang, filler_dir)
        templates = NEEDLE_TEMPLATES[lang]
        for length in lengths:
            for depth in depths:
                rng = random.Random(
                    seed * 1_000_003
                    + zlib.crc32(f"{lang}:{length}:{depth}".encode("utf-8"))
                )
                code = generate_code(rng)
                needle_text = templates["needle"].format(code=code)
                question = templates["question"]
                haystack = build_haystack_tokens(filler, length, tokenizer, rng)
                # Spaces on both sides keep the needle separate from the
                # surrounding paragraphs (`Remember it.Around...` -> `Remember it. Around...`).
                needle_tokens = tokenizer.encode(" " + needle_text + " ")
                prompt_tokens = insert_needle(haystack, needle_tokens, depth)
                prompt = tokenizer.decode(prompt_tokens) + "\n\n" + question
                items.append(
                    {
                        "id": f"needle:{lang}:{length}:{depth}",
                        "dataset": "needle",
                        "language": lang,
                        "target_tokens": length,
                        "depth_pct": depth,
                        "code": code,
                        "needle": needle_text,
                        "question": question,
                        "prompt": prompt,
                        "haystack_tokens": len(haystack),
                        "prompt_tokens": len(prompt_tokens)
                        + len(tokenizer.encode(question)),
                    }
                )
    return items


def write_items(items: Iterable[dict[str, Any]], path: str | Path) -> Path:
    target = Path(path)
    target.parent.mkdir(parents=True, exist_ok=True)
    with open(target, "w", encoding="utf-8") as handle:
        for item in items:
            handle.write(json.dumps(item, ensure_ascii=False) + "\n")
    return target


def main(argv: Iterable[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Generate needle-in-a-haystack items")
    parser.add_argument("--fetch-filler", action="store_true")
    parser.add_argument("--model", help="HF repo id or local path for the tokenizer")
    parser.add_argument("--out", default=str(EVAL_ROOT / "data" / "subsets" / "needle.jsonl"))
    parser.add_argument("--filler-dir", default=str(FILLER_DIR))
    parser.add_argument("--lengths", type=int, nargs="+", default=[2048, 4096, 8192])
    parser.add_argument("--depths", type=int, nargs="+", default=list(range(0, 100, 10)))
    parser.add_argument("--languages", nargs="+", default=["en", "ko", "ru"])
    parser.add_argument("--seed", type=int, default=SEED)
    args = parser.parse_args(list(argv) if argv is not None else None)

    if args.fetch_filler:
        counts = fetch_filler(args.languages, args.filler_dir)
        print("filler paragraphs:", counts)
        if not args.model:
            return 0
    if not args.model:
        parser.error("pass --model <repo id or local path>")

    from transformers import AutoTokenizer

    tokenizer = MlxTokenizerAdapter(AutoTokenizer.from_pretrained(args.model))
    items = generate_items(
        tokenizer,
        lengths=args.lengths,
        depths=args.depths,
        languages=args.languages,
        seed=args.seed,
        filler_dir=args.filler_dir,
    )
    path = write_items(items, args.out)
    print(f"wrote {len(items)} items -> {path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
