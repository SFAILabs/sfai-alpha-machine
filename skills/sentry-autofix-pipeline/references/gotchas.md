# Gotchas — symptom → cause → fix

Everything that actually broke while building the reference pipeline (iUSCAN,
2026-08-24). Grouped by stage; grep by your error message.

## Instrumentation

- **sentry-wizard exits with `sh: husky: command not found` / npm EBADENGINE** →
  the wizard runs `npm install` regardless of the repo's package manager, which
  detonates in pnpm monorepos and on pinned Node versions → never use the wizard
  there; instrument manually per https://skills.sentry.dev/instrument.
- **Deployed SDK has no DSN (`Sentry.getClient().getOptions().dsn` undefined)
  though the env var is set** → `NEXT_PUBLIC_*` (and equivalents) are inlined at
  BUILD time; a dashboard "Redeploy" may reuse the old build or never reach the
  branch domain → push a `git commit --allow-empty` to the integration branch;
  that git-triggered build is the reliable path.
- **Env var "set" but empty at runtime** → the value was pasted into the Note
  field of the hosting dashboard instead of the Value field, or scoped to the
  wrong environment (on Vercel, the integration branch uses **Preview** scope) →
  re-check field and scope, rebuild.
- **Staging and production errors indistinguishable** → `NODE_ENV` is
  "production" for both → drive Sentry `environment` from a deploy-surface var
  (e.g. `NEXT_PUBLIC_APP_ENV`); the alert rule filters on it.
- **Browser events vanish for some users** → ad-blockers eat sentry.io requests →
  tunnel route (e.g. `/monitoring`) — and exclude that path from any host-routing
  proxy/middleware, or the tunnel POSTs get redirected and dropped.

## Sentry configuration

- **API returns 403 on `/organizations/<org>/issues/...`** → the token lacks the
  **Issue & Event** scope (personal tokens default it to No Access), or it is an
  org token (`sntrys_…`) which can only do releases/source maps → new personal
  token with Project RW + Org RW + Alerts RW + Issue & Event RW.
- **`us.sentry.io` API host 404s where `sentry.io` works (or vice versa)** → try
  `sentry.io` first for org-level endpoints with personal tokens.
- **Drill error doesn't fire a first-seen alert** → Sentry groups by stack shape;
  a second error thrown from the same callsite (even with a different message)
  joins the existing issue → give drills a novel stack (new component/function),
  or temporarily switch the drill rule to `EveryEventCondition`.
- **Webhook log shows `responseCode: 0`** → Sentry timed out waiting (~1s
  budget), commonly a serverless cold start; alert webhooks are NOT retried →
  keep the relay's synchronous path tiny and do all GitHub work post-response
  (`after()` / `waitUntil`).
- **Linear action greyed out / plan-gated** → alert-rule → Linear actions require
  a paid Sentry plan in the UI; the API may accept the action anyway (verify it
  actually fires); the Linear integration also requires a **public** Linear team.

## Relay

- **Sentry delivers (2xx) but no `repository_dispatch` ever arrives** → the
  relay's server-side `fetch` sends no `User-Agent`, and the GitHub API rejects
  such requests; curl replays mask this because curl always sends one → keep the
  `User-Agent` header in `ghHeaders` (it's in the template; do not remove).
- **Webhook URL answers 307** → it points at a marketing/apex host whose proxy
  redirects unknown API paths cross-host, dropping the POST body → use the app
  host, and make sure the route is in the auth middleware's public allowlist
  (signature-verified endpoints must never bounce to /login).
- **Relay answers 503** → by design: `SENTRY_WEBHOOK_CLIENT_SECRET` or
  `GITHUB_DISPATCH_TOKEN` missing from the runtime env (see the build-inlining
  and Value-field entries above).

## GitHub Actions / agent

- **Dispatch accepted (204) but no workflow run** → `repository_dispatch` only
  triggers workflows that exist on the repo **default branch**; scaffold-era
  default branches are the classic cause → `gh api -X PATCH repos/<slug>
  -f default_branch=<integration branch>`.
- **Agent run "success", investigated well, but no PR — and
  `permission_denials_count` > 0 in the log** → claude-code-action automation
  mode denies every tool not in `--allowedTools`. Micro-scoped git subcommand
  rules (e.g. `Bash(git push origin fix/:*)`) still fail: compound commands and
  `cd`-prefixed calls don't prefix-match → use the settled allowlist from the
  template (broad `git`, enumerated `gh pr` subcommands, path-scoped file tools)
  plus the prompt's "run everything from repo root, never cd" rule.
- **CI never runs on the agent's PR** → it was created with `GITHUB_TOKEN`
  (deliberate GitHub recursion guard) → create PRs with the fine-grained PAT.
- **PAT calls 404 on the repo** → the token's Resource owner is the user's
  personal account, not the org/account owning the repo; owner cannot be changed
  after creation → make a new token.
- **`gh pr merge --auto` 422s at PR-open** → GitHub (since ~2026-03) rejects
  arming auto-merge until requirements are satisfiable → retry, or poll checks
  and merge explicitly (what the review-response workflow does).
- **A workflow step dies with `failed to run git: fatal: not a git repository`**
  → a `gh pr …` call runs BEFORE `actions/checkout`, so gh has no repo context
  (`gh api repos/<owner>/<repo>/…` with the full path works; `gh pr view` does
  not) → set `GH_REPO: ${{ github.repository }}` at **workflow level**, not
  per-step. Fixing it per-step is how this bug survives: one missed step stalls
  the whole stage.
- **A workflow fix on the integration branch doesn't take effect for an
  already-open agent PR** → `pull_request_review` (and the `pull_request`
  family) run the workflow file from the **PR's HEAD branch**, not the base.
  A branch cut before the fix keeps re-running the old file → merge the
  integration branch into the agent's branch (`gh pr update-branch`, or merge
  and push) before re-triggering. Verify with
  `gh api repos/<slug>/actions/runs/<id> --jq .head_branch`.
- **`Action failed with error: Workflow initiated by non-human actor: <bot>
  (type: Bot). Add bot to allowed_bots list`** → claude-code-action refuses
  bot-triggered runs by default, and the review-response stage is BY DEFINITION
  triggered by the review bot → add `allowed_bots: "<bot>,<bot>[bot]"` to the
  action's `with:` (both spellings: the error prints the bare name, GitHub's
  actor login carries the `[bot]` suffix). Scope it to the review bot; `'*'`
  lets any bot start an agent run.
- **Duplicate agent runs / PRs for one issue** → overlapping webhook deliveries
  pass the relay dedupe simultaneously, and `cancel-in-progress: false` queues
  (not drops) the second run → both layers in the templates are required: relay
  `matching-refs` check AND the workflow's pre-run branch guard.

## Operations

- **Two Claude/agent sessions sharing one working tree** → commits land on
  whichever branch the OTHER session checked out; squash-merges sweep foreign
  commits in silently → one worktree per session, check `git branch
  --show-current` before committing, read the reflog when something looks
  impossible.
- **zsh: `failed to change group ID`** → `GID` is a readonly zsh variable —
  don't use it as a shell var name in probes.
