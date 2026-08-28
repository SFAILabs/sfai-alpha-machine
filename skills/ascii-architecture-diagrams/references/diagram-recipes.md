# Diagram recipes

Per-type layout patterns. Each returns `cv.render()`. They assume
`from ascii_canvas import Canvas`. Adapt the labels to the real system; keep the
structural skeleton. The guiding choice in every recipe: **prefer vertical
stacks and shared columns** — they're the easiest layouts to keep aligned.

## C4 Level 1 — System Context
People + external systems around one system. Two role boxes merge into the
system, which fans out to its dependencies.

```python
def context():
    cv = Canvas()
    p1 = cv.box(0, 17, ["Sales Rep", "(deal owner)"], inner=19)
    p2 = cv.box(0, 47, ["Manager", "/ Admin"], inner=19)
    # merge the two roles into one stem (draw the elbow yourself with text/_set)
    cv._set(p1.bottom, p1.cx, "┬"); cv._set(p2.bottom, p2.cx, "┬")
    cv._set(p1.bottom + 1, p1.cx, "│"); cv._set(p2.bottom + 1, p2.cx, "│")
    mr = p1.bottom + 2
    for c in range(p1.cx, p2.cx + 1): cv._set(mr, c, "─")
    cv._set(mr, p1.cx, "└"); cv._set(mr, p2.cx, "┘")
    mid = (p1.cx + p2.cx) // 2; cv._set(mr, mid, "┬")
    soc_top = mr + 3
    for r in range(mr + 1, soc_top - 1): cv._set(r, mid, "│")
    cv._set(soc_top - 1, mid, "▼")
    soc = cv.box(soc_top, 3, ["MY SYSTEM", "one-line purpose"], inner=77)
    # fan out to N dependency boxes spaced 16 cols apart
    deps = [["Auth"], ["AI model"], ["CRM"], ["Email"], ["Web data"]]
    src_top, x, kids = soc.bottom + 4, 3, []
    for d in deps:
        kids.append(cv.box(src_top, x, d, inner=13)); x += 16
    cv.fanout(soc.cx, soc.bottom, [k.cx for k in kids], src_top)
    return cv.render()
```

## C4 Level 2 — Container
Two vertical columns; clean vertical links within each column. Avoid diagonal
cross-links — express those relationships in the captions instead.

```python
def container():
    cv = Canvas()
    LX, RX, LW, RW = 0, 52, 44, 32     # left/right column starts + inner widths
    web  = cv.box(0, LX, ["Web App (Vercel)", "- dashboard", "- never calls AI"], inner=LW, align="left")
    run  = cv.box(0, RX, ["Worker (ECS)", "- runs agent loop", "- writes results"], inner=RW, align="left")
    data = cv.box(web.bottom + 3, LX, ["Database", "- deals, answers, audit"], inner=LW, align="left")
    core = cv.box(run.bottom + 3, RX, ["shared core", "- single AI door"], inner=RW, align="left")
    cv.vlink(web.cx, web.bottom, data.top, "reads / live")
    cv.vlink(run.cx, run.bottom, core.top, "thinks via core")
    bed  = cv.box(core.bottom + 3, RX, ["AI provider"], inner=RW)
    cv.vlink(core.cx, core.bottom, bed.top, "calls model")
    return cv.render()
```

## C4 Level 3 — Component
A vertical chain pinned to one column (shared `c` + `inner` so `.cx` align),
with side boxes attached by `harrow`. This is the most reliable layout for a
processing pipeline.

```python
def component():
    cv = Canvas()
    CHX, CHW = 50, 38                  # chain column + width
    q   = cv.box(0, 0,  ["Queue"], inner=14, align="left")
    p   = cv.box(0, 26, ["Poller"], inner=14, align="left")
    sup = cv.box(0, CHX, ["Supervisor"], inner=CHW, align="left")
    cv.harrow(q, p, "claim"); cv.harrow(p, sup, "hand off")
    loop = cv.box(sup.bottom + 3, CHX, ["Agent Loop", "agent SDK + skill"], inner=CHW, align="left")
    sk   = cv.box(loop.top, 0, ["Skills loader"], inner=16, align="left")
    cv.vlink(sup.cx, sup.bottom, loop.top, "drives")
    cv.harrow(sk, loop, "loads skill")
    db   = cv.box(loop.bottom + 3, CHX, ["DB client", "writes w/ provenance"], inner=CHW, align="left")
    cv.vlink(loop.cx, loop.bottom, db.top, "results")
    return cv.render()
```

## Sequence
Actors as a top row of boxes; vertical lifelines; messages as horizontal arrows
between lifeline columns, label one row above. Drive everything off a
`{name: cx}` dict. Sequence diagrams are wide — that's expected; the HTML card
scrolls.

```python
def sequence():
    cv = Canvas()
    actors = [("Rep", 4), ("API", 22), ("DB", 44), ("Worker", 68), ("AI", 90)]
    ll = {name: cv.box(0, c, [name], inner=len(name) + 2).cx for name, c in actors}
    top, bottom = 3, 18
    for cx in ll.values():
        for r in range(top, bottom):
            if cv._get(r, cx) == " ": cv._set(r, cx, "│")
    msgs = [(4, "Rep", "API", "request"), (6, "API", "DB", "store + enqueue"),
            (8, "Worker", "DB", "claim job"), (10, "Worker", "AI", "prompt"),
            (12, "AI", "Worker", "answer"), (14, "Worker", "DB", "write result")]
    for r, a, b, label in msgs:
        ca, cb = ll[a], ll[b]
        if cb > ca:
            for c in range(ca + 1, cb): cv._set(r, c, "─")
            cv._set(r, cb, "►")
        else:
            for c in range(cb + 1, ca): cv._set(r, c, "─")
            cv._set(r, cb, "◄")
        cv.text(r - 1, min(ca, cb) + 2, label)
    return cv.render()
```

## Deployment
Hosting groups as boxes; a wide shared box for the isolated data tier; vertical
links between tiers. Good place to make an isolation/trust boundary visually
obvious (one wide box labelled "ONE PER CUSTOMER", etc.).

```python
def deployment():
    cv = Canvas()
    br  = cv.box(0, 0, ["Customer browser"], inner=28, align="left")
    ver = cv.box(br.bottom + 3, 0,  ["Vercel", "Web App"], inner=28, align="left")
    aws = cv.box(br.bottom + 3, 40, ["AWS account", "- Worker", "- Secrets", "- AI"], inner=38, align="left")
    cv.vlink(br.cx, br.bottom, ver.top, "HTTPS")
    sb_top = max(ver.bottom, aws.bottom) + 3
    sb  = cv.box(sb_top, 0, ["Database  -  ONE PER CUSTOMER (isolated)"], inner=76)
    cv.vlink(ver.cx, ver.bottom, sb.top); cv.vlink(aws.cx, aws.bottom, sb.top)
    return cv.render()
```

## Data-flow / Integration
Left-to-right pipeline (a top row joined by `harrow`), then a `vlink` down into
wide "structured output" boxes. Shows raw inputs becoming refined outputs.

```python
def dataflow():
    cv = Canvas()
    s1 = cv.box(0, 0,  ["SOURCES", "CRM, calls,", "email"], inner=14, align="left")
    s2 = cv.box(0, 20, ["INGEST", "connectors"], inner=14, align="left")
    s3 = cv.box(0, 40, ["CAPTURE", "transcripts"], inner=15, align="left")
    s4 = cv.box(0, 61, ["EXTRACTION", "ask AI,", "attach proof"], inner=16, align="left")
    cv.harrow(s1, s2); cv.harrow(s2, s3); cv.harrow(s3, s4)
    st = cv.box(s4.bottom + 3, 20, ["STRUCTURED LAYER", "- answers (with provenance)"], inner=64, align="left")
    cv.vlink(s4.cx, s4.bottom, st.top, "writes", label_side="left")
    wid = cv.box(st.bottom + 3, 20, ["DASHBOARD WIDGETS", "progress, next steps, ..."], inner=64, align="left")
    cv.vlink(st.cx, st.bottom, wid.top, "derived views")
    return cv.render()
```
