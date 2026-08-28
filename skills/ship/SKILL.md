---
name: ship
description: Take a finished change from diff to merged PR. Use when the user says "ship it", "ship this", "let's ship", "get this merged", or asks to take the current change through quality checks, PR, and review to merge.
---

0. **First run only:** if `.claude/context/conventions.md` is missing, define the project's conventions **once** — one discovery pass (repo docs → `gh`/code introspection → ask the user to confirm anything unclear), then write the file with the sections `## branch-flow`, `## review-gates`, `## design`, `## pr-authoring` (each sub-skill documents its section's fields) and commit it with the eventual PR. Every later run — and every standalone sub-skill run — reads this file instead of re-discovering, saving time and tokens.

1. Run `/simplify` — Code quality pass.
2. Run `/verify` — Edge-case sweep, reliability checklist, drive change end-to-end. Tests passing ≠ feature working.
3. Run `/design` — Design check if the diff touched the UI.
4. Run `/pr` — Commit, push, open a PR.
5. Run `/babysit` — Watch PR, fix failing CI, address comments.
