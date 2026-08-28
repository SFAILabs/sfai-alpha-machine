#!/usr/bin/env bash
set -euo pipefail

# spec-milestone.sh — Two-phase milestone specification
#
# Usage:
#   ./spec-milestone.sh interview <milestone-slug>   # Phase 1: interactive interview
#   ./spec-milestone.sh generate  <milestone-slug>   # Phase 2: autonomous spec generation
#
# Phase 1 (interview):
#   Launches an interactive Claude session that interviews you about the milestone.
#   Saves structured answers to .claude/specs/<slug>/INTERVIEW.md
#
# Phase 2 (generate):
#   Reads INTERVIEW.md + codebase context, autonomously writes SPEC.md.
#   Runs non-interactively (claude -p).

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
CLAUDE_DIR="$REPO_ROOT/.claude"
ROADMAP="$CLAUDE_DIR/context/roadmap.md"
LOG_DIR="$CLAUDE_DIR/logs"
CONFIG="$CLAUDE_DIR/pipeline.config.yml"

mkdir -p "$LOG_DIR"

usage() {
    echo "Usage: $0 <command> <milestone-slug>"
    echo ""
    echo "Commands:"
    echo "  interview  Phase 1: interactive interview (saves INTERVIEW.md)"
    echo "  generate   Phase 2: autonomous spec generation (reads INTERVIEW.md, writes SPEC.md)"
    echo ""
    echo "Available milestones (from pipeline.config.yml):"
    grep "slug:" "$CONFIG" | sed 's/.*slug: /  /'
    exit 1
}

if [ -z "${1:-}" ] || [ -z "${2:-}" ]; then
    usage
fi

COMMAND="$1"
MILESTONE_SLUG="$2"
SPEC_DIR="$CLAUDE_DIR/specs/$MILESTONE_SLUG"
INTERVIEW_FILE="$SPEC_DIR/INTERVIEW.md"
SPEC_FILE="$SPEC_DIR/SPEC.md"

if [ ! -f "$ROADMAP" ]; then
    echo "Error: roadmap.md not found. Run ingest-roadmap.sh first."
    exit 1
fi

mkdir -p "$SPEC_DIR"

# ─── Phase 1: Interactive Interview ─────────────────────────────────────────

run_interview() {
    echo "╔══════════════════════════════════════════════════╗"
    echo "║  Phase 1: Milestone Interview                   ║"
    echo "║  Milestone: $MILESTONE_SLUG"
    echo "║  Output: .claude/specs/$MILESTONE_SLUG/INTERVIEW.md"
    echo "╚══════════════════════════════════════════════════╝"
    echo ""
    echo "This will start an interactive Claude session."
    echo "Answer the interview questions. When done, Claude saves INTERVIEW.md."
    echo "Then run: $0 generate $MILESTONE_SLUG"
    echo ""

    IFS= read -r -d '' INTERVIEW_PROMPT <<'PROMPT_EOF' || true
You are conducting a specification interview for the "MILESTONE_PLACEHOLDER" milestone.

## Your Task

1. Read .claude/context/roadmap.md and find the "MILESTONE_PLACEHOLDER" milestone
2. Read .claude/context/architecture.md and .claude/context/spec.md for technical context
3. Read .claude/context/figma.md for any design specs
4. Scan the codebase to understand existing patterns

Then conduct a structured interview with the user, covering these topics:

### Interview Topics (ask 3-4 questions per round)

**Round 1 — Demo & User Experience:**
- What should the customer see when this milestone is demo'd on Vercel preview?
- What's the end-to-end user flow?
- What are the key screens/interactions?

**Round 2 — Technical Scope:**
- What data model changes are needed?
- What API endpoints are new or modified?
- What existing components/pages are affected?

**Round 3 — Acceptance Criteria & Edge Cases:**
- What are the testable assertions for each feature?
- What edge cases matter?
- What should explicitly NOT be in scope?

**Round 4 — Dependencies & Risks:**
- What other milestones does this depend on or block?
- What's the riskiest part?
- Any open questions for the customer?

Continue interviewing until all topics are thoroughly covered. After each round, assess completeness.

## When Complete

When the user confirms the interview is done, write a structured summary to:
  .claude/specs/MILESTONE_PLACEHOLDER/INTERVIEW.md

The INTERVIEW.md must have these sections:

# Interview: MILESTONE_PLACEHOLDER

## Demo Vision
[What the customer sees]

## User Flows
[Step-by-step flows]

## Technical Decisions
[Architecture/data model/API decisions made]

## Acceptance Criteria
[Testable assertions per feature]

## Scope Boundaries
[What's in scope, what's explicitly out]

## UI/UX Requirements
[Screens, components, Figma links]

## Dependencies & Risks
[Blockers, risks, open questions]

## Raw Q&A Log
[All questions asked and answers given, for traceability]

## Rules
- Ask non-obvious, tradeoff-oriented questions (not yes/no)
- Reference what you find in the codebase (don't ask about things you can look up)
- Do NOT invent behavior — if something is ambiguous, ask
- Keep momentum: 3-4 questions per round, move fast
PROMPT_EOF

    # Replace placeholder with actual milestone slug
    INTERVIEW_PROMPT="${INTERVIEW_PROMPT//MILESTONE_PLACEHOLDER/$MILESTONE_SLUG}"

    # Launch interactive Claude session
    # Positional argument sends the initial message, then user can interact
    # Note: no pipe to tee — piping would break interactive TTY/stdin
    cd "$REPO_ROOT"
    LOG_FILE="$LOG_DIR/interview-$MILESTONE_SLUG-$(date +%Y%m%d-%H%M%S).log"
    echo "Logging to: $LOG_FILE"
    echo "(Use 'script' or terminal scrollback for full transcript)"
    echo ""
    claude "$INTERVIEW_PROMPT"

    echo ""
    if [ -f "$INTERVIEW_FILE" ]; then
        echo "Interview saved to: .claude/specs/$MILESTONE_SLUG/INTERVIEW.md"
        echo "Next step: $0 generate $MILESTONE_SLUG"
    else
        echo "Warning: INTERVIEW.md was not created."
        echo "You may need to re-run the interview or create it manually."
    fi
}

# ─── Phase 2: Autonomous Spec Generation ────────────────────────────────────

run_generate() {
    if [ ! -f "$INTERVIEW_FILE" ]; then
        echo "Error: INTERVIEW.md not found at $INTERVIEW_FILE"
        echo "Run the interview first: $0 interview $MILESTONE_SLUG"
        exit 1
    fi

    echo "╔══════════════════════════════════════════════════╗"
    echo "║  Phase 2: Spec Generation (autonomous)          ║"
    echo "║  Milestone: $MILESTONE_SLUG"
    echo "║  Input:  .claude/specs/$MILESTONE_SLUG/INTERVIEW.md"
    echo "║  Output: .claude/specs/$MILESTONE_SLUG/SPEC.md"
    echo "╚══════════════════════════════════════════════════╝"
    echo ""

    IFS= read -r -d '' GENERATE_PROMPT <<'PROMPT_EOF' || true
You are generating a production-ready specification for the "MILESTONE_PLACEHOLDER" milestone.

## Inputs

Read ALL of these files:
1. .claude/specs/MILESTONE_PLACEHOLDER/INTERVIEW.md — structured interview answers (PRIMARY INPUT)
2. .claude/context/roadmap.md — roadmap context for this milestone
3. .claude/context/architecture.md — current architecture
4. .claude/context/spec.md — existing project spec
5. .claude/context/figma.md — design specs and links

Also scan the codebase to identify:
- Existing file paths that will be modified
- Current data models and API patterns
- Component structure and naming conventions

## Task

Synthesize the interview answers + codebase context into a comprehensive SPEC.md.

## Required Sections

Write the spec to: .claude/specs/MILESTONE_PLACEHOLDER/SPEC.md

The spec must follow this structure:

# Spec: MILESTONE_PLACEHOLDER

## Overview
[1-paragraph summary of what this milestone delivers]

## Demo Criteria
[What does the customer see when this milestone is demo'd?]
[Vercel preview walkthrough — step by step]

## User Stories
[As a <role>, I want <goal> so that <benefit>]

## Acceptance Criteria
[For each feature: testable assertions specific enough for an AI agent to implement and verify]
[Format: GIVEN <context> WHEN <action> THEN <result>]

## Data Model Changes
[New entities, fields, relationships]
[Reference existing models in the codebase]

## API Contracts
[New or modified endpoints]
[Request/response shapes]

## UI/UX Requirements
[Screens and components]
[Link to Figma where available]
[Interactive states, loading, error, empty states]

## File Change Map
[List of files expected to be created or modified, grouped by feature]

## Scope Boundaries
[What is explicitly OUT of scope for this milestone]

## Dependencies
[Other milestones this depends on or blocks]
[External dependencies (APIs, services)]

## Risks & Open Questions
[Known risks and mitigation strategies]
[Unresolved questions that need customer input]

## Rules
- Every acceptance criterion must be specific enough for an AI agent to implement without asking follow-up questions
- Include concrete file paths from the codebase (not guesses)
- Do NOT invent behavior not covered in the interview or roadmap
- If the interview left gaps, note them in "Risks & Open Questions" — do not fill them with assumptions
- The spec must not contradict architecture.md or spec.md
PROMPT_EOF

    # Replace placeholder with actual milestone slug
    GENERATE_PROMPT="${GENERATE_PROMPT//MILESTONE_PLACEHOLDER/$MILESTONE_SLUG}"

    cd "$REPO_ROOT"
    claude -p "$GENERATE_PROMPT" \
        --allowedTools "Read,Write,Glob,Grep,Edit" \
        2>&1 | tee "$LOG_DIR/generate-spec-$MILESTONE_SLUG-$(date +%Y%m%d-%H%M%S).log"

    echo ""
    if [ -f "$SPEC_FILE" ]; then
        echo "Spec written to: .claude/specs/$MILESTONE_SLUG/SPEC.md"
        echo "Next step: .claude/scripts/pipeline/generate-tickets.sh $MILESTONE_SLUG"
    else
        echo "Warning: SPEC.md was not created. Check the log for errors."
    fi
}

# ─── Command Router ──────────────────────────────────────────────────────────

case "$COMMAND" in
    interview)
        run_interview
        ;;
    generate)
        run_generate
        ;;
    *)
        echo "Unknown command: $COMMAND"
        usage
        ;;
esac
