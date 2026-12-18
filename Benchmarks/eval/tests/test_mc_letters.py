import math

import numpy as np
import pytest

from lamobench.prompts import build_prompt, mc_instruction, mc_letters
from lamobench.run_quality import letter_scores, letter_token_ids


class FakeTokenizer:
    """`A` and ` A` are single tokens; `E` exists only with a leading space."""

    vocab = {"A": 10, " A": 11, "B": 20, " B": 21, "C": 30, "D": 40, " E": 51}

    def encode(self, text, add_special_tokens=False):
        if text in self.vocab:
            return [self.vocab[text]]
        # Unknown text is never a single token.
        return [98, 99]


def test_letter_token_ids_collects_single_token_spellings():
    tokenizer = FakeTokenizer()
    assert letter_token_ids(tokenizer, "A") == [10, 11]
    assert letter_token_ids(tokenizer, "C") == [30]
    assert letter_token_ids(tokenizer, "E") == [51]


def test_letter_token_ids_rejects_multi_token_letter():
    with pytest.raises(ValueError):
        letter_token_ids(FakeTokenizer(), "Z")


def test_letter_scores_add_probabilities_of_spellings():
    log_probs = np.full(100, -50.0)
    log_probs[10] = math.log(0.2)  # "A"
    log_probs[11] = math.log(0.3)  # " A"
    log_probs[20] = math.log(0.4)  # "B"
    scores = letter_scores(log_probs, [[10, 11], [20]])
    assert scores[0] == pytest.approx(math.log(0.5))
    assert scores[1] == pytest.approx(math.log(0.4))
    # "A" wins only because both spellings count.
    assert scores[0] > scores[1]


def test_letter_scores_reject_shared_token():
    with pytest.raises(ValueError):
        letter_scores(np.zeros(10), [[1, 2], [2]])


def test_score_ignores_choice_text_length():
    # The old full-text scoring summed per-token log-probs, so a 1-token
    # choice beat a 10-token one. Letter scoring sees one token per choice.
    prompt = build_prompt(
        "mmlu",
        {"question": "Q", "choices": ["x", "a much longer correct answer"]},
    )
    assert prompt.endswith("Answer with a single letter (A, B, C, or D).")
    assert mc_letters("mmlu", {"choices": ["a", "b", "c", "d"]}) == "ABCD"


def test_mc_instruction_matches_choice_count():
    assert mc_instruction(4) == "Answer with a single letter (A, B, C, or D)."
    assert mc_instruction(5) == "Answer with a single letter (A, B, C, D, or E)."


def test_hae_rae_prompt_drops_marker_and_asks_for_letter():
    item = {
        "question": "### 선택지: \n(A) 고분\n(B) 고인돌\n(C) 돌무덤\n(D) 돌기와집\n(E) 굴식돌방\n\n### 정답:",
        "options": "['고분', '고인돌', '돌무덤', '돌기와집', '굴식돌방']",
    }
    prompt = build_prompt("hae-rae", item)
    assert "### 정답:" not in prompt
    assert "(E) 굴식돌방" in prompt
    assert prompt.endswith("Answer with a single letter (A, B, C, D, or E).")
    assert mc_letters("hae-rae", item) == "ABCDE"


def test_letter_mass_is_total_probability():
    from lamobench.run_quality import letter_mass

    scores = [math.log(0.5), math.log(0.25), math.log(0.05)]
    assert letter_mass(scores) == pytest.approx(0.8)
