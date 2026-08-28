#!/usr/bin/env python3
"""Render a diagrams markdown file into a styled, self-contained HTML page.

ASCII diagrams (fenced ```text blocks) are emitted inside <pre> with a strict
monospace font stack, ligatures off, and a tight line-height so box-drawing
characters connect with no gaps and no wrapping. Wide diagrams scroll inside
their card rather than reflowing (which would destroy alignment).

Usage:
    python md_to_html.py INPUT.md OUTPUT.html [--title "Page title"]

Handles a small, predictable markdown subset: # / ## headings, *italic
subtitle*, > note, ```fenced code```, **In plain terms:** callouts, `inline
code`, --- rules. Anything else becomes a paragraph. This is deliberately tiny
— it is a presentation layer for the diagrams, not a general markdown engine.
"""
from __future__ import annotations
import argparse
import html
import os
import re

CSS = """
:root {
  --ink: #1a1f29; --muted: #5b6573; --line: #d9dee6;
  --bg: #f6f7f9; --card: #ffffff; --accent: #2f6fed;
}
* { box-sizing: border-box; }
body {
  margin: 0; background: var(--bg); color: var(--ink); line-height: 1.55;
  font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
}
.wrap { max-width: 1100px; margin: 0 auto; padding: 48px 28px 96px; }
h1 { font-size: 30px; font-weight: 650; letter-spacing: -0.01em; margin: 0 0 6px; }
.lede { color: var(--muted); font-size: 15px; margin: 0 0 8px; }
.note { color: var(--muted); font-size: 13px; border-left: 3px solid var(--line);
        padding: 6px 0 6px 14px; margin: 18px 0 0; }
hr { border: 0; border-top: 1px solid var(--line); margin: 40px 0; }
section { margin-top: 36px; }
h2 { font-size: 20px; font-weight: 620; margin: 0 0 4px; letter-spacing: -0.01em; }
.subtitle { color: var(--muted); font-style: italic; font-size: 14px; margin: 0 0 16px; }
.diagram { background: var(--card); border: 1px solid var(--line); border-radius: 10px;
           padding: 20px 22px; overflow-x: auto; box-shadow: 0 1px 2px rgba(16,24,40,0.04); }
pre {
  margin: 0;
  font-family: ui-monospace, "SF Mono", "SFMono-Regular", Menlo, Monaco,
               "Cascadia Mono", "DejaVu Sans Mono", "Liberation Mono", Consolas, monospace;
  font-size: 13px; line-height: 1.18; white-space: pre; tab-size: 4; color: var(--ink);
  font-variant-ligatures: none; font-feature-settings: "liga" 0, "calt" 0;
}
.plain { background: #eef3ff; border: 1px solid #d6e0fb; border-radius: 8px;
         padding: 12px 16px; margin: 16px 0 0; font-size: 14px; }
.plain b { color: var(--accent); }
code.inline { background: #eef0f3; border: 1px solid var(--line); border-radius: 4px;
              padding: 1px 5px; font-size: 12.5px;
              font-family: ui-monospace, Menlo, Consolas, monospace; }
"""


def inline(text: str) -> str:
    """Escape HTML, then re-apply `inline code` spans."""
    parts = re.split(r"`([^`]+)`", text)
    out = []
    for i, p in enumerate(parts):
        out.append(f'<code class="inline">{html.escape(p)}</code>' if i % 2 else html.escape(p))
    return "".join(out)


def convert(md: str, title: str | None) -> str:
    lines = md.split("\n")
    body: list[str] = []
    in_section = False
    page_title = title

    def close_section():
        nonlocal in_section
        if in_section:
            body.append("</section>")
            in_section = False

    i, n = 0, len(lines)
    while i < n:
        line = lines[i]
        if line.startswith("```"):
            i += 1
            buf = []
            while i < n and not lines[i].startswith("```"):
                buf.append(lines[i])
                i += 1
            i += 1  # closing fence
            body.append(f'<div class="diagram"><pre>{html.escape(chr(10).join(buf))}</pre></div>')
            continue
        if line.startswith("# "):
            if page_title is None:
                page_title = line[2:].strip()
            body.append(f"<h1>{inline(line[2:])}</h1>")
        elif line.startswith("## "):
            close_section()
            body.append("<section>")
            in_section = True
            body.append(f"<h2>{inline(line[3:])}</h2>")
        elif line.startswith("> "):
            body.append(f'<p class="note">{inline(line[2:])}</p>')
        elif re.match(r"^\*[^*].*\*$", line.strip()):
            body.append(f'<p class="subtitle">{inline(line.strip()[1:-1])}</p>')
        elif line.startswith("**In plain terms:**"):
            rest = line[len("**In plain terms:**"):].strip()
            body.append(f'<p class="plain"><b>In plain terms:</b> {inline(rest)}</p>')
        elif line.strip() in ("", "---"):
            pass
        else:
            body.append(f"<p>{inline(line)}</p>")
        i += 1
    close_section()

    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{html.escape(page_title or "Architecture Diagrams")}</title>
<style>{CSS}</style>
</head>
<body>
<div class="wrap">
{os.linesep.join(body)}
</div>
</body>
</html>
"""


def main() -> None:
    ap = argparse.ArgumentParser(description="Render diagrams markdown to styled HTML.")
    ap.add_argument("input", help="path to the markdown file")
    ap.add_argument("output", help="path to write the HTML file")
    ap.add_argument("--title", default=None, help="page <title> (defaults to first # heading)")
    args = ap.parse_args()
    with open(args.input, encoding="utf-8") as f:
        md = f.read()
    doc = convert(md, args.title)
    with open(args.output, "w", encoding="utf-8") as f:
        f.write(doc)
    print(f"wrote {args.output} ({len(doc)} bytes)")


if __name__ == "__main__":
    main()
