from lamobench.scorers import (
    CORRECT,
    FORMAT_ERROR,
    WRONG,
    normalize_number,
    normalize_text,
    score_gsm8k,
    score_ifeval,
    score_legacy,
    score_mc_generation,
    score_mc_loglikelihood,
    score_needle,
)


def test_normalize_text_keeps_any_script():
    assert normalize_text("정답은 (B)입니다") == "정답은 b 입니다"
    assert normalize_text("Ответ: 18!") == "ответ 18"
    assert normalize_text("مرحبا بالعالم") == "مرحبا بالعالم"
    assert normalize_text("") == ""


def test_normalize_number_formats():
    assert normalize_number("1 800") == 1800
    assert normalize_number("1,800") == 1800
    assert normalize_number("1800.0") == 1800
    assert normalize_number("$18.00") == 18
    assert normalize_number("−5") == -5
    assert normalize_number("abc") is None


def test_gsm8k_accepts_number_formats():
    for answer in ("1 800", "1,800", "1800.0", "$1800.00"):
        result = score_gsm8k(f"Step by step.\nAnswer: {answer}", "#### 1800")
        assert result["status"] == CORRECT, answer


def test_gsm8k_requires_answer_line():
    result = score_gsm8k("The answer is 18.", "#### 18")
    assert result["status"] == FORMAT_ERROR


def test_gsm8k_answer_line_without_number_is_format_error():
    result = score_gsm8k("Answer: eighteen", "#### 18")
    assert result["status"] == FORMAT_ERROR


def test_gsm8k_comma_with_space_is_format_error():
    # `3, 4` is a list of two numbers, not 34.
    assert normalize_number("3, 4") is None
    result = score_gsm8k("Answer: 3, 4", "#### 34")
    assert result["status"] == FORMAT_ERROR


def test_gsm8k_wrong_number():
    result = score_gsm8k("Answer: 17", "#### 18")
    assert result["status"] == WRONG
    assert result["extracted"] == "17"


def test_gsm8k_uses_last_answer_line():
    result = score_gsm8k("Answer: 17\nWait.\nAnswer: 18", "#### 18")
    assert result["status"] == CORRECT


def test_mc_generation_letter_in_parentheses():
    assert score_mc_generation("(B)", "B")["status"] == CORRECT
    assert score_mc_generation("B.", "B")["status"] == CORRECT
    assert score_mc_generation("B) because", "B")["status"] == CORRECT


def test_mc_generation_prose_is_format_error():
    result = score_mc_generation("The answer is B", "B")
    assert result["status"] == FORMAT_ERROR
    result = score_mc_generation("정답은 (B)입니다", "B")
    assert result["status"] == FORMAT_ERROR


def test_mc_generation_wrong_letter():
    result = score_mc_generation("C", "B")
    assert result["status"] == WRONG
    assert result["extracted"] == "C"


def test_mc_loglikelihood():
    assert score_mc_loglikelihood([-2.0, -0.1, -3.0, -4.0], 1)["status"] == CORRECT
    assert score_mc_loglikelihood([-0.1, -2.0, -3.0, -4.0], 1)["status"] == WRONG


def test_needle_exact_code():
    assert score_needle("The code is K7-QX-42.", "K7-QX-42")["status"] == CORRECT
    assert score_needle("K7-QX-420", "K7-QX-42")["status"] == WRONG
    assert score_needle("", "K7-QX-42")["status"] == FORMAT_ERROR


def test_legacy_oneof_does_not_accept_any_word():
    task = {"check": {"type": "oneOf", "options": ["нет"]}}
    assert score_legacy("Нет, не следует", task)["status"] == CORRECT
    assert score_legacy("да, но нет", task)["status"] == WRONG


def test_legacy_json_in_code_fence():
    task = {
        "check": {
            "type": "jsonStrict",
            "fields": {"name": "Иван", "age": "34"},
        }
    }
    fenced = '```json\n{"name": "Иван", "age": 34}\n```'
    assert score_legacy(fenced, task)["status"] == CORRECT
    prose = 'Вот JSON: {"name": "Иван", "age": 34}'
    assert score_legacy(prose, task)["status"] == WRONG


def test_ifeval_official_checker():
    item = {
        "key": 1,
        "prompt": "Write a sentence without commas.",
        "instruction_id_list": ["punctuation:no_comma"],
        "kwargs": [{}],
    }
    assert score_ifeval("Hello world", item)["status"] == CORRECT
    assert score_ifeval("Hello, world", item)["status"] == WRONG
