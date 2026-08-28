---
name: ascii-architecture-diagrams
description: "Generate precisely-aligned ASCII / text architecture diagrams (C4 context, container, component, sequence, deployment, data-flow) using a coordinate-based layout engine, render them to clean styled HTML, and visually QA them with a headless-Chrome screenshot-and-fix loop. Use this whenever the user wants architecture diagrams, system diagrams, C4 diagrams, ASCII or text diagrams, diagrams to explain a system to a customer / stakeholder / security reviewer, or to document how a codebase fits together — especially when box and arrow alignment matters, when the output must paste cleanly into markdown, email, a README or a ticket, or when they ask for diagrams 'as ASCII art'. Prefer this over ad-hoc hand-typed ASCII (which never stays aligned) and over image/MCP diagram tools when a portable text artifact is wanted."
argument-hint: "[system or codebase to diagram]"
---

# ASCII Architecture Diagrams

Produce architecture diagrams as **plain-text ASCII** that stays perfectly
aligned, plus a **styled HTML** rendering, and prove they look right with a
**visual QA loop**. The output pastes anywhere a monospace font renders
(markdown, email, README, ticket, slide) and reads cleanly for both engineers
and non-technical reviewers.

## Why a layout engine instead of typing boxes

Hand-typed ASCII diagrams drift: a single off-by-one space and every edge below
it is misaligned, and arrows end up cutting through box text. This skill draws
boxes on a **2-D character canvas at explicit `(row, col)` coordinates**. The
engine pads each box's content to a fixed inner width, so box edges and corners
align *by construction*, and connectors attach to box **edges** (never centres),
so arrows never slice through bodies. You write a small Python generator once;
re-running it always yields aligned output.

Three bundled pieces do the work — read the references before writing code:

| File | Purpose |
|---|---|
| `scripts/ascii_canvas.py` | The reusable layout engine (`Canvas`: `box`, `vlink`, `harrow`, `fanout`, `render`). Import it; don't reinvent it. |
| `scripts/md_to_html.py` | Renders the diagrams markdown to a self-contained, styled HTML page. CLI: `python md_to_html.py IN.md OUT.html`. |
| `references/engine-api.md` | The `Canvas` API, the alignment rules, and the gotchas that took iterations to find. **Read this before writing a generator.** |
| `references/diagram-recipes.md` | Copy-paste patterns for each diagram type (context, container, component, sequence, deployment, data-flow). |
| `references/visual-qa.md` | The headless-Chrome screenshot → inspect → fix loop, inline and as a Workflow. |

## Workflow

### 1. Understand the system first
Diagram accuracy beats decoration. Read the codebase / docs / spec and identify,
at the altitude you're drawing:
- **Context:** the people (roles) and external systems that touch it.
- **Container:** the deployable/runnable units (web app, worker, database, shared lib) and what talks to what.
- **Component:** the parts inside one container and the path of one operation.
- **Sequence / deployment / data-flow:** the timing of one flow, the physical hosting, and how raw inputs become outputs.

Ground every box in something real (a service, a table, a queue, a file). If a
fact isn't in the code or docs, don't invent it — ask or omit.

### 2. Pick the diagram set
Match the audience. For a customer's technical/security reviewer, the C4 set +
sequence + deployment + data-flow works well. For a true layperson, a single
"inputs → processing → outputs" flow is clearer than C4. Offer the simpler
version when the audience is non-technical.

### 3. Write a generator script
Create a `gen_<name>.py` next to where the output should live. Import the engine
(copy `scripts/ascii_canvas.py` alongside it, or add its dir to `sys.path`),
write one function per diagram returning `cv.render()`, and emit a markdown file
with each diagram inside a ```` ```text ```` fence plus a short
`**In plain terms:**` caption. Follow `references/diagram-recipes.md` for the
per-type layout and `references/engine-api.md` for the API. The generator is the
**single source of truth** — never hand-edit the generated `.md`/`.html`.

### 4. Render to HTML
`python md_to_html.py diagrams.md diagrams.html`. The CSS uses a strict
monospace stack with ligatures disabled and a tight line-height so box-drawing
characters connect; wide diagrams scroll inside their card instead of
reflowing.

### 5. Visually QA — look at the pixels, don't assume
ASCII that looks right in source can still render with broken vertical bars,
clipped width, or label overlaps. **Always** screenshot the HTML and inspect it.
`references/visual-qa.md` has the exact headless-Chrome command, an image-crop
helper, and a ready-made **Workflow** that screenshots → inspects → fixes the
generator → re-renders, looping until clean. Run the inline version yourself, or
the Workflow version when the user has opted into multi-agent orchestration.

## Alignment rules (the engine enforces most; you supply the rest)
- **One source of truth.** Edit the generator and re-run; never patch the `.md`/`.html` by hand.
- **Shorten text, don't widen boxes.** `box()` raises if a line exceeds the inner width — that's the safety net. Abbreviate first.
- **Leave ≥ 3 blank rows between stacked boxes** so a `┬ │ ▼` connector fits; compute the next box's top from the previous box's `.bottom + 3`.
- **A vertical connector's column must lie inside both boxes**, or the arrow points at empty space. Use a box's `.cx`, and align stacked boxes to a shared column when chaining.
- **Keep horizontal-arrow gaps wide enough for the label** (the label sits one row above the arrow). If it won't fit, drop the label and explain in the caption.
- **Don't fill the viewport.** Diagrams breathe; favour clarity over density (aim for ~8–12 boxes per diagram).

## Output conventions
- `*.md` — the diagrams (each in a ```` ```text ```` fence, with a plain-language caption). The portable deliverable.
- `*.html` — the styled rendering for sharing/presenting.
- `gen_*.py` + `ascii_canvas.py` + `md_to_html.py` — kept with the output so it can be regenerated.
- Keep business/customer-facing text plain and emoji-free.
