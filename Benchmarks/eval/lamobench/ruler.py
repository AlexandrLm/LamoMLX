"""RULER-style synthetic long-context tasks (replaces plain needle-in-a-haystack).

Task templates, answer formats and difficulty parameters follow NVIDIA/RULER
(Apache-2.0, https://github.com/NVIDIA/RULER):

- niah_single_1, niah_multikey_1, niah_multivalue, niah_multiquery: NIAH on
  essay-style filler, with 1/4 keys, 4 values and 4 queries respectively;
- niah_multikey_2: haystack made of distractor needle statements;
- vt: variable tracking, a 4-hop chain of 5 variables;
- cwe: common words extraction (10 words, 30 vs 3 repeats);
- fwe: frequent words extraction (Zipf-coded words, alpha = 2);
- qa_1: SQuAD v2 documents with distractors.

Upstream uses Paul Graham essays as the essay filler. This generator uses the
local English Wikipedia filler (`data/needle_filler/en.jsonl`) for every task,
the same material as the retired needle benchmark. Token lengths are cut by
one model tokenizer (the caller passes it), so all checkpoints in a run see the
same prompts. Every prompt is at most `target_tokens` tokens long.
"""

from __future__ import annotations

import argparse
import json
import math
import random
import re
import string
import urllib.request
import zlib
from pathlib import Path
from typing import Any, Callable, Iterable, Sequence

from . import SEED
from .needle import MlxTokenizerAdapter, load_filler

EVAL_ROOT = Path(__file__).resolve().parent.parent
SQUAD_PATH = EVAL_ROOT / "data" / "ruler" / "squad.json"
SQUAD_URL = "https://rajpurkar.github.io/SQuAD-explorer/dataset/dev-v2.0.json"

DEFAULT_TASKS = (
    "niah_single_1",
    "niah_multikey_1",
    "niah_multikey_2",
    "niah_multivalue",
    "niah_multiquery",
    "vt",
    "cwe",
    "fwe",
    "qa_1",
)
DEFAULT_LENGTHS = (4096, 8192, 16384)

NIAH_TEMPLATE = (
    "Some special magic {type_needle_v} are hidden within the following text. "
    "Make sure to memorize it. I will quiz you about the {type_needle_v} afterwards.\n"
    "{context}\n"
    "What are all the special magic {type_needle_v} for {query} mentioned in the provided text?"
)
NIAH_NEEDLE = "One of the special magic numbers for {key} is: {value}."

VT_TEMPLATE = (
    "Memorize and track the chain(s) of variable assignment hidden in the following text.\n\n"
    "{context}\n"
    "Question: Find all variables that are assigned the value {query} in the text above."
)
VT_NOISE = (
    "The grass is green. The sky is blue. The sun is yellow. "
    "Here we go. There and back again."
)
VT_HOPS = 4

CWE_TEMPLATE = (
    "Below is a numbered list of words. In these words, some appear more often than others. "
    "Memorize the ones that appear most often.\n"
    "{context}\n"
    "Question: What are the 10 most common words in the above list?"
)
CWE_FREQ_COMMON = 30
CWE_FREQ_UNCOMMON = 3
CWE_NUM_COMMON = 10

FWE_TEMPLATE = (
    "Read the following coded text and track the frequency of each coded word. "
    "Find the three most frequently appeared coded words. {context}\n"
    "Question: Do not provide any explanation. Please ignore the dots '....'. "
    "What are the three most frequently appeared words in the above coded text?"
)
FWE_WORD_LEN = 6
FWE_ALPHA = 2.0

QA_TEMPLATE = (
    "Answer the question based on the given documents. Only give me the answer "
    "and do not output any other words.\n\n"
    "The following are given documents.\n\n{context}\n\n"
    "Answer the question based on the given documents. Only give me the answer "
    "and do not output any other words.\n\n"
    "Question: {query}"
)


def _ntok(tokenizer: Any, text: str) -> int:
    return len(tokenizer.encode(text))


def _word_bank(filler: Sequence[str], rng: random.Random) -> list[str]:
    text = " ".join(filler).lower()
    words = sorted(set(re.findall(r"[a-z]{4,9}", text)))
    rng.shuffle(words)
    return words


def _key_bank(words: list[str], rng: random.Random) -> list[str]:
    """Adj-noun style keys, as in RULER's wonderwords keys."""
    bank = list(words)
    rng.shuffle(bank)
    keys: list[str] = []
    first = bank[: len(bank) // 2]
    second = bank[len(bank) // 2 :]
    for a, b in zip(first, second):
        keys.append(f"{a}-{b}")
    return keys


def _random_number(rng: random.Random) -> str:
    return str(rng.randint(1_000_000, 9_999_999))


def _build_essay_prompt(
    *,
    filler: Sequence[str],
    para_tokens: Sequence[int],
    template: Callable[[str], str],
    target_tokens: int,
    tokenizer: Any,
    rng: random.Random,
    insertions: Sequence[str] = (),
) -> tuple[str, int]:
    """Essay filler with `insertions` placed between paragraphs, <= target tokens."""
    base_tokens = _ntok(tokenizer, template(""))
    insertion_tokens = sum(_ntok(tokenizer, "\n\n" + text) for text in insertions)
    budget = max(64, target_tokens - base_tokens - insertion_tokens - 8)

    chosen: list[int] = []
    used = 0
    pool: list[int] = []
    while True:
        if not pool:
            pool = list(range(len(filler)))
            rng.shuffle(pool)
        index = pool.pop()
        cost = para_tokens[index] + 2  # "\n\n" separator
        if used + cost > budget:
            break
        chosen.append(index)
        used += cost
        if len(chosen) > 5000:
            break
    if not chosen:
        chosen.append(rng.randrange(len(filler)))

    positions: dict[int, list[str]] = {}
    if insertions and chosen:
        slots = sorted(rng.sample(range(len(chosen)), min(len(insertions), len(chosen))))
        for slot, text in zip(slots, insertions):
            positions.setdefault(slot, []).append(text)

    parts: list[str] = []
    for i, index in enumerate(chosen):
        for text in positions.get(i, []):
            parts.append(text)
        parts.append(filler[index])
    # Insertions always fit into slots because len(slots) == len(insertions)
    # unless the essay has fewer paragraphs than insertions.
    placed = sum(len(v) for v in positions.values())
    for text in list(insertions)[placed:]:
        parts.insert(0, text)
    context = "\n\n".join(parts)
    prompt = template(context)
    # Additive token accounting can undercount by a few tokens at boundaries.
    while _ntok(tokenizer, prompt) > target_tokens and len(parts) > 1 + len(insertions):
        # Drop a filler paragraph from the end.
        dropped = False
        for i in range(len(parts) - 1, -1, -1):
            if parts[i] not in insertions:
                parts.pop(i)
                dropped = True
                break
        if not dropped:
            break
        context = "\n\n".join(parts)
        prompt = template(context)
    return prompt, _ntok(tokenizer, prompt)


def _niah_prompt(
    *,
    template: str,
    context: str,
    query: str,
    type_needle_v: str,
    singular: bool,
) -> str:
    if singular:
        template = (
            template.replace("Some", "A")
            .replace("are all", "is")
            .replace("are", "is")
            .replace("answers", "answer")
        )
        type_needle_v = type_needle_v[:-1]
    return template.format(
        type_needle_v=type_needle_v,
        context=context,
        query=query,
    )


def _niah_item(
    *,
    task: str,
    num_k: int,
    num_v: int,
    num_q: int,
    haystack: str,
    filler: Sequence[str],
    para_tokens: Sequence[int],
    target_tokens: int,
    tokenizer: Any,
    rng: random.Random,
    keys: list[str],
    language: str = "en",
) -> dict[str, Any]:
    type_needle_v = "numbers"
    niah_keys = rng.sample(keys, num_k)
    niah_values = [[_random_number(rng) for _ in range(num_v)] for _ in range(num_k)]
    singular = num_q * num_v == 1

    needle_lines: list[str] = []
    for key, values in zip(niah_keys, niah_values):
        for value in values:
            needle_lines.append(NIAH_NEEDLE.format(key=key, value=value).replace("numbers", type_needle_v))
    rng.shuffle(needle_lines)

    queries_idx = rng.sample(range(num_k), num_q)
    queries = [niah_keys[i] for i in queries_idx]
    answers = [v for i in queries_idx for v in niah_values[i]]
    query = (
        ", ".join(queries[:-1]) + ", and " + queries[-1]
        if len(queries) > 1
        else queries[0]
    )

    def make_template(context: str) -> str:
        return _niah_prompt(
            template=NIAH_TEMPLATE,
            context=context,
            query=query,
            type_needle_v=type_needle_v,
            singular=singular,
        )

    if haystack == "essay":
        prompt, prompt_tokens = _build_essay_prompt(
            filler=filler,
            para_tokens=para_tokens,
            template=make_template,
            target_tokens=target_tokens,
            tokenizer=tokenizer,
            rng=rng,
            insertions=needle_lines,
        )
    elif haystack == "needle":
        # Context is a list of distractor needle statements plus the target.
        base_tokens = _ntok(tokenizer, make_template(""))
        budget = max(64, target_tokens - base_tokens - 8)
        used_keys = set(niah_keys)
        used_values = {v for values in niah_values for v in values}
        lines: list[tuple[int, str]] = []
        used_tokens = 0
        while True:
            key = rng.choice(keys)
            value = _random_number(rng)
            if key in used_keys or value in used_values:
                continue
            line = NIAH_NEEDLE.format(key=key, value=value)
            cost = _ntok(tokenizer, "\n" + line)
            if used_tokens + cost > budget:
                break
            used_keys.add(key)
            used_values.add(value)
            lines.append((cost, line))
            used_tokens += cost
        target_line = needle_lines[0]
        target_cost = _ntok(tokenizer, "\n" + target_line)
        while lines and used_tokens + target_cost > budget:
            cost, _ = lines.pop()
            used_tokens -= cost
        insert_at = rng.randrange(len(lines) + 1)
        lines.insert(insert_at, (target_cost, target_line))
        context = "\n".join(line for _, line in lines)
        prompt = make_template(context)
        while _ntok(tokenizer, prompt) > target_tokens and len(lines) > 1:
            lines.pop()
            context = "\n".join(line for _, line in lines)
            prompt = make_template(context)
        prompt_tokens = _ntok(tokenizer, prompt)
    else:
        raise ValueError(f"unknown haystack type: {haystack}")

    return {
        "id": f"ruler:{task}:{language}:{target_tokens}:{0}",  # id set by caller
        "dataset": "ruler",
        "task": task,
        "language": language,
        "target_tokens": target_tokens,
        "answers": answers,
        "prompt": prompt,
        "prompt_tokens": prompt_tokens,
    }


def _vt_item(
    *,
    task: str,
    target_tokens: int,
    tokenizer: Any,
    rng: random.Random,
    language: str = "en",
) -> dict[str, Any]:
    num_hops = VT_HOPS
    alphabet = string.ascii_uppercase
    variables: list[str] = []
    while len(variables) < num_hops + 1:
        candidate = "".join(rng.choice(alphabet) for _ in range(5))
        if candidate not in variables:
            variables.append(candidate)
    value = str(rng.randint(10_000, 99_999))
    chain = [f"VAR {variables[0]} = {value}"]
    for j in range(num_hops):
        chain.append(f"VAR {variables[j + 1]} = VAR {variables[j]} ")
    answers = list(variables)

    def make_template(context: str) -> str:
        return VT_TEMPLATE.format(context=context, query=value)

    base_tokens = _ntok(tokenizer, make_template(""))
    chain_tokens = sum(_ntok(tokenizer, line + "\n") for line in chain)
    noise_cost = _ntok(tokenizer, VT_NOISE + "\n")
    budget = max(64, target_tokens - base_tokens - chain_tokens - 16)
    num_noise = max(len(chain), budget // max(noise_cost, 1))
    sentences = [VT_NOISE] * num_noise
    positions = sorted(rng.sample(range(len(sentences)), min(len(chain), len(sentences))))
    for offset, (position, line) in enumerate(zip(positions, chain)):
        sentences.insert(position + offset, line)
    context = "\n".join(sentences)
    prompt = make_template(context)
    while _ntok(tokenizer, prompt) > target_tokens and len(sentences) > len(chain) + 1:
        # Remove one trailing non-chain sentence.
        for i in range(len(sentences) - 1, -1, -1):
            if sentences[i] == VT_NOISE:
                sentences.pop(i)
                break
        context = "\n".join(sentences)
        prompt = make_template(context)
    return {
        "id": f"ruler:{task}:{language}:{target_tokens}:{0}",
        "dataset": "ruler",
        "task": task,
        "language": language,
        "target_tokens": target_tokens,
        "answers": answers,
        "prompt": prompt,
        "prompt_tokens": _ntok(tokenizer, prompt),
    }


def _cwe_item(
    *,
    task: str,
    target_tokens: int,
    tokenizer: Any,
    rng: random.Random,
    words: list[str],
    language: str = "en",
) -> dict[str, Any]:
    pool = list(words)
    rng.shuffle(pool)
    common = pool[:CWE_NUM_COMMON]
    seed = rng.randrange(1 << 30)

    def build(num_unique: int) -> str:
        uncommon = pool[CWE_NUM_COMMON:num_unique]
        entries = list(common) * CWE_FREQ_COMMON + list(uncommon) * CWE_FREQ_UNCOMMON
        random.Random(seed).shuffle(entries)
        context = " ".join(f"{i + 1}. {word}" for i, word in enumerate(entries))
        return CWE_TEMPLATE.format(context=context)

    low, high = CWE_NUM_COMMON + 1, len(pool)
    best_prompt = build(CWE_NUM_COMMON + 1)
    if _ntok(tokenizer, best_prompt) > target_tokens:
        # Tiny targets (unit tests) cannot fit the minimum 10-word list at the
        # RULER repeat counts: fall back to fewer repeats of the common words.
        for repeats in (16, 8, 4, 2, 1):
            entries = list(common) * repeats
            random.Random(seed).shuffle(entries)
            candidate = CWE_TEMPLATE.format(
                context=" ".join(
                    f"{i + 1}. {word}" for i, word in enumerate(entries)
                )
            )
            if _ntok(tokenizer, candidate) <= target_tokens:
                best_prompt = candidate
                break
        else:
            best_prompt = CWE_TEMPLATE.format(context="")
    else:
        while low <= high:
            mid = (low + high) // 2
            prompt = build(mid)
            if _ntok(tokenizer, prompt) <= target_tokens:
                best_prompt = prompt
                low = mid + 1
            else:
                high = mid - 1
    return {
        "id": f"ruler:{task}:{language}:{target_tokens}:{0}",
        "dataset": "ruler",
        "task": task,
        "language": language,
        "target_tokens": target_tokens,
        "answers": list(common),
        "prompt": best_prompt,
        "prompt_tokens": _ntok(tokenizer, best_prompt),
    }


def _fwe_item(
    *,
    task: str,
    target_tokens: int,
    tokenizer: Any,
    rng: random.Random,
    language: str = "en",
) -> dict[str, Any]:
    alphabet = string.ascii_lowercase
    vocab_size = max(32, target_tokens // 50)
    vocab: list[str] = []
    seen: set[str] = set()
    while len(vocab) < vocab_size:
        word = "".join(rng.choice(alphabet) for _ in range(FWE_WORD_LEN))
        if word not in seen:
            seen.add(word)
            vocab.append(word)
    vocab = sorted(vocab)
    rng.shuffle(vocab)
    vocab[0] = "..."
    answer = list(vocab[1:4])
    seed = rng.randrange(1 << 30)
    zeta = sum(k ** -FWE_ALPHA for k in range(1, len(vocab) + 1))

    def build(num_words: int) -> str:
        counts = [
            int(num_words * (k ** -FWE_ALPHA) / zeta)
            for k in range(1, len(vocab) + 1)
        ]
        sampled: list[str] = []
        for word, count in zip(vocab, counts):
            sampled.extend([word] * count)
        random.Random(seed).shuffle(sampled)
        return FWE_TEMPLATE.format(context=" ".join(sampled))

    low, high = 50, max(200, target_tokens * 2)
    best_prompt = build(low)
    if _ntok(tokenizer, best_prompt) > target_tokens:
        high = low
    while low <= high:
        mid = (low + high) // 2
        prompt = build(mid)
        if _ntok(tokenizer, prompt) <= target_tokens:
            best_prompt = prompt
            low = mid + 1
        else:
            high = mid - 1
    return {
        "id": f"ruler:{task}:{language}:{target_tokens}:{0}",
        "dataset": "ruler",
        "task": task,
        "language": language,
        "target_tokens": target_tokens,
        "answers": answer,
        "prompt": best_prompt,
        "prompt_tokens": _ntok(tokenizer, best_prompt),
    }


def fetch_squad(path: str | Path = SQUAD_PATH) -> Path:
    target = Path(path)
    target.parent.mkdir(parents=True, exist_ok=True)
    request = urllib.request.Request(
        SQUAD_URL,
        headers={"User-Agent": "LamoMLX-benchmark/0.1 (local research)"},
    )
    with urllib.request.urlopen(request, timeout=60) as response:
        target.write_bytes(response.read())
    return target


def _load_squad(path: str | Path) -> list[dict[str, Any]]:
    target = Path(path)
    if not target.exists():
        fetch_squad(target)
    payload = json.loads(target.read_text(encoding="utf-8"))
    records: list[dict[str, Any]] = []
    for article in payload["data"]:
        article_docs = [p["context"] for p in article["paragraphs"]]
        for paragraph in article["paragraphs"]:
            for qa in paragraph["qas"]:
                if qa.get("is_impossible"):
                    continue
                answers = []
                for answer in qa.get("answers", []):
                    text = str(answer.get("text", "")).strip()
                    if text and text not in answers:
                        answers.append(text)
                # Very short answers ("a", "in") match almost any text as a
                # substring and make the metric meaningless.
                if not answers or min(len(a) for a in answers) < 3:
                    continue
                records.append(
                    {
                        "query": qa["question"],
                        "answers": answers,
                        "doc": paragraph["context"],
                        "article_docs": article_docs,
                    }
                )
    return records


def _qa_item(
    *,
    task: str,
    target_tokens: int,
    tokenizer: Any,
    rng: random.Random,
    squad: list[dict[str, Any]],
    all_docs: list[str],
    language: str = "en",
) -> dict[str, Any]:
    record = squad[rng.randrange(len(squad))]

    def make_template(context: str) -> str:
        return QA_TEMPLATE.format(context=context, query=record["query"])

    base_tokens = _ntok(tokenizer, make_template(""))
    budget = max(64, target_tokens - base_tokens - 4)
    chosen_docs = [record["doc"]]
    used = _ntok(tokenizer, record["doc"]) + 12
    candidates = [d for d in record["article_docs"] if d != record["doc"]]
    other = [d for d in all_docs if d != record["doc"] and d not in candidates]
    rng.shuffle(candidates)
    rng.shuffle(other)
    for doc in candidates + other:
        cost = _ntok(tokenizer, doc) + 14
        if used + cost > budget:
            continue
        chosen_docs.append(doc)
        used += cost
        if used >= budget - 8:
            break
    rng.shuffle(chosen_docs)
    parts = [f"Document {i + 1}:\n{doc}" for i, doc in enumerate(chosen_docs)]
    context = "\n\n".join(parts)
    prompt = make_template(context)
    while _ntok(tokenizer, prompt) > target_tokens and len(chosen_docs) > 1:
        chosen_docs.pop()
        parts = [f"Document {i + 1}:\n{doc}" for i, doc in enumerate(chosen_docs)]
        prompt = make_template("\n\n".join(parts))
    return {
        "id": f"ruler:{task}:{language}:{target_tokens}:{0}",
        "dataset": "ruler",
        "task": task,
        "language": language,
        "target_tokens": target_tokens,
        "answers": record["answers"],
        "prompt": prompt,
        "prompt_tokens": _ntok(tokenizer, prompt),
    }


def generate_items(
    tokenizer: Any,
    *,
    lengths: Sequence[int] = DEFAULT_LENGTHS,
    samples: int = 2,
    tasks: Sequence[str] = DEFAULT_TASKS,
    seed: int = SEED,
    filler_dir: str | Path | None = None,
    squad_path: str | Path = SQUAD_PATH,
) -> list[dict[str, Any]]:
    """Build the full tasks x lengths x samples grid, deterministic per seed."""
    filler_dir = filler_dir or EVAL_ROOT / "data" / "needle_filler"
    filler = load_filler("en", filler_dir)
    para_tokens = [_ntok(tokenizer, "\n\n" + p) for p in filler]
    bank_rng = random.Random(seed ^ 0x52_55_4C_45)
    words = _word_bank(filler, bank_rng)
    keys = _key_bank(words, bank_rng)
    squad: list[dict[str, Any]] = []
    all_docs: list[str] = []
    if "qa_1" in tasks:
        squad = _load_squad(squad_path)
        seen_docs: set[str] = set()
        for record in squad:
            if record["doc"] not in seen_docs:
                seen_docs.add(record["doc"])
                all_docs.append(record["doc"])

    items: list[dict[str, Any]] = []
    for task in tasks:
        for length in lengths:
            for sample in range(samples):
                item_seed = (
                    seed * 1_000_003
                    + zlib.crc32(f"ruler:{task}:{length}:{sample}".encode("utf-8"))
                )
                rng = random.Random(item_seed)
                if task == "niah_single_1":
                    item = _niah_item(
                        task=task, num_k=1, num_v=1, num_q=1,
                        haystack="essay", filler=filler, para_tokens=para_tokens,
                        target_tokens=length, tokenizer=tokenizer, rng=rng, keys=keys,
                    )
                elif task == "niah_multikey_1":
                    item = _niah_item(
                        task=task, num_k=4, num_v=1, num_q=1,
                        haystack="essay", filler=filler, para_tokens=para_tokens,
                        target_tokens=length, tokenizer=tokenizer, rng=rng, keys=keys,
                    )
                elif task == "niah_multikey_2":
                    item = _niah_item(
                        task=task, num_k=1, num_v=1, num_q=1,
                        haystack="needle", filler=filler, para_tokens=para_tokens,
                        target_tokens=length, tokenizer=tokenizer, rng=rng, keys=keys,
                    )
                elif task == "niah_multivalue":
                    item = _niah_item(
                        task=task, num_k=1, num_v=4, num_q=1,
                        haystack="essay", filler=filler, para_tokens=para_tokens,
                        target_tokens=length, tokenizer=tokenizer, rng=rng, keys=keys,
                    )
                elif task == "niah_multiquery":
                    item = _niah_item(
                        task=task, num_k=4, num_v=1, num_q=4,
                        haystack="essay", filler=filler, para_tokens=para_tokens,
                        target_tokens=length, tokenizer=tokenizer, rng=rng, keys=keys,
                    )
                elif task == "vt":
                    item = _vt_item(
                        task=task, target_tokens=length,
                        tokenizer=tokenizer, rng=rng,
                    )
                elif task == "cwe":
                    item = _cwe_item(
                        task=task, target_tokens=length,
                        tokenizer=tokenizer, rng=rng, words=words,
                    )
                elif task == "fwe":
                    item = _fwe_item(
                        task=task, target_tokens=length,
                        tokenizer=tokenizer, rng=rng,
                    )
                elif task == "qa_1":
                    item = _qa_item(
                        task=task, target_tokens=length,
                        tokenizer=tokenizer, rng=rng,
                        squad=squad, all_docs=all_docs,
                    )
                else:
                    raise ValueError(f"unknown RULER task: {task}")
                item["id"] = f"ruler:{task}:{length}:{sample}"
                item["sample"] = sample
                items.append(item)
    return items


def write_items(items: Iterable[dict[str, Any]], path: str | Path) -> Path:
    target = Path(path)
    target.parent.mkdir(parents=True, exist_ok=True)
    with open(target, "w", encoding="utf-8") as handle:
        for item in items:
            handle.write(json.dumps(item, ensure_ascii=False) + "\n")
    return target


def main(argv: Iterable[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Generate RULER-style items")
    parser.add_argument("--model", required=True, help="HF repo id or local path for the tokenizer")
    parser.add_argument("--out", default=str(EVAL_ROOT / "data" / "subsets" / "ruler.jsonl"))
    parser.add_argument("--filler-dir", default=str(EVAL_ROOT / "data" / "needle_filler"))
    parser.add_argument("--squad", default=str(SQUAD_PATH))
    parser.add_argument("--lengths", type=int, nargs="+", default=list(DEFAULT_LENGTHS))
    parser.add_argument("--samples", type=int, default=2)
    parser.add_argument("--tasks", nargs="+", default=list(DEFAULT_TASKS))
    parser.add_argument("--seed", type=int, default=SEED)
    args = parser.parse_args(list(argv) if argv is not None else None)

    from transformers import AutoTokenizer

    tokenizer = MlxTokenizerAdapter(AutoTokenizer.from_pretrained(args.model))
    items = generate_items(
        tokenizer,
        lengths=args.lengths,
        samples=args.samples,
        tasks=args.tasks,
        seed=args.seed,
        filler_dir=args.filler_dir,
        squad_path=args.squad,
    )
    path = write_items(items, args.out)
    print(f"wrote {len(items)} items -> {path}")
    for item in items[:3]:
        print(
            f"  {item['id']} prompt_tokens={item['prompt_tokens']} "
            f"answers={item['answers'][:3]}"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
