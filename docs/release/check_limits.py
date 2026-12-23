"""Checks the App Store texts against the limits of App Store Connect."""

import pathlib
import re
import sys

LIMITS = {
    "Название": 30, "Name": 30, "Подзаголовок": 30, "Subtitle": 30,
    "Рекламный текст": 170, "Promotional text": 170,
    "Ключевые слова": 100, "Keywords": 100, "Описание": 4000, "Description": 4000,
}

text = (pathlib.Path(__file__).parent / "APP_STORE.md").read_text(encoding="utf-8")
too_long = False
for title, body in re.findall(r"^### (.+?)\n(.+?)(?=^##|\Z)", text, re.M | re.S):
    if title in LIMITS:
        size = len(body.strip())
        too_long |= size > LIMITS[title]
        print(f"{'TOO LONG' if size > LIMITS[title] else 'ok':8} {title}: {size}/{LIMITS[title]}")
sys.exit(too_long)
