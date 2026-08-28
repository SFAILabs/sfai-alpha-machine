#!/usr/bin/env python3
"""ascii_canvas — a tiny coordinate-based layout engine for ASCII diagrams.

Why this exists
---------------
Hand-typing ASCII boxes never stays aligned: one off-by-one space and every
edge below it drifts. This engine removes the counting. You place boxes at
explicit (row, col) coordinates on a 2-D character canvas; the engine pads box
content to a fixed inner width, so a box's left/right edges and corners line up
*by construction*. Connectors attach to box EDGES (never centres), so arrows
never cut through box bodies.

Typical use
-----------
    from ascii_canvas import Canvas

    cv = Canvas()
    a = cv.box(0, 0, ["Web App", "Next.js"], inner=20, align="left")
    b = cv.box(a.bottom + 3, 0, ["Database", "Postgres"], inner=20, align="left")
    cv.vlink(a.cx, a.bottom, b.top, "reads / writes")
    print(cv.render())

See references/engine-api.md for the full API and the hard-won gotchas, and
references/diagram-recipes.md for ready-made patterns (C4, sequence, etc.).
"""
from __future__ import annotations
from collections import namedtuple

# left/right = the │ columns; top/bottom = the border rows; cx/cy = centre col/row.
Box = namedtuple("Box", "left right top bottom cx cy")


class Canvas:
    """A sparse character grid you draw boxes, lines and arrows onto."""

    def __init__(self) -> None:
        self.grid: dict[int, dict[int, str]] = {}
        self.maxr = 0
        self.maxc = 0

    # -- primitives ---------------------------------------------------------
    def _set(self, r: int, c: int, ch: str) -> None:
        if r < 0 or c < 0:
            raise ValueError(f"negative coordinate ({r}, {c}) — shift the diagram right/down")
        self.grid.setdefault(r, {})[c] = ch
        self.maxr = max(self.maxr, r)
        self.maxc = max(self.maxc, c)

    def _get(self, r: int, c: int) -> str:
        return self.grid.get(r, {}).get(c, " ")

    def text(self, r: int, c: int, s: str) -> None:
        """Write a raw string starting at (r, c). Overwrites whatever is there."""
        for i, ch in enumerate(s):
            self._set(r, c + i, ch)

    # -- boxes --------------------------------------------------------------
    def box(self, r: int, c: int, lines: list[str], inner: int | None = None,
            align: str = "center") -> Box:
        """Draw a rounded-corner box at (r, c). Returns a Box with its anchors.

        inner: inner width in chars. If None, the longest line sets it.
        align: 'center' or 'left' (left adds a 1-space margin when there's room).

        Raises if a line is wider than inner — this is the safety net that keeps
        boxes aligned, so prefer shortening text over widening boxes.
        """
        w = inner if inner is not None else max((len(l) for l in lines), default=0)
        for l in lines:
            if len(l) > w:
                raise ValueError(f"line {l!r} ({len(l)} chars) is wider than inner={w}")
        self.text(r, c, "┌" + "─" * w + "┐")
        for i, l in enumerate(lines):
            if align == "center":
                pad = w - len(l)
                left = pad // 2
                content = " " * left + l + " " * (pad - left)
            else:  # left, with a 1-space margin when there is room
                content = (" " + l + " " * (w - len(l) - 1)) if len(l) < w else l
            self.text(r + 1 + i, c, "│" + content + "│")
        bottom = r + 1 + len(lines)
        self.text(bottom, c, "└" + "─" * w + "┘")
        return Box(left=c, right=c + w + 1, top=r, bottom=bottom,
                   cx=c + (w + 2) // 2, cy=r + (len(lines) + 2) // 2)

    # -- connectors ---------------------------------------------------------
    def vlink(self, cx: int, from_bottom: int, to_top: int, label: str | None = None,
              label_side: str = "right") -> None:
        """Vertical connector: ┬ on the source's bottom border → ▼ above target top.

        cx must fall within BOTH boxes' widths, otherwise the arrow points into
        empty space. Leave >= 3 blank rows between the boxes so ┬ / │ / ▼ fit.
        """
        self._set(from_bottom, cx, "┬")
        for r in range(from_bottom + 1, to_top - 1):
            self._set(r, cx, "│")
        self._set(to_top - 1, cx, "▼")
        if label:
            lr = from_bottom + 1
            if label_side == "right":
                self.text(lr, cx + 2, label)
            else:
                self.text(lr, cx - 2 - len(label), label)

    def harrow(self, a: Box, b: Box, label: str | None = None, row: int | None = None) -> None:
        """Horizontal arrow between two boxes, edge-to-edge, auto-direction.

        The arrow lives only in the gap between the boxes, so keep that gap wide
        enough for any label (the label sits one row above the arrow).
        """
        r = row if row is not None else a.cy
        if b.left > a.right:                       # a → b (rightward)
            start, end = a.right + 1, b.left - 1
            for col in range(start, end):
                self._set(r, col, "─")
            self._set(r, end, "►")
        else:                                      # a ← b (leftward)
            start, end = b.right + 1, a.left - 1
            self._set(r, start, "◄")
            for col in range(start + 1, end + 1):
                self._set(r, col, "─")
        if label:
            mid = (start + end) // 2 - len(label) // 2
            self.text(r - 1, max(min(start, end), mid), label)

    def fanout(self, parent_cx: int, parent_bottom: int,
               child_cols: list[int], child_top: int) -> None:
        """One box's bottom → a horizontal bus → arrows down into N child boxes.

        Use for one-to-many flows (e.g. a system fanning out to its external
        dependencies). child_top is the row of the children's top borders.
        """
        bus_r = child_top - 3
        self._set(parent_bottom, parent_cx, "┬")
        for r in range(parent_bottom + 1, bus_r):
            self._set(r, parent_cx, "│")
        lo = min(child_cols + [parent_cx])
        hi = max(child_cols + [parent_cx])
        for c in range(lo, hi + 1):
            if self._get(bus_r, c) == " ":
                self._set(bus_r, c, "─")
        for ccx in child_cols:
            self._set(bus_r, ccx, "┬")
            for r in range(bus_r + 1, child_top - 1):
                self._set(r, ccx, "│")
            self._set(child_top - 1, ccx, "▼")
        self._set(bus_r, parent_cx, "┼" if parent_cx in child_cols else "┴")

    # -- output -------------------------------------------------------------
    def render(self) -> str:
        """Flatten the grid to a string, trimming trailing whitespace per line."""
        out = []
        for r in range(self.maxr + 1):
            row = self.grid.get(r, {})
            if not row:
                out.append("")
                continue
            mc = max(row)
            out.append("".join(row.get(c, " ") for c in range(mc + 1)).rstrip())
        return "\n".join(out)
