---
name: sentry-autofix-pipeline
description: "Use when the user wants to set up, onboard, or extend the Sentry → Claude autofix loop on a project — production errors auto-triaged by Sentry, fixed by a Claude PR in GitHub Actions, AI-reviewed, auto-merged to the integration branch, announced in Slack, with a human-only promote step. Triggers on 'sentry autofix', 'autofix pipeline', 'auto-fix production errors', 'error-to-PR pipeline', 'onboard <project> onto the bugfix pipeline'. Also use to flip auto-merge on after calibration or debug a broken pipeline stage."
---

Onboard this repository onto the Sentry → Claude autofix pipeline and do not stop
until the planted-bug drill passes end to end. The loop you are building:

```
prod error → Sentry (group + Seer scan) → alert rule
  ├─→ Linear issue (optional)
  └─→ webhook → in-app relay (HMAC verify, dedupe) → repository_dispatch
        → claude-code-action opens fix PR → AI review → agent triages findings
        → merge-when-green (auto or human, per calibration) → Slack pings
        → HUMAN verifies on integration URL, promotes to production
```

This skill is a **one-time onboarding per project**: after Gate 5 the pipeline runs
itself. Re-run it only to flip auto-merge on after calibration or to debug a stage
(see `references/gotchas.md` first — it is organized symptom → cause → fix).

## File map

| File | Purpose |
|---|---|
| `references/architecture.md` | Decision record ("Seer triages, Claude fixes"), rejected alternatives, costs, rollout phases. Read before changing the design. |
| `references/sentry-setup.md` | Every Sentry artifact, dual-path: Sentry MCP calls when connected, exact dashboard click-trails otherwise. |
| `references/relay-adaptation.md` | The relay CONTRACT + per-platform idioms (Vercel proven; AWS/GCP/Azure/Cloudflare guidance). Read when the project is not Next.js-on-Vercel. |
| `references/security-model.md` | The prompt-injection rails and why each exists. Read before weakening ANY guard. |
| `references/gotchas.md` | Symptom → cause → fix catalog of everything that broke during the reference build. |
| `templates/sentry-autofix.yml.tmpl` | Fix-stage workflow (dispatch → agent → PR). |
| `templates/sentry-autofix-review-response.yml.tmpl` | Review-triage + deterministic merge-when-green + escalations. |
| `templates/notify-integration-merge.yml.tmpl` | Slack "merged, verify & promote" ping. |
| `templates/relay-route.ts.tmpl` + `relay-route.test.ts.tmpl` | Next.js App Router relay + its vitest suite (the proven implementation). |
| `templates/pipeline-playbook.md.tmpl` | Rendered into the consumer's `docs/` — flow report + live onboarding-status checklist. |

**Templates are copied and token-substituted, never restructured.** Every comment in
them is load-bearing (each marks a production incident from the reference build).
After rendering, `grep -rnE '(^|[^$])\{\{[A-Z_]+\}\}' <rendered files>` must
return nothing (workflows legitimately contain GitHub's own `${{ … }}`
expressions — those stay).

## Conventions

Persist every knob in the consumer repo's `.claude/context/conventions.md` under a
`## sentry-autofix` section the moment it is decided, so a re-run never re-asks:

`repo_slug · project_name · project_slug · sentry_org · sentry_project ·
alert_rule_name · internal_integration_name · integration_branch ·
production_branch · pkg_manager · verify_commands · app_path · app_path_glob · fix_scope ·
setup_steps · review_bot_login (or none) · review_bot_name · slack_channel ·
slack_verify_line · integration_app_url · relay_url · model ·
auto_merge (on|off) · deploy_platform · ticket_key (or none) ·
ticket_url_prefix (e.g. https://linear.app/<workspace>/issue/)`

Derived tokens at render time (not asked): `{{SETUP_STEPS_GUARDED}}` /
`{{SETUP_STEPS_REVIEW_GUARDED}}` = the project's toolchain-setup workflow steps
(checkout/node/pnpm/install or equivalent) with each step carrying the
surrounding job's skip-guard `if:` condition, indented as workflow `steps:`
list items (the placeholder sits at column 0 — the substituted block must carry
the standard 6-space step indentation or the YAML won't parse); `{{SLACK_VERIFY_LINE}}` = "Verify:
<integration URLs>, then promote to <production branch>." (trunk-only: "Verify:
<production URLs>."); `{{AUTO_MERGE_NOTE}}` / `{{AUTO_MERGE_STATE}}` /
`{{AUTO_MERGE_FLIP_LINE}}` = playbook annotations from the auto_merge knob:
calibration → " (calibration: waiting for human merge)" / "OFF (calibration)" /
"; flip via the skill when agent PRs have earned trust"; trunk-only →
" (waiting for human merge)" / "OFF permanently (trunk-only: auto-merge would
auto-deploy to production)" / "" (no flip line — never offer the flip).

## Steps

### Phase 0 — Discover, then ONE intake batch

Auto-detect before asking anything: package manager (lockfile) and monorepo layout
(→ propose `app_path`, `app_path_glob`, `verify_commands`, `setup_steps`); default
branch and whether a `staging`/`develop` branch exists (→ topology proposal);
existing Sentry SDK (`@sentry/` in package.json); connected MCPs (Sentry, Linear);
the review bot from recent PR history (`gh pr view <recent> --json reviews`).

Then ask ONE batched question set (AskUserQuestion): branch topology, deploy
platform (Vercel / AWS / GCP / Azure / other), Slack channel name (propose
`#<project>-ops`, dedicated per project), Linear auto-ticketing y/n, model
(default `claude-sonnet-5` — cost-effective for fixes), auto-merge posture
(**default OFF — calibration**; the user flips it later via this skill).
Write all knobs to conventions now.

**Trunk-only repos** (no integration branch): offer to create a `staging` branch +
preview deploy (recommended); if declined, set `integration_branch =
production_branch`, force `auto_merge = off` (auto-merge to trunk = auto-deploy to
production, which violates the security model), and drop "promote" language from
the rendered playbook.

### Phase 1 — Instrument Sentry (skip if SDK already present)

Follow https://skills.sentry.dev/instrument (fetch with curl). Rules from the
reference build: NEVER run sentry-wizard in a pnpm monorepo (it shells out to npm
and dies) — instrument manually; `environment` tag must come from a deploy-surface
variable (staging runs production builds, `NODE_ENV` cannot distinguish); if the
app has a host-routing proxy/middleware, exclude the Sentry tunnel route from it.
Set DSN + build-time source-map vars in the hosting env for every scope
(`references/sentry-setup.md` § env vars).

**Gate 1**: throw a real error through the running app; confirm the issue in
Sentry (MCP `search_issues` when connected, else the user confirms) with readable
frames. Resolve the test issue afterwards.

### Phase 2 — Sentry configuration (one checklist, two paste-backs)

Per `references/sentry-setup.md`, wire: GitHub integration + code mapping
(stack root → `app_path`, default branch = integration branch); Seer scans on,
automation "Stop after Root Cause" (Claude is the fixer — never enable Seer's own
PR mode alongside this pipeline); the production alert rule
(`environment:production`, first-seen OR regression → email + Linear action if
chosen + the internal-integration webhook action); an internal integration with
**Alert Rule Action enabled** and webhook URL = the relay URL **on the app host**
(marketing hosts 307 API POSTs — Gate 3 catches this).

Collect exactly two values back: the internal integration's **client secret**, and
the alert rule name/id (record both in conventions).

### Phase 3 — GitHub + Slack (one checklist, then set everything yourself)

Hand the user one list, with these exact recipes:

1. **Fine-grained GitHub PAT** — Resource owner = **the org/account that owns the
   repo** (not the user's personal account), repository = this repo only,
   permissions: Contents RW + Pull requests RW (Metadata RO is automatic).
2. **Sentry personal token** (Settings → Account → API → Personal Tokens) with
   Project RW + Org RW + Alerts RW + **Issue & Event RW** — the Issue & Event
   scope is the one everyone forgets; without it the workflow 403s. Org tokens
   (`sntrys_…`) are source-maps-only and will not work.
3. **Slack**: api.slack.com/apps → New App → Incoming Webhooks → add webhook to
   the dedicated channel. The consent screen is the entire permission grant
   (single-channel post-only); no bot scopes needed.
4. An **Anthropic API key** (platform.claude.com).

Then set repo secrets yourself in one pass:
`gh secret set ANTHROPIC_API_KEY / AUTOFIX_GH_TOKEN / SENTRY_API_TOKEN /
SLACK_WEBHOOK_URL` (values via stdin from the user; never echo them). Hosting env
vars (`SENTRY_WEBHOOK_CLIENT_SECRET`, `GITHUB_DISPATCH_TOKEN`) go in the deploy
platform for the integration environment scope — on Vercel that is **Preview**
scope, and values must land in the Value field (a common miss). State plainly:
`repository_dispatch` only triggers workflows that exist on the repo
**default branch**. Check `gh api repos/<slug> --jq .default_branch` now: if it
differs from the integration branch (including the ordinary
main-default/develop-integration topology), either set the default branch to
the integration branch (what the reference build did — it also fixes PR base
defaults) or plan to merge the workflow files through to the default branch
before Gate 4; otherwise dispatches return 204 and nothing ever runs.

### Phase 4 — Render and install

Substitute every `{{TOKEN}}` in all six templates from conventions. Place: three
workflows in `.github/workflows/`; relay + test at the platform path (Next.js:
an unauthenticated-reachable API route — check auth middleware allowlists; other
platforms: adapt per `references/relay-adaptation.md`, preserving the contract);
playbook into `docs/sentry-autofix-pipeline.md`.

**Bot-actor allowlist**: the review-response template sets `allowed_bots` to
the review bot — claude-code-action refuses bot-initiated runs otherwise. If
the fix-stage PRs are opened by a bot account and a later stage is triggered by
them, that stage needs the same treatment.

**No-reviewer variant**: if `review_bot_login = none`, delete the
"Fetch review findings" + "Triage and respond" steps and their `steps.findings`
conditions from the review-response template and change its trigger to
`pull_request: [opened, synchronize]` filtered to `fix/sentry-*` heads — keeping
only validation, gates, and merge-when-green.

**No-ticketing variant**: if `ticket_key = none`, delete the bracketed
[TICKET-LINE] block from the fix-stage prompt in `sentry-autofix.yml.tmpl`
(it renders as a nonsense "(none-xxxx)" instruction otherwise).

**Calibration rendering**: while `auto_merge = off`, replace the full merge
line `gh pr merge "$PR" --squash --delete-branch && echo "merged" && exit 0`
with a Slack ping "✅ checks green — waiting for human merge" **followed by
`exit 0`** — without the exit, control falls through to
`escalate "merge command failed"` and every green PR posts a false escalation.
Leave the escalation paths themselves untouched.

Verify: the leftover-token grep, a YAML parse of each rendered workflow
(templates contain bare `{{TOKEN}}`s that are only valid YAML once
substituted — parse AFTER rendering, never before), and the project's own
typecheck/test/lint. Open a PR to the integration branch. **STOP — the user merges it.** Then confirm the workflows are
registered: `gh api repos/<slug>/actions/workflows`.

### Phase 5 — Verification ladder (Gates 2–5)

| Gate | Probe | Pass |
|---|---|---|
| 2 | Deploy reaches integration env; SDK live (`window.__SENTRY__`, dsn set, correct environment tag). NEXT_PUBLIC-style vars are build-inlined: env changes need a fresh build — a git empty-commit to the integration branch is the reliable trigger. | user or browser check |
| 3 | `curl -s -o /dev/null -w "%{http_code}" -X POST <relay_url> -d '{}'` | **401** (307 = wrong host / proxy trap; 503 = env vars missing; 404 = route not deployed) |
| 4 | Signed webhook: HMAC-SHA256 hex of a canned `event_alert` body with the client secret, headers `Sentry-Hook-Resource: event_alert` + `Sentry-Hook-Signature` → POST | 202, and a `repository_dispatch` run appears in Actions within a minute |
| 5 | **Planted-bug drill** — see below | full pass |

**Drill**: create a temporary staging-scoped alert rule (same webhook action;
condition first-seen). Plant a small realistic bug (a missing null-guard is the
proven shape) in a self-contained component with a **novel stack shape** (Sentry
groups by stack — an old drill's sibling error will not fire first-seen), thrown
via `setTimeout` so the page survives; commit honestly labeled as a drill, deploy,
trigger it as a real visitor. Then watch the whole loop: Sentry issue → relay →
workflow run → agent PR (verify the diff is a genuine fix with tests) → review →
triage → merge (or "waiting for human" in calibration) → Slack pings → fix
verified live. Finish: delete the drill rule, resolve the drill issue, revert the
drill code via a cleanup PR, tick all gates in the rendered playbook.

### Phase 6 — Handoff

Report with links: Sentry issue URL pattern, the drill PR, the Slack channel, the
playbook path. Remind: promotion to production stays manual; branch protection on
the integration branch is recommended once auto-merge is on (paid GitHub plan on
private repos); to flip auto-merge later, re-run this skill — it reads
conventions and only changes the merge step.

## Hard rules

- The agent never holds the Sentry token or curl — context is pre-fetched by
  workflow bash. The merge decision is deterministic workflow code, never the
  agent. The agent cannot merge its own PR.
- Numeric issue-id validation at BOTH relay and workflow; head-ref regex before
  any checkout of an event-supplied ref.
- Agent PRs are created with the PAT — `GITHUB_TOKEN`-created PRs never trigger CI.
- The settled `--allowedTools` shape ships as-is: broad `git` + the project's
  package manager (`{{PKG_MANAGER}}`) + enumerated `gh pr` subcommands + file
  tools scoped to the app path. Do not "tighten" it back to per-subcommand git
  rules — that configuration produced silent permission denials and no PR (see
  gotchas).
- Workflows must be on the default branch before any dispatch test — and note
  that `pull_request_review`/`pull_request` workflows execute the file from the
  PR's HEAD branch, so fixing a workflow on the integration branch does not
  reach already-open agent PRs until their branch is updated.
- Auto-merge starts OFF; always OFF for trunk-only topologies.
- Never throw test errors in production — production alerts trigger the full
  loop including tickets and agent runs.
- Not done until Gate 5 passes and the drill code is reverted.
