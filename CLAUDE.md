# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Resources & Where to Look

| Resource | Location |
|----------|----------|
| Project specification | `context/spec.md` |
| Architecture overview | `context/architecture.md` |
| Learnings & gotchas | `context/learnings.md` |
| Progress log | `context/progress.md` |
| Operating principles | `context/principles.md` |
| Business context | `context/business.md` |
| Figma designs | `context/figma.md` |
| Roadmap | `context/roadmap.md` |
| Skills | `skills/` |
| API keys | `.env` |

> **Note:** When this repo is pulled into a project via `git subtree --prefix=.claude`, these paths resolve relative to `.claude/` in the consumer repo.

## Context Tracking

After writing any code, immediately update all relevant files in `context/`. Each file and its purpose:

- **`spec.md`**: implementation progress, scope, and the current expected behavior
- **`architecture.md`**: all architecture decisions and rationale
- **`learnings.md`**: gotchas, patterns, constraints, tips — "things you wish you'd known at the start"
- **`progress.md`**: what was done, what's next, blockers
- **`principles.md`**: decision-making frameworks and operating principles
- **`business.md`**: business context, goals, stakeholder expectations
- **`figma.md`**: design specs, links, and design decisions
- **`roadmap.md`**: technical roadmap items and delivery status

**Note any deviations from the original spec and justify them.**

> **Hard requirement**: `spec.md` and `architecture.md` must never contradict each other.

## Code Design Policy

- **Never create fallback methods or behavior** that are not defined in `spec.md`
- If a case isn't specified, let the code fail. **Do not invent behavior**

## Cybersecurity

- **Never place API keys, passwords, tokens, or secrets directly in code**
- Always load secrets from `.env` and import them at runtime
