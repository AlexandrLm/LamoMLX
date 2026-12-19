#!/usr/bin/env python3
"""Build styled self-contained HTML files from the benchmark Markdown sources.

Reads `Benchmarks/REPORT.md` and `Benchmarks/SUMMARY.md`, embeds plots as
base64 PNG, and writes `report.html` and `summary.html` next to this script.
Only the Python standard library is required.

Usage:
    python3 Benchmarks/build_report.py
"""

from __future__ import annotations

import base64
import html
import re
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parent

KPI_CARDS = [
    (
        "8-bit · 6-bit",
        "No significant loss",
        "Every dataset is within 2.4 pp of BF16; all paired p ≥ 0.38.",
    ),
    (
        "5-bit",
        "GSM8K −7.2 pp",
        "First significant drop (p = 0.004); IFEval, MMLU and KMMLU stay flat.",
    ),
    (
        "Ordinary 4-bit",
        "IFEval −8.8 · KMMLU −5.7 pp",
        "Also GSM8K −6.4 pp; OptiQ 4-bit keeps IFEval and KMMLU.",
    ),
    (
        "Peak memory, 8192 tokens",
        "3.7 → 1.8 GB",
        "2.1× less MLX memory at 4-bit; prefill stays at 1.5–1.8k tok/s.",
    ),
]


def slugify(text: str) -> str:
    slug = re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")
    return slug or "section"


def inline(text: str) -> str:
    """Convert inline Markdown (code, bold, links, italics) to safe HTML."""
    out: list[str] = []
    for part in re.split(r"(`[^`]*`)", text):
        if len(part) >= 2 and part.startswith("`") and part.endswith("`"):
            out.append(f"<code>{html.escape(part[1:-1])}</code>")
            continue
        piece = html.escape(part)
        piece = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", piece)
        piece = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", r'<a href="\2">\1</a>', piece)
        piece = re.sub(
            r"(?<!\*)\*(?!\*)([^*\n]+?)(?<!\*)\*(?!\*)", r"<em>\1</em>", piece
        )
        out.append(piece)
    return "".join(out)


@dataclass
class Block:
    kind: str  # "h2", "h3", "html"
    text: str = ""
    anchor: str = ""
    html: str = ""


@dataclass
class Document:
    title: str
    subtitle: str
    meta_parts: list[str]
    blocks: list[Block] = field(default_factory=list)


def _image_data(path: Path) -> str:
    encoded = base64.b64encode(path.read_bytes()).decode("ascii")
    return f"data:image/png;base64,{encoded}"


def _render_figure(alt: str, rel_path: str, caption: str | None, base_dir: Path) -> str:
    image_path = (base_dir / rel_path).resolve()
    if not image_path.exists():
        raise FileNotFoundError(f"Plot not found: {image_path}")
    source = _image_data(image_path)
    cap = f"<figcaption>{inline(caption)}</figcaption>" if caption else ""
    return (
        f'<figure class="figure"><img src="{source}" alt="{html.escape(alt)}">'
        f"{cap}</figure>"
    )


def _render_table(raw_rows: list[str]) -> str:
    rows = [
        [cell.strip() for cell in line.strip().strip("|").split("|")]
        for line in raw_rows
    ]
    if len(rows) < 2:
        return ""
    aligns: list[str] = []
    for cell in rows[1]:
        left = cell.startswith(":")
        right = cell.endswith(":")
        if left and right:
            aligns.append("center")
        elif right:
            aligns.append("right")
        else:
            aligns.append("left")
    header = rows[0]
    body = rows[2:]
    out = ['<div class="table-wrap"><table><thead><tr>']
    for index, cell in enumerate(header):
        align = aligns[index] if index < len(aligns) else "left"
        out.append(f'<th style="text-align:{align}">{inline(cell)}</th>')
    out.append("</tr></thead><tbody>")
    for row in body:
        out.append("<tr>")
        for index, cell in enumerate(row):
            align = aligns[index] if index < len(aligns) else "left"
            out.append(f'<td style="text-align:{align}">{inline(cell)}</td>')
        out.append("</tr>")
    out.append("</tbody></table></div>")
    return "".join(out)


def parse_markdown(path: Path) -> Document:
    lines = path.read_text(encoding="utf-8").splitlines()
    title = ""
    subtitle = ""
    meta_parts: list[str] = []
    body_start = 0
    for index, line in enumerate(lines):
        if line.startswith("# "):
            title = line[2:].strip()
            body_start = index + 1
            break
    for index in range(body_start, len(lines)):
        stripped = lines[index].strip()
        if not stripped:
            body_start = index + 1
            continue
        if stripped.startswith("*") and stripped.endswith("*") and not stripped.startswith("**"):
            meta_parts = [p.strip() for p in stripped.strip("*").split(" · ")]
            body_start = index + 1
        break

    document = Document(title=title, subtitle=subtitle, meta_parts=meta_parts)
    pending_figure: tuple[str, str] | None = None
    paragraph: list[str] = []
    base_dir = path.parent

    def flush_paragraph() -> None:
        nonlocal pending_figure
        text = " ".join(paragraph).strip()
        paragraph.clear()
        if not text:
            return
        if pending_figure is not None and text.startswith("Figure "):
            alt, rel = pending_figure
            pending_figure = None
            document.blocks.append(
                Block("html", html=_render_figure(alt, rel, text, base_dir))
            )
            return
        if pending_figure is not None:
            alt, rel = pending_figure
            pending_figure = None
            document.blocks.append(
                Block("html", html=_render_figure(alt, rel, None, base_dir))
            )
        document.blocks.append(Block("html", html=f"<p>{inline(text)}</p>"))

    index = body_start
    while index < len(lines):
        line = lines[index]
        stripped = line.strip()
        if not stripped:
            flush_paragraph()
            index += 1
            continue
        image_match = re.match(r"!\[(.*?)\]\((.*?)\)$", stripped)
        if image_match:
            flush_paragraph()
            pending_figure = (image_match.group(1), image_match.group(2))
            index += 1
            continue
        if stripped.startswith("## "):
            flush_paragraph()
            text = stripped[3:].strip()
            document.blocks.append(
                Block("h2", text=text, anchor=slugify(text))
            )
            index += 1
            continue
        if stripped.startswith("### "):
            flush_paragraph()
            text = stripped[4:].strip()
            document.blocks.append(
                Block("h3", text=text, anchor=slugify(text))
            )
            index += 1
            continue
        if stripped.startswith("|"):
            flush_paragraph()
            table_lines: list[str] = []
            while index < len(lines) and lines[index].strip().startswith("|"):
                table_lines.append(lines[index].strip())
                index += 1
            document.blocks.append(Block("html", html=_render_table(table_lines)))
            continue
        if stripped.startswith("- "):
            flush_paragraph()
            items: list[str] = []
            while index < len(lines) and lines[index].strip().startswith("- "):
                items.append(lines[index].strip()[2:].strip())
                index += 1
            body = "".join(f"<li>{inline(item)}</li>" for item in items)
            document.blocks.append(Block("html", html=f"<ul>{body}</ul>"))
            continue
        paragraph.append(stripped)
        index += 1
    flush_paragraph()
    if pending_figure is not None:
        alt, rel = pending_figure
        document.blocks.append(
            Block("html", html=_render_figure(alt, rel, None, base_dir))
        )
    return document


def group_sections(document: Document) -> tuple[list[dict], list[dict]]:
    """Group blocks into h2 sections with nested h3 entries."""
    sections: list[dict] = []
    current: dict | None = None
    for block in document.blocks:
        if block.kind == "h2":
            current = {
                "title": block.text,
                "anchor": block.anchor,
                "html": "",
                "subs": [],
            }
            sections.append(current)
        elif block.kind == "h3":
            if current is None:
                current = {"title": "", "anchor": "top", "html": "", "subs": []}
                sections.append(current)
            current["subs"].append((block.text, block.anchor))
            current["html"] += (
                f'<h3 id="{block.anchor}">{inline(block.text)}</h3>'
            )
        else:
            if current is None:
                current = {"title": "", "anchor": "top", "html": "", "subs": []}
                sections.append(current)
            current["html"] += block.html
    # Pull inline heading HTML into the section body.
    for section in sections:
        section["title_html"] = inline(section["title"])
    return sections, []


def cards_html(compact: bool = False) -> str:
    cards = []
    for kicker, value, detail in KPI_CARDS:
        cards.append(
            '<div class="card">'
            f'<div class="card-k">{html.escape(kicker)}</div>'
            f'<div class="card-v">{html.escape(value)}</div>'
            f'<div class="card-d">{html.escape(detail)}</div>'
            "</div>"
        )
    cls = "cards compact" if compact else "cards"
    return f'<div class="{cls}">' + "".join(cards) + "</div>"


REPORT_CSS = """
@page { size: A4; margin: 15mm 16mm 15mm 16mm; }
:root {
  --ink: #1a1d23; --muted: #5b6270; --accent: #1f3a68;
  --rule: #c9d1de; --soft: #f4f6fa; --soft2: #eef2f8;
  --serif: "Charter", "Georgia", "Times New Roman", serif;
  --sans: "Helvetica Neue", Helvetica, Arial, sans-serif;
}
* { box-sizing: border-box; }
html { -webkit-print-color-adjust: exact; print-color-adjust: exact; }
body {
  margin: 0; background: #f3f5f9; color: var(--ink);
  font-family: var(--serif); font-size: 10.4pt; line-height: 1.56;
}
a { color: var(--accent); text-decoration: none; border-bottom: 0.5pt solid #b8c4d8; }
.page { max-width: 900px; margin: 0 auto; background: #fff; padding: 46px 58px 58px; }
.hero { border-top: 4pt solid var(--accent); padding-top: 22px; margin-bottom: 6px; }
.kicker {
  font-family: var(--sans); font-size: 8.6pt; font-weight: 700;
  letter-spacing: 1.5pt; text-transform: uppercase; color: var(--accent);
}
h1 {
  font-family: var(--serif); font-size: 31pt; line-height: 1.12;
  margin: 10px 0 4px; color: var(--accent); letter-spacing: -0.2pt;
}
.subtitle { font-size: 15pt; line-height: 1.3; color: #34425a; margin: 0 0 14px; }
.pills { display: flex; flex-wrap: wrap; gap: 6px; margin: 0 0 18px; }
.pill {
  font-family: var(--sans); font-size: 8pt; color: var(--muted);
  background: var(--soft); border: 0.6pt solid #d7deea;
  border-radius: 999px; padding: 3px 9px;
}
.cards { display: grid; grid-template-columns: repeat(4, 1fr); gap: 9px; margin: 0 0 22px; }
.card {
  background: var(--soft); border-left: 2.4pt solid var(--accent);
  border-radius: 3px; padding: 9px 10px 10px;
  break-inside: avoid;
}
.card-k {
  font-family: var(--sans); font-size: 7.1pt; font-weight: 700;
  letter-spacing: 0.6pt; text-transform: uppercase; color: var(--muted);
}
.card-v {
  font-family: var(--sans); font-size: 11.4pt; font-weight: 700;
  color: var(--accent); line-height: 1.2; margin: 3px 0 3px;
}
.card-d { font-family: var(--sans); font-size: 7.4pt; line-height: 1.35; color: #44506a; }
.doc-links {
  display: flex; gap: 14px; font-family: var(--sans); font-size: 8.4pt;
  margin: 0 0 4px;
}
section.section { margin-top: 24px; }
.abstract {
  background: var(--soft2); border-radius: 4px; padding: 16px 20px 18px;
  margin-top: 22px;
}
.abstract h2 { margin-top: 0; border-bottom: none; padding-bottom: 0; }
.abstract p { font-size: 10.2pt; }
h2 {
  font-family: var(--sans); font-size: 10.4pt; font-weight: 700;
  letter-spacing: 1.25pt; text-transform: uppercase; color: var(--accent);
  border-bottom: 0.8pt solid var(--rule); padding-bottom: 4px;
  margin: 27px 0 11px; break-after: avoid;
}
h3 {
  font-family: var(--sans); font-size: 10.2pt; font-weight: 700;
  color: var(--accent); margin: 17px 0 6px; break-after: avoid;
}
p { margin: 0 0 8px; text-align: justify; hyphens: auto; }
ul { margin: 2px 0 10px; padding-left: 16px; }
li { margin: 0 0 4px; }
li::marker { color: var(--accent); }
strong { font-weight: 700; }
code {
  font-family: "SF Mono", "Menlo", "Consolas", monospace; font-size: 8.7pt;
  background: var(--soft); padding: 1px 3px; border-radius: 2px;
  overflow-wrap: break-word;
}
.toc {
  background: #fff; border: 0.7pt solid var(--rule); border-radius: 4px;
  padding: 14px 18px 12px; margin: 22px 0 4px;
}
.toc-title {
  font-family: var(--sans); font-size: 9pt; font-weight: 700;
  letter-spacing: 1.2pt; text-transform: uppercase; color: var(--accent);
  margin: 0 0 6px;
}
.toc ol { margin: 0; padding: 0; list-style: none; columns: 2; column-gap: 24px; }
.toc li { margin: 0 0 2.6px; font-family: var(--sans); font-size: 8.4pt; break-inside: avoid; }
.toc li.lvl2 { padding-left: 12px; color: var(--muted); font-size: 8pt; }
.toc a { border-bottom: none; color: var(--ink); }
.toc li.lvl2 a { color: var(--muted); }
.table-wrap { margin: 10px 0 14px; overflow-x: auto; break-inside: avoid; }
table {
  width: 100%; border-collapse: collapse; font-family: var(--sans);
  font-size: 7.9pt; line-height: 1.35;
}
thead th {
  background: var(--accent); color: #fff; font-weight: 600;
  padding: 5px 6px; vertical-align: bottom;
}
thead th code { background: rgba(255, 255, 255, 0.18); color: #fff; }
tbody td { padding: 4px 6px; border-bottom: 0.5pt solid #dde3ed; }
tbody tr:nth-child(even) td { background: #f6f8fb; }
tbody tr { break-inside: avoid; }
.figure { margin: 16px 0 18px; text-align: center; break-inside: avoid; }
.figure img { max-width: 100%; height: auto; border: 0.5pt solid #e1e6ef; border-radius: 3px; }
figcaption {
  font-family: var(--sans); font-size: 8.2pt; line-height: 1.4;
  color: var(--muted); margin-top: 7px; text-align: left;
}
figcaption em { font-style: normal; }
@media print {
  body { background: #fff; font-size: 9.9pt; }
  .page { max-width: none; padding: 0; }
  .doc-links { display: none; }
  .abstract { break-inside: avoid; }
  h1 { font-size: 27pt; }
  table { font-size: 7.4pt; }
  .toc { break-inside: avoid; }
  .figure img { border: none; }
  section.page-break { break-before: page; }
}
@media (max-width: 760px) {
  .page { padding: 24px 18px; }
  .cards { grid-template-columns: repeat(2, 1fr); }
}
"""

SUMMARY_CSS = """
@page { size: A4; margin: 11mm 12mm 10mm 12mm; }
:root {
  --ink: #1a1d23; --muted: #5b6270; --accent: #1f3a68;
  --rule: #c9d1de; --soft: #f4f6fa; --soft2: #eef2f8;
  --serif: "Charter", "Georgia", "Times New Roman", serif;
  --sans: "Helvetica Neue", Helvetica, Arial, sans-serif;
}
* { box-sizing: border-box; }
html { -webkit-print-color-adjust: exact; print-color-adjust: exact; }
body {
  margin: 0; background: #f3f5f9; color: var(--ink);
  font-family: var(--serif); font-size: 9.1pt; line-height: 1.4;
}
a { color: var(--accent); text-decoration: none; border-bottom: 0.5pt solid #b8c4d8; }
.page { max-width: 860px; margin: 0 auto; background: #fff; padding: 22px 26px 24px; }
.hero { border-top: 3.6pt solid var(--accent); padding-top: 11px; margin-bottom: 9px; }
.kicker {
  font-family: var(--sans); font-size: 7.6pt; font-weight: 700;
  letter-spacing: 1.3pt; text-transform: uppercase; color: var(--accent);
}
h1 {
  font-family: var(--serif); font-size: 21pt; line-height: 1.1;
  margin: 4px 0 3px; color: var(--accent);
}
.lead { font-family: var(--sans); font-size: 8.4pt; color: var(--muted); margin: 0 0 7px; }
.cards { display: grid; grid-template-columns: repeat(4, 1fr); gap: 7px; margin: 7px 0 11px; }
.card {
  background: var(--soft); border-left: 2.2pt solid var(--accent);
  border-radius: 3px; padding: 7px 8px 8px; break-inside: avoid;
}
.card-k {
  font-family: var(--sans); font-size: 6.5pt; font-weight: 700;
  letter-spacing: 0.5pt; text-transform: uppercase; color: var(--muted);
}
.card-v {
  font-family: var(--sans); font-size: 9.8pt; font-weight: 700;
  color: var(--accent); line-height: 1.18; margin: 2px 0;
}
.card-d { font-family: var(--sans); font-size: 6.8pt; line-height: 1.3; color: #44506a; }
h2 {
  font-family: var(--sans); font-size: 8.6pt; font-weight: 700;
  letter-spacing: 1.1pt; text-transform: uppercase; color: var(--accent);
  border-bottom: 0.7pt solid var(--rule); padding-bottom: 2px;
  margin: 11px 0 5px; break-after: avoid;
}
p { margin: 0 0 5px; text-align: justify; hyphens: auto; }
ul { margin: 1px 0 6px; padding-left: 14px; }
li { margin: 0 0 2.4px; }
li::marker { color: var(--accent); }
strong { font-weight: 700; }
code { font-family: "SF Mono", Menlo, monospace; font-size: 8pt; background: var(--soft); padding: 0 2px; }
.table-wrap { margin: 5px 0 8px; break-inside: avoid; }
table { width: 100%; border-collapse: collapse; font-family: var(--sans); font-size: 7.4pt; line-height: 1.3; }
thead th { background: var(--accent); color: #fff; font-weight: 600; padding: 4px 5px; }
thead th code { background: rgba(255, 255, 255, 0.18); color: #fff; }
tbody td { padding: 3px 5px; border-bottom: 0.5pt solid #dde3ed; }
tbody tr:nth-child(even) td { background: #f6f8fb; }
.figure { margin: 8px 0 6px; text-align: center; break-inside: avoid; }
.figure img { max-width: 100%; height: auto; border: 0.5pt solid #e1e6ef; border-radius: 3px; }
figcaption { font-family: var(--sans); font-size: 7pt; color: var(--muted); margin-top: 4px; text-align: left; }
@media print {
  body { background: #fff; }
  .page { max-width: none; padding: 0; }
  .figure img { border: none; }
}
@media (max-width: 760px) {
  .page { padding: 18px 16px; }
  .cards { grid-template-columns: repeat(2, 1fr); }
}
"""


def render_report() -> str:
    document = parse_markdown(ROOT / "REPORT.md")
    sections, _ = group_sections(document)
    title_main = document.title
    subtitle = ""
    if "?" in title_main:
        head, tail = title_main.split("?", 1)
        title_main = head.strip() + "?"
        subtitle = tail.strip()
    if not subtitle:
        subtitle = document.title
    meta_parts = document.meta_parts
    kicker = meta_parts[0] if meta_parts else "Technical report"
    pills = meta_parts[1:] + ["LFM3-1.7B", "6 checkpoints", "7 datasets"]

    toc_items: list[str] = []
    for section in sections:
        if not section["title"]:
            continue
        toc_items.append(
            f'<li class="lvl1"><a href="#{section["anchor"]}">'
            f'{section["title_html"]}</a></li>'
        )
        for sub_title, sub_anchor in section["subs"]:
            toc_items.append(
                f'<li class="lvl2"><a href="#{sub_anchor}">{inline(sub_title)}</a></li>'
            )
    toc = (
        '<nav class="toc"><p class="toc-title">Contents</p><ol>'
        + "".join(toc_items)
        + "</ol></nav>"
    )

    body_parts: list[str] = []
    toc_inserted = False
    for index, section in enumerate(sections):
        is_abstract = section["title"].lower() == "abstract"
        if not is_abstract and not toc_inserted:
            body_parts.append(toc)
            toc_inserted = True
        cls = "section abstract" if is_abstract else "section"
        body_parts.append(
            f'<section class="{cls}" id="{section["anchor"]}">'
            f'<h2>{section["title_html"]}</h2>{section["html"]}</section>'
        )

    pills_html = "".join(f'<span class="pill">{html.escape(p)}</span>' for p in pills)
    hero = (
        '<header class="hero">'
        f'<div class="kicker">{html.escape(kicker)}</div>'
        f"<h1>{html.escape(title_main)}</h1>"
        f'<p class="subtitle">{html.escape(subtitle)}</p>'
        f'<div class="pills">{pills_html}</div>'
        f"{cards_html()}"
        '<div class="doc-links"><a href="report.pdf">PDF</a>'
        '<a href="REPORT.md">Markdown</a>'
        '<a href="summary.html">One-page summary</a></div>'
        "</header>"
    )
    return (
        "<!DOCTYPE html>"
        '<html lang="en"><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width, initial-scale=1">'
        "<title>What Breaks First? — LFM3-1.7B quantization benchmark</title>"
        f"<style>{REPORT_CSS}</style></head><body><main class=\"page\">"
        f"{hero}{''.join(body_parts)}"
        "</main></body></html>"
    )


def render_summary() -> str:
    document = parse_markdown(ROOT / "SUMMARY.md")
    sections, _ = group_sections(document)
    title = document.title
    lead_parts = document.meta_parts
    lead = " · ".join(lead_parts) if lead_parts else ""
    body = []
    for section in sections:
        heading = (
            f'<h2 id="{section["anchor"]}">{section["title_html"]}</h2>'
            if section["title"]
            else ""
        )
        body.append(f"<section>{heading}{section['html']}</section>")
    return (
        "<!DOCTYPE html>"
        '<html lang="en"><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width, initial-scale=1">'
        "<title>LamoMLX quantization benchmark — one-page summary</title>"
        f"<style>{SUMMARY_CSS}</style></head><body><main class=\"page\">"
        '<header class="hero">'
        '<div class="kicker">LamoMLX benchmark · One-page summary</div>'
        f"<h1>{html.escape(title)}</h1>"
        f'<p class="lead">{html.escape(lead)}</p>'
        f"{cards_html(compact=True)}"
        "</header>"
        + "".join(body)
        + "</main></body></html>"
    )


def main() -> int:
    report_html = render_report()
    (ROOT / "report.html").write_text(report_html, encoding="utf-8")
    print(f"wrote {ROOT / 'report.html'}")
    if (ROOT / "SUMMARY.md").exists():
        summary_html = render_summary()
        (ROOT / "summary.html").write_text(summary_html, encoding="utf-8")
        print(f"wrote {ROOT / 'summary.html'}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
