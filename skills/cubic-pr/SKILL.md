---
name: cubic-pr
description: "[Superseded] Open a PR for cubic.dev review. Use /pr instead — it handles the required-author account switch (and restore) via the project's context/conventions.md `## pr-authoring` section, plus branch flow, pre-flight checks, and collateral."
---

**Superseded — run `/pr`.**

The account-switch dance this skill performed (author the PR as the company account so cubic.dev reviews it, then restore the personal account) now lives in `/pr` step 5, driven by the project's `.claude/context/conventions.md` → `## pr-authoring` section. Define it once there (ship's Step 0 does this on first run) and `/pr` handles the rest.
