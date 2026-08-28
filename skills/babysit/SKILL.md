---
name: babysit
description: Watch an open PR to completion — honor the repo's review gates (bots, required checks) defined once in context/conventions.md, fix failing CI, address review comments.
---

Shepherd the currently open PR until it is mergeable, honoring **this repo's** gates.

## Conventions

Read `.claude/context/conventions.md` → section `## review-gates`. If present, use it and skip discovery. If missing, run ship's Step 0 setup (at minimum for this section): documented gates in `CLAUDE.md`/`context/` docs win; otherwise introspect (`gh pr view <n> --json statusCheckRollup` for required checks; reviews on recently merged PRs to spot a bot that consistently posts — treat it as a gate even if not branch-protected; merge style of recent PRs; whether merge triggers a deploy per the CI workflows); ask the user if still unclear; write the answers to the file.

`## review-gates` fields: review bot(s) + policy (e.g. "never merge before <bot> clears") · merge style (squash/merge) · merge-triggers-deploy (yes/no + which workflow).

## Loop

1. **Find the PR.** `gh pr view --json number,state,headRefName` (or the number given).
2. **Wait for the review bot(s)**, if any. Findings → read every inline comment, verify each claim before changing code (don't blindly apply), fix, push, wait for the re-review. Every push re-triggers most bots — re-check after each fix.
3. **Watch CI.** `gh pr checks <n> --watch`. Red → `gh run view <id> --log-failed`, fix the root cause, push. Repeat.
4. **Address human review comments** with the same rigor: verify, fix, reply.
5. **Done state.** CI green + all gates cleared + no unresolved comments → report ready. **Merging is the user's call** unless explicitly delegated; then merge with the repo's merge style. If merge triggers a deploy, watch it to green before calling the change shipped.

If a PR was merged before a gate finished, check its post-merge bot comments and fix findings in a follow-up.
