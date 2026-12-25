# Notebook questions

199 questions about ten invented documents, asked through the app's own
pipeline. They answer three things: does search find the passage, does the gate
stop questions about something else, and does the model answer from the sources.

The documents are invented on purpose. A model cannot know the answers from
training, so a right answer came from the source.

| Kind | Questions | What it checks |
| :-- | --: | :-- |
| `fact` | 49 | A fact in the words of the document |
| `paraphrase` | 45 | The same in other words |
| `cross` | 9 | A question in one language, the document in the other |
| `followup` | 13 | A short question that needs the previous one |
| `shift` | 6 | A new subject right after another question |
| `list` | 12 | Every item of something: people, codes, rules |
| `compare` | 8 | Two years, two parties, two kinds |
| `trap` | 10 | One fact in the words of an overview: "the main result", "in short" |
| `table` | 4 | A cell of a table |
| `negative` | 35 | Close to the topic, but the sources have no answer |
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

The right passage among the first 1, 3 and 5 of the first 112 answerable
questions (December 23, 2026):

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

December 25, 2026, Release build on a Mac, no reranker, before and after the
search was reworked. One script counted both versions.

| | LFM3-1.7B 4-bit, EmbeddingGemma | LFM3-1.7B 4-bit, system vectors | Qwen3.5-2B 4-bit, EmbeddingGemma |
| :-- | --: | --: | --: |
| Correct, of 156 | 133 → **144** | 119 → **134** | 135 → **140** |
| … lists, of 12 | 5 → 10 | 6 → 8 | 8 → 8 |
| … comparisons, of 8 | 6 → 8 | 6 → 8 | 6 → 8 |
| … facts in the words of an overview, of 10 | 4 → 9 | 5 → 8 | 8 → 10 |
| … another language, of 9 | 7 → 8 | 0 → 8 | 6 → 7 |
| The passage is in the prompt | 141 → 154 | 128 → 145 | 146 → 152 |
| Cites the right document | 149 → 153 | 133 → 149 | 141 → 141 |
| Says "not in the sources" though it is | 12 → 8 | 25 → 13 | 5 → 5 |
| Refuses off-topic questions, of 8 | 8 → 8 | 8 → 8 | 8 → 8 |
| Seconds per answer, median | 1.7 → 1.3 | 1.6 → 1.2 | 0.7 → 0.8 |
| Seconds per answer, slowest tenth | 24.1 → 2.7 | 5.7 → 2.1 | 2.8 → 1.6 |

Near-topic questions, 35 asked three times each, EmbeddingGemma: LFM3-1.7B
refuses 88 → 92 of 105, Qwen3.5-2B 57 → 61. Ask them several times: one run of
35 differs from the next by up to six.

Sampling is random: the same model differs by two or three questions between
runs. The weak point is still the near-topic question. Qwen3.5-2B answers four
in ten of them with something related instead of saying that the sources have no
answer.

"Correct" looks for the right words anywhere in the answer. A model that
retells whole passages passes even with a wrong figure beside the right one, so
the start of the answer is counted separately. Read a sample of answers before
trusting a difference of a few questions.

## What we learned from it

**Dropped: naming the words of the question that the documents never use**
(LFM3-1.7B 4-bit). The model then looked for the word itself and refused
paraphrased questions: 32 of 45 right instead of 42, with nothing gained on
near-topic questions.

**Fixed: overviews from summaries only for whole documents.** "The main
achievement of 2023" or "in short, what power does it have" went to the section
summaries, where the figure is not. Lists and comparisons did too.

**Fixed: a question in one language, the document in another.** Without
EmbeddingGemma the search is by words, so it found nothing. The model now
translates the question when its words are not in the sources.

**Fixed: the marker as a word.** Small models write "[1] says", "in [2]". The
verifier moves markers to the end of the sentence and left "in , the pump":
18 of 199 answers of LFM3-1.7B, now none.

**Dropped: "Say so if the passages do not contain the answer"** as an extra line of the
prompt for ordinary questions (Qwen3.5-2B 4-bit). Near-topic refusals rose from
16 to 19 of 25, but correct answers fell from 101 to 94 of 112, and refusals of
answerable questions rose from 3 to 12. A notebook that denies what is in the
source is worse than one that answers beside the question, and the citation
shows the reader what the answer rests on.

**Fixed: the document's title twice in the passage label** ("Report · Report › Staff").
LFM3-1.7B copied such labels into 31 of 145 answers. With the title given once
it did so in 2, and answered at once in 99 questions instead of 91.
