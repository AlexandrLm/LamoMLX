"""Summary of `--notebook-eval --generate` results.

    python3 report.py result.jsonl [other.jsonl ...]
"""

import json
import pathlib
import re
import sys

BUNDLE = pathlib.Path(__file__).parent / "bundle.json"
# "Correct" looks for the right words anywhere, so a model that retells whole
# passages passes even with a wrong figure next to the right one. The start of
# the answer shows whether the question itself was answered.
START = 160


def normalized(text):
    text = re.sub(r"\s+", " ", text).replace("ё", "е").lower()
    return re.sub(r"(?<=\d) (?=\d)", "", text)


def answers_at_once(row, answers):
    start = normalized((row.get("answer") or "")[:START])
    return not row.get("refused") and all(
        any(normalized(variant) in start for variant in group) for group in answers[row["id"]])


def share(rows, key="correct"):
    return f"{sum(bool(row.get(key)) for row in rows)}/{len(rows)}"


def report(path):
    with open(path) as file:
        records = [json.loads(line) for line in file if line.strip()]
    questions = json.loads(BUNDLE.read_text())["questions"]
    answers = {question["id"]: question["answer"] for question in questions}
    for config in sorted({record["config"] for record in records}):
        rows = [record for record in records if record["config"] == config]
        answerable = [row for row in rows if row["isAnswerable"]]
        near = [row for row in rows if row["kind"] == "negative"]
        other = [row for row in rows if row["kind"] == "offtopic"]
        print(f"{path} · {config}")
        for top in (1, 3, 5):
            found = sum(1 for row in answerable if row.get("rank") and row["rank"] <= top)
            print(f"  passage in top {top}: {found}/{len(answerable)}")
        print(f"  stopped by the gate though answerable: "
              f"{sum(not row['passedGate'] for row in answerable)}")
        if any("answer" in row for row in rows):
            kinds = sorted({row["kind"] for row in answerable})
            print(f"  correct: {share(answerable)}  ("
                  + ", ".join(f"{kind} {share([r for r in answerable if r['kind'] == kind])}"
                              for kind in kinds) + ")")
            at_once = sum(answers_at_once(row, answers) for row in answerable)
            print(f"  correct in the first {START} characters: {at_once}/{len(answerable)}")
            print(f"  cites the right source: {share(answerable, 'citesEvidence')}")
            print(f"  says 'not found' though answerable: "
                  f"{sum(bool(row.get('refused')) for row in answerable)}")
            print(f"  refuses near-topic questions: {share(near)}, other topics: {share(other)}")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    for name in sys.argv[1:]:
        report(name)
