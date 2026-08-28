---
name: pr
description: Commit, push, and open a pull request following the current repo's branch flow, conventions, and PR-authoring policy (defined once in context/conventions.md by ship's Step 0).
---

Take the current working-tree changes to an open PR, following **this repo's** conventions. Never assume a branch flow.

## Conventions

Read `.claude/context/conventions.md` → sections `## branch-flow` and `## pr-authoring`. If present, use them and skip discovery. If missing, run ship's Step 0 setup (at minimum for these sections): discover from repo docs (`CLAUDE.md`, `context/`), then introspection (`gh repo view --json defaultBranchRef`; `gh pr list --state merged --limit 5 --json baseRefName,title` for the real PR target and title style; package scripts / CI workflows for pre-flight commands — watch for promotion-only branches), then ask the user; write the answers to the file and commit it with this PR.

`## branch-flow` fields: integration branch (PR base) · production branch + policy · commit style · pre-flight commands · required collateral (docs/changelog that must accompany code).
`## pr-authoring` fields: required author account, if any (e.g. a company account the review bot is licensed to) · restore-to account.

## Steps

1. **Branch.** If on the integration/default branch or an unrelated one, create a feature branch off the latest integration branch. Never commit directly to integration or production branches.
2. **Pre-flight.** Run the project's checks for the touched packages. Don't push red.
3. **Collateral.** Include the required accompanying updates in the same PR.
4. **Commit.** Match the repo's commit style; body explains the why; respect repo rules about what may not appear in code/comments. Add the Co-Authored-By trailer if authored with Claude.
5. **Authoring account.** If `## pr-authoring` names a required author and `gh auth status` shows a different active account: hard-stop checks first (required account authenticated — if not, ask the user to `gh auth login`, never run it yourself; restore-target identifiable — if ambiguous, ask, don't guess), then `gh auth switch --user <required>` → push + create → **always** `gh auth switch` back to the previous account, even if a step failed.
6. **Push + open PR.** `git push -u origin <branch>`, then `gh pr create --base <integration-branch> ...` — pass `--base` explicitly. Body: what changed, why, how verified.
7. **Hand off to `/babysit`** — do not merge here.
