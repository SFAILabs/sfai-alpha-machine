# Canvas engine API & gotchas

`scripts/ascii_canvas.py` is a ~150-line layout engine. Import `Canvas`, place
boxes by coordinate, connect them, and `render()` to a string. This file is the
API reference plus the non-obvious lessons — read it before writing a generator.

## The mental model

A `Canvas` is a sparse 2-D character grid. You draw onto it with absolute
`(row, col)` coordinates (row 0 at top, col 0 at left; both grow down/right).
Every drawing call returns or uses anchor coordinates so you never count
spaces. `render()` flattens the grid and trims trailing whitespace per line.

## API

### `cv.box(r, c, lines, inner=None, align="center") -> Box`
Draws a rounded box with top-left corner at `(r, c)`. `lines` is a list of
content strings. `inner` is the inner width in characters (defaults to the
longest line). `align` is `"center"` or `"left"` (left adds a 1-space margin).

Returns a `Box` namedtuple with these anchors — use them for everything, never
literal numbers:

| field | meaning |
|---|---|
| `left`, `right` | columns of the left/right `│` borders |
| `top`, `bottom` | rows of the top/bottom border |
| `cx`, `cy` | centre column / centre row |

**`box()` raises `ValueError` if any line is wider than `inner`.** This is the
feature, not a bug: it forces you to shorten text rather than silently break
alignment. Abbreviate, drop filler words, or split across lines.

### `cv.vlink(cx, from_bottom, to_top, label=None, label_side="right")`
Vertical connector: `┬` on the source's bottom border at column `cx`, a `│`
run, then `▼` just above the target's top border. Pass the source box's `.cx`
(or a shared column). `label_side` is `"right"` or `"left"`.

### `cv.harrow(a, b, label=None, row=None)`
Horizontal arrow between boxes `a` and `b`, edge-to-edge, auto-direction
(`a → b` if `b` is to the right, else `a ← b`). The arrow lives only in the gap
between the boxes. `row` defaults to `a.cy` — so give horizontally-connected
boxes the same height (same number of lines) and they'll connect at mid-height.

### `cv.fanout(parent_cx, parent_bottom, child_cols, child_top)`
One box's bottom → a horizontal bus → `▼` down into each child box. `child_cols`
is the list of child `.cx` values; `child_top` is the row of the children's top
borders. For one-to-many flows (a system to its external dependencies).

### `cv.text(r, c, s)` / `cv.render()`
`text` writes a raw string (for captions/labels you place yourself); `render`
returns the finished diagram as a string.

## Gotchas (learned the hard way)

1. **Connectors attach to edges, not centres.** `harrow` already starts/ends at
   `a.right+1` / `b.left-1`. If you draw your own arrows, never run a line from
   one box centre to another — it will cross the box bodies.
2. **A vlink's column must lie inside *both* boxes.** `▼` placed at a column the
   target box doesn't span lands in empty space. Use `.cx`; when chaining a
   vertical column of boxes, give them the **same `c` and `inner`** so their
   `.cx` match exactly.
3. **Leave ≥ 3 rows between stacked boxes.** A connector needs `┬` (source
   bottom), at least one `│`, and `▼` (target top − 1). Compute the next box's
   top as `prev.bottom + 3`. Less, and the `▼` overwrites the border.
4. **Horizontal gaps must fit the label.** The label sits one row above the
   arrow, inside the gap. If `"hand off"` (8 chars) won't fit a 4-col gap, widen
   the gap or drop the label and explain in the caption.
5. **Set `(row, col)`, not `(col, row)`.** `_set(r, c, ch)` takes row first. A
   classic bug is `_set(end, end, "►")` (using a column value as the row), which
   scatters stray arrowheads far down the canvas. If you see lone `►`/`◄` glyphs
   in blank areas, you swapped the axes.
6. **Don't fill the viewport.** Diagrams read better with whitespace; ~8–12
   boxes per diagram. Push detail into a separate diagram rather than cramming.

## Complete worked example

A two-tier diagram with a fan-out. Note how every coordinate derives from a
prior box's anchors:

```python
import sys, os
sys.path.insert(0, os.path.dirname(__file__))   # so `ascii_canvas` is importable
from ascii_canvas import Canvas

def render() -> str:
    cv = Canvas()
    app = cv.box(0, 0, [
        "Web App",
        "Next.js / React",
        "- dashboard UI",
    ], inner=24, align="left")

    # a stacked box: top = previous bottom + 3, same col+inner so centres align
    db = cv.box(app.bottom + 3, 0, [
        "Database",
        "Postgres",
    ], inner=24, align="left")
    cv.vlink(app.cx, app.bottom, db.top, "reads / writes")

    # a fan-out to three external services, evenly spaced
    ext_top = db.bottom + 4
    cols, x = [], 0
    services = [["Stripe"], ["S3"], ["Email"]]
    children = []
    for s in services:
        b = cv.box(ext_top, x, s, inner=10)
        children.append(b); x += 13
    cv.fanout(db.cx, db.bottom, [b.cx for b in children], ext_top)
    return cv.render()

if __name__ == "__main__":
    print(render())
```

To assemble a full document, write one `render()`-style function per diagram and
emit markdown:

```python
def build_md(diagrams):  # diagrams: list of (title, subtitle, fn, plain_caption)
    parts = ["# My System - Architecture Diagrams", ""]
    for title, subtitle, fn, plain in diagrams:
        parts += [f"## {title}", "", f"*{subtitle}*", "",
                  "```text", fn(), "```", "",
                  f"**In plain terms:** {plain}", "", "---", ""]
    return "\n".join(parts)
```

Then `python md_to_html.py diagrams.md diagrams.html` and run the visual QA in
`visual-qa.md`.
