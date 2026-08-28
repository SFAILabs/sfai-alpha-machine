# Architecture — decision record

Researched and built 2026-08-24 on iUSCAN (SFAILabs/iUSCAN PRs #177–#184;
planted-bug drill passed end to end same day). Full research report with sources:
https://claude.ai/code/artifact/05ee8995-ca8a-4201-867c-2fe8a33d8e37

## The chosen shape: Sentry as the brain, Claude as the hands, Actions as the spine

Sentry Seer auto-scans every issue and scores fixability — telemetry-native
triage nothing external can replicate. The fix itself is made by
`anthropics/claude-code-action` in the repo's own CI, because only there can it
follow house rules: base branch, migration policy, PR/commit conventions,
test-first verification, and a security model the project controls. The glue is
a tiny in-app relay (webhook → `repository_dispatch`) — ~130 lines, no infra.

## Alternatives rejected (and when to revisit)

- **Seer end-to-end** (Seer opens the PRs; $40/mo per active contributor; can
  target a custom working branch): least glue, but unattended-PR quality has
  little independent verification and it cannot follow house conventions.
  Revisit if Seer's PR mode matures — it would replace only the fix stage.
- **Codex cloud**: no official API to start cloud tasks (only @mentions/
  Linear/Slack events); the supported CI path (`openai/codex-action`) mirrors
  the Claude pattern without adding anything here.
- **Linear-agent routing** (Sentry → Linear issue → delegate to an agent in
  Linear's directory): elegant per-ticket visibility, but Claude Code needs a
  third-party bridge (Cyrus), adding a moving part per fix. Revisit once the
  core loop is boring.

## Rollout phases (per project)

1. **Instrument** — SDK, environment split, source maps.
2. **Visibility week** — Sentry↔GitHub↔Linear wired, Seer scanning, no agent.
   Watch real signal; tune alert conditions.
3. **Agent loop, calibrated** — full pipeline, auto-merge OFF, human merges
   every agent PR.
4. **Full auto** — flip auto-merge; humans only verify on the integration
   environment and promote.

## Cost (2026-08 prices)

Sentry Team plan + optional Seer add-on ($40/mo per active contributor) +
Claude API per fix (Sonnet 5: typically well under $5/fix; review-triage runs
similar) + paid GitHub plan if branch protection is wanted on private repos.
Expected volume on a small production app: a few runs a week.

## Known deliberate properties

- Alert conditions are first-seen OR regression only — steady-state noise never
  triggers runs.
- Seer automation stops at "Root Cause" — one fixer (Claude), no duplicate PRs.
- The pipeline's own failures are visible as red Actions runs and Slack
  escalations; the alert rule's email action is the fallback when the machine
  path drops an alert.
- The human "verify & promote" step is load-bearing, not vestigial: it is the
  only gate between agent-written code and production.
