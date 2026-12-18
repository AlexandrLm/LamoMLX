"""Prompt templates per dataset.

Prompts are plain user messages. The model's official chat template is applied
by the runner, with `enable_thinking=False` and no system message, so the
prompt text is the only thing that differs between models.
"""

from __future__ import annotations

from .scorers import parse_options

LETTERS = "ABCDEFGH"

GSM8K_INSTRUCTION = (
    "Solve the problem step by step. End with a final line in the form "
    "`Answer: <number>`."
)

MC_INSTRUCTION = "Answer with a single letter (A, B, C, or D)."

# Prefilled start of the assistant turn for log-likelihood scoring. Even with
# thinking disabled, LFM3 starts with "We need to ..." (p ~ 0.95), so the
# letter is scored right after this prefix. Measured on 40 items each with
# LFM3-1.7B int4: letters get 0.94-1.00 of the probability mass after
# "Answer: (", 0.16-0.81 after "Answer:" and 0.02-0.32 after "The answer is".
MC_ANSWER_PREFIX = "Answer: ("

# HAE-RAE queries end with this marker. In a chat prompt the assistant turn is
# the answer, so the marker is dropped and the letter instruction follows.
HAE_RAE_ANSWER_MARKER = "### 정답:"


def mc_instruction(n_choices: int) -> str:
    """`Answer with a single letter (A, B, C, or D).` for any number of choices."""
    letters = list(LETTERS[:n_choices])
    if len(letters) < 2:
        raise ValueError(f"need at least 2 choices, got {n_choices}")
    listed = ", ".join(letters[:-1]) + f", or {letters[-1]}"
    return f"Answer with a single letter ({listed})."


def _format_choices(choices: list[str]) -> str:
    return "\n".join(f"{LETTERS[i]}. {choice}" for i, choice in enumerate(choices))


def build_prompt(dataset: str, item: dict, mode: str = "generation") -> str:
    """Build the user message for one item."""
    if dataset == "gsm8k":
        return f"{GSM8K_INSTRUCTION}\n\nProblem: {item['question']}"

    if dataset in ("mmlu", "kmmlu"):
        choices = item["choices"]
        return (
            f"{item['question']}\n\n{_format_choices(choices)}\n\n{MC_INSTRUCTION}"
        )

    if dataset == "hae-rae":
        # The query already lists the options as `(A) ...` inside the text.
        question = item["question"].rstrip()
        if question.endswith(HAE_RAE_ANSWER_MARKER):
            question = question[: -len(HAE_RAE_ANSWER_MARKER)].rstrip()
        n_choices = len(parse_options(item.get("options")))
        return f"{question}\n\n{mc_instruction(n_choices)}"

    if dataset == "ifeval":
        return item["prompt"]

    if dataset == "needle":
        return item["prompt"]

    if dataset == "legacy":
        return item["prompt"]

    raise ValueError(f"unknown dataset: {dataset}")


def mc_letters(dataset: str, item: dict) -> str:
    """Answer letters for log-likelihood scoring, one per choice (`ABCD`)."""
    if dataset in ("mmlu", "kmmlu"):
        return LETTERS[: len(item["choices"])]
    if dataset == "hae-rae":
        return LETTERS[: len(parse_options(item.get("options")))]
    raise ValueError(f"dataset has no choices: {dataset}")


def chat_messages(prompt: str) -> list[dict[str, str]]:
    """One user message, no system message."""
    return [{"role": "user", "content": prompt}]
