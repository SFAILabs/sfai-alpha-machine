# Visual QA — look at the rendered pixels

ASCII that looks aligned in source can still render badly: a font that draws
box characters at uneven widths, a line-height that breaks vertical bars, a
diagram wider than its card and clipped, or a label sitting on a border. The
only way to know is to **render the HTML and look at it**. Always do this before
declaring the diagrams done.

## Inline QA (do this every time)

### 1. Build and screenshot
Headless Chrome screenshots a local `file://` at 2x. (macOS path shown; on Linux
use `google-chrome`/`chromium`.)

```bash
cd <dir-with-the-diagrams>
python3 gen_<name>.py            # regenerate the .md from the generator
python3 md_to_html.py diagrams.md diagrams.html
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
"$CHROME" --headless=new --disable-gpu --hide-scrollbars \
  --force-device-scale-factor=2 --window-size=1300,4800 \
  --screenshot=/tmp/diag_full.png "file://$PWD/diagrams.html"
```

### 2. Crop into readable bands
A tall full-page PNG is hard to judge at a glance. Slice it into overlapping
bands and look at each at full resolution (needs Pillow: `pip install pillow`).

```bash
python3 - <<'PY'
from PIL import Image
im = Image.open('/tmp/diag_full.png'); W, H = im.size
bands, ov = 7, 90
for i in range(bands):
    y0 = max(0, int(H*i/bands) - ov); y1 = min(H, int(H*(i+1)/bands) + ov)
    im.crop((0, y0, W, y1)).save(f'/tmp/band_{i}.png')
print('cropped', W, H)
PY
```

### 3. Read the crops and judge — layout only
Open each `/tmp/band_*.png` (the Read tool renders images). Check for:
- box edges misaligned (left/right `│` or corners not lined up)
- vertical lines that visibly break / don't connect
- arrows that miss their target, point at nothing, or cut through text
- labels overlapping a border or another label
- horizontal overflow: a diagram wider than its white card, getting clipped
- cramped or uneven spacing

Ignore wording/content/colour here — that's a separate review.

### 4. Fix at the source
Fix the **generator** (`gen_*.py`) or the **CSS** (`md_to_html.py`), never the
generated `.md`/`.html`. Most layout fixes are: bump a stacked box's gap to
`prev.bottom + 3`, widen a box's `inner`, shift a column, or align a vertical
chain to a shared column. Re-run steps 1–3 until clean.

## Workflow version (when the user has opted into multi-agent orchestration)

If the user wants this automated — and has opted into the Workflow tool — run a
screenshot → inspect → fix loop. One agent rebuilds + screenshots + reads the
crops and returns structured findings; if any are actionable, a fix agent edits
the generator/CSS and rebuilds; loop until clean. Adapt the paths, then pass as
the `script` to the Workflow tool:

```javascript
export const meta = {
  name: 'diagram-visual-qa',
  description: 'Render the architecture-diagrams HTML, visually inspect each diagram via headless-Chrome screenshots, and fix alignment/layout defects at the source, looping until clean.',
  phases: [{ title: 'Inspect' }, { title: 'Fix' }, { title: 'Final verify' }],
}

const DIR = "<ABSOLUTE_DIR_WITH_DIAGRAMS>"
const GEN = "gen_<name>.py"

const SHOT = `cd ${DIR}
python3 ${GEN} && python3 md_to_html.py diagrams.md diagrams.html
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
"$CHROME" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=2 --window-size=1300,4800 --screenshot=/tmp/diag_full.png "file://${DIR}/diagrams.html" 2>/dev/null
python3 - <<'PY'
from PIL import Image
im=Image.open('/tmp/diag_full.png'); W,H=im.size
bands,ov=7,90
for i in range(bands):
    y0=max(0,int(H*i/bands)-ov); y1=min(H,int(H*(i+1)/bands)+ov)
    im.crop((0,y0,W,y1)).save(f'/tmp/band_{i}.png')
print('shot ok',W,H)
PY`

const FINDINGS = {
  type: 'object', additionalProperties: false,
  properties: {
    clean: { type: 'boolean' },
    summary: { type: 'string' },
    findings: { type: 'array', items: {
      type: 'object', additionalProperties: false,
      properties: {
        diagram: { type: 'string' },
        severity: { type: 'string', enum: ['high', 'medium', 'low'] },
        issue: { type: 'string' },
        fix_hint: { type: 'string' },
      }, required: ['diagram', 'severity', 'issue', 'fix_hint'],
    }},
  }, required: ['clean', 'summary', 'findings'],
}

const inspectPrompt = (round) => `Strict VISUAL QA on rendered ASCII architecture diagrams (round ${round}).
Step 1 — rebuild + screenshot + crop. Run this exact bash:
\`\`\`
${SHOT}
\`\`\`
Step 2 — Read EVERY /tmp/band_0.png .. /tmp/band_6.png with the Read tool.
Step 3 — judge ONLY layout defects: misaligned box edges; broken vertical lines; arrows that miss/cut through text; labels overlapping borders; horizontal overflow (a diagram clipped by its card); cramped spacing. Ignore wording/content/colour.
Return JSON: clean=true with findings=[] if every diagram reads cleanly; else concrete findings. fix_hint must name the file+function to change (gen_<name>.py function, ascii_canvas.py, or CSS in md_to_html.py).`

const fixPrompt = (findings) => `Fix VISUAL/LAYOUT defects. Working dir: ${DIR}
Source of truth: the generator (gen_<name>.py, using the ascii_canvas engine) and the CSS in md_to_html.py. NEVER hand-edit diagrams.md/.html — they are regenerated.
Findings:
${JSON.stringify(findings, null, 2)}
Rules: fix the ROOT CAUSE; keep boxes aligned by construction; keep >=3 blank rows between stacked boxes; keep horizontal-arrow gaps wide enough for labels; change layout/CSS only, not diagram meaning.
After editing, run and confirm no exception: cd ${DIR} && python3 ${GEN} && python3 md_to_html.py diagrams.md diagrams.html
Report what you changed.`

let last = null, round = 1
const MAX_ROUNDS = 2
while (round <= MAX_ROUNDS) {
  phase(round === 1 ? 'Inspect' : 'Final verify')
  const insp = await agent(inspectPrompt(round), { schema: FINDINGS, label: `inspect-r${round}` })
  last = insp
  if (!insp) { log(`round ${round}: inspector failed`); break }
  log(`round ${round}: clean=${insp.clean}, ${insp.findings.length} finding(s)`)
  if (insp.clean || insp.findings.length === 0) break
  phase('Fix')
  const actionable = insp.findings.filter(f => f.severity !== 'low')
  if (!actionable.length) { log('only low-severity polish left; stopping'); break }
  await agent(fixPrompt(actionable), { label: `fix-r${round}` })
  round++
}
return { rounds: round, final: last }
```

Notes:
- Requires Chrome/Chromium installed and the Workflow tool available (the user
  must have opted into multi-agent orchestration). If not, use the inline QA above.
- The loop fixes the **generator**, so improvements are reproducible — re-running
  the generator always reproduces the corrected diagrams.
