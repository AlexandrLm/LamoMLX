# Notebook questions

145 questions about ten invented documents, asked through the app's own
pipeline. They answer three things: does search find the passage, does the gate
stop questions about something else, and does the model answer from the sources.

The documents are invented on purpose. A model cannot know the answers from
training, so a right answer came from the source.

| Kind | Questions | What it checks |
| :-- | --: | :-- |
| `fact` | 49 | A fact in the words of the document |
| `paraphrase` | 45 | The same in other words |
| `cross` | 9 | A question in one language, the document in the other |
| `followup` | 5 | A short question that needs the previous one |
| `table` | 4 | A cell of a table |
| `negative` | 25 | Close to the topic, but the sources have no answer |
| `offtopic` | 8 | About something else entirely |

Two of the documents are reports of the same company for different years, so a
similar passage with the wrong figure is always near.

## Running

```bash
python3 questions.py          # check the evidence against the documents, write bundle.json
LamoMLX.app/Contents/MacOS/LamoMLX --notebook-eval - --configs fts,system,gemma,gemma+rerank \
  --out search.jsonl < bundle.json                       # search only, no chat model
LamoMLX.app/Contents/MacOS/LamoMLX --notebook-eval - --configs gemma+rerank --generate \
  -selectedModelVariantID mlx-community/Qwen3.5-2B-4bit \
  --out answers.jsonl < bundle.json                      # and the answers
python3 report.py answers.jsonl
```

Use a Release build. `--shard 1/3` splits the questions between processes.
Models are not downloaded unless you pass `--download`.

## Search

The right passage among the first 1, 3 and 5 of 112 answerable questions
(December 23, 2026):

| Configuration | Top 1 | Top 3 | Top 5 |
| :-- | --: | --: | --: |
| EmbeddingGemma + full text | 84.8 % | 95.5 % | 99.1 % |
| The same + reranker, weight 0.5 (default) | 91.1 % | 97.3 % | 98.2 % |

The weight of the reranker in the merged order, in questions of 112:

| Weight | Top 1 | Top 3 | Top 5 |
| --: | --: | --: | --: |
| 0.4 | 102 | 108 | 110 |
| **0.5** | **102** | **109** | **110** |
| 0.6 | 103 | 108 | 109 |
| 0.75 | 100 | 105 | 105 |
| 1.0 (reranker alone) | 88 | 92 | 92 |

The reranker is good at choosing between close passages and bad at being the
only judge.

## The gate

`RelevanceGate` decides whether to ask the model at all.

| | EmbeddingGemma | Without it |
| :-- | --: | --: |
| Answerable questions stopped by mistake | 0 of 112 | 3 of 112 |
| Off-topic questions let through | 0 of 8 | 0 of 8 |
| Near-topic questions let through | 25 of 25 | 23 of 25 |

Unrelated questions reach a cosine of 0.608 with EmbeddingGemma and answerable
ones start at 0.630, so the threshold is 0.61. Near-topic questions are inside
the range of answerable ones: no threshold separates them, and refusing is the
model's job.

## Answers

December 23, 2026, EmbeddingGemma and the reranker, Release build on a Mac:

| | Qwen3.5-2B 4-bit | LFM3-1.7B 6-bit | LFM3-1.7B 4-bit |
| :-- | --: | --: | --: |
| Correct | 99 of 112 | 109 of 112 | 105 of 112 |
| Correct in the first 160 characters | 96 | 99 | 94 |
| Cites the right document | 100 | 110 | 108 |
| Says "not in the sources" though it is | 3 | 1 | 5 |
| Refuses near-topic questions | 12 of 25 | 16 of 25 | 15 of 25 |
| Refuses off-topic questions | 8 of 8 | 8 of 8 | 8 of 8 |

Sampling is random: the same model differs by two or three questions between
runs. The weak point of all three is the near-topic question. They answer about
a third to a half of them with something related instead of saying that the
sources have no answer.

"Correct" looks for the right words anywhere in the answer. A model that
retells whole passages passes even with a wrong figure beside the right one, so
the start of the answer is counted separately. Read a sample of answers before
trusting a difference of a few questions.

## What we learned from it

**Dropped: "Say so if the passages do not contain the answer"** as an extra line of the
prompt for ordinary questions (Qwen3.5-2B 4-bit). Near-topic refusals rose from
16 to 19 of 25, but correct answers fell from 101 to 94 of 112, and refusals of
answerable questions rose from 3 to 12. A notebook that denies what is in the
source is worse than one that answers beside the question, and the citation
shows the reader what the answer rests on.

**Fixed: the document's title twice in the passage label** ("Report · Report › Staff").
LFM3-1.7B copied such labels into 31 of 145 answers. With the title given once
it did so in 2, and answered at once in 99 questions instead of 91.
