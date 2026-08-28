---
name: design
description: Design check for a diff that touched the UI — verify changed screens against the project's design source of truth, theme tokens, and component/icon conventions (defined once in context/conventions.md).
---

Run this only when the current diff touches UI code. If it doesn't, say so and stop.

## Conventions

Read `.claude/context/conventions.md` → section `## design`. If present, use it and skip discovery. If missing, run ship's Step 0 setup (at minimum for this section): documented design rules in `CLAUDE.md`/`context/` docs (commonly a Figma/design doc and a learnings doc) win; otherwise introspect (theme/token source: Tailwind theme/config, CSS variables, token files; icon convention: grep existing imports for the library and import path/barrel; any designated showcase/sample-data area); flag undocumented gaps to the user; write the answers to the file.

`## design` fields: design source of truth (e.g. Figma links doc) · theme/token source · component & icon rules · showcase area (where sample data is allowed).

## Checklist

1. **Scope the diff.** `git diff --stat` (or the PR diff) → changed UI files and the screens/components they render.
2. **Design source of truth.** If the changed screen has a design reference, compare against it (use design tools if connected). Net-new UI with no reference: flag for the project's design process rather than inventing visual design.
3. **Tokens, not hardcoded values.** Colors/spacing/typography from the project's theme source. Flag raw hex, arbitrary sizes, or utilities that don't exist in the theme (many setups fail silently on unknown utilities).
4. **Component & icon conventions.** Use the project's established primitives and icon library/import path — no parallel one-off implementations or off-convention imports.
5. **Honest empty states.** New widgets/views render a real empty state — never mock/sample data outside the designated showcase area.
6. **Frontend correctness sweep:** data-vs-display mismatches, label-vs-key confusion, time-dependent values (`Date.now()`/`new Date()`) in SSR render paths, selection-state vs filter-state mixups, layout refactors silently dropping props.
7. **Look at it.** If a dev server or deployed environment is available, render the changed screen and eyeball it (screenshot if headless). A diff that typechecks can still look broken.

Report findings as a short list: file → issue → suggested fix. No findings → say the design check is clean and move on.
