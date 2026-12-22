"""LamoMLX quality benchmark (Part A).

The package runs checkpoints with mlx-lm on a Mac, scores every answer with
strict scorers, and writes raw JSONL plus summary tables. Device performance
lives in Part B (Swift, LamoMLX/Diagnostics/PerfBench).
"""

SCORER_VERSION = "1.1.0"
# 1.1.0: multiple choice is scored by the answer letter, not the choice text;
# HAE-RAE prompts end with the letter instruction.
# 1.2.0: needle prompts keep whitespace between the needle, paragraphs and
# question; long-run energy excludes prompt reprocessing; parity uses the
# full stop-token list from generation_config.json.
# 1.3.0: RULER replaces plain needle as the long-context benchmark; MMMLU
# (parallel English and Korean rows) joins the matrix. Prompts and scorers of
# the existing datasets are unchanged, so their 1.2.0 runs stay comparable.
PROTOCOL_VERSION = "1.3.0"
MANIFEST_VERSION = "1.0.0"
SEED = 2027
