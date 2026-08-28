#!/usr/bin/env bash
set -euo pipefail

# generate-tickets.sh — Generate Linear tickets from a milestone spec
#
# Usage: .claude/scripts/pipeline/generate-tickets.sh <milestone-slug> [--push]
#   --push: Also push tickets to Linear via curl (requires LINEAR_API_KEY in .claude/.env)
#
# This script:
# 1. Reads .claude/specs/<milestone-slug>/SPEC.md
# 2. Runs /linear-ticket to decompose into parent + sub-issues
# 3. Writes to .claude/tickets/<milestone-slug>/
# 4. Optionally pushes to Linear via curl API

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
CLAUDE_DIR="$REPO_ROOT/.claude"
LOG_DIR="$CLAUDE_DIR/logs"
CONFIG="$CLAUDE_DIR/pipeline.config.yml"

mkdir -p "$LOG_DIR"

MILESTONE_SLUG="${1:-}"
PUSH_TO_LINEAR=false

if [ -z "$MILESTONE_SLUG" ]; then
    echo "Usage: $0 <milestone-slug> [--push]"
    echo ""
    echo "Available milestones with specs:"
    ls -d "$CLAUDE_DIR/specs/"*/ 2>/dev/null | xargs -I{} basename {} || echo "  (none — run spec-milestone.sh first)"
    exit 1
fi

if [ "${2:-}" = "--push" ]; then
    PUSH_TO_LINEAR=true
fi

SPEC_FILE="$CLAUDE_DIR/specs/$MILESTONE_SLUG/SPEC.md"
TICKET_DIR="$CLAUDE_DIR/tickets/$MILESTONE_SLUG"

if [ ! -f "$SPEC_FILE" ]; then
    echo "Error: Spec not found at $SPEC_FILE"
    echo "Run spec-milestone.sh $MILESTONE_SLUG first."
    exit 1
fi

mkdir -p "$TICKET_DIR"

echo "Generating tickets for: $MILESTONE_SLUG"
echo "Spec: $SPEC_FILE"
echo "Output: .claude/tickets/$MILESTONE_SLUG/"
if [ "$PUSH_TO_LINEAR" = true ]; then
    echo "Will push to Linear after generation."
fi
echo ""

# Step 1: Generate ticket files via Claude
# Read the skill template so we can embed it in the prompt
SKILL_TEMPLATE="$CLAUDE_DIR/skills/linear-ticket/SKILL.md"
if [ ! -f "$SKILL_TEMPLATE" ]; then
    echo "Warning: linear-ticket skill template not found at $SKILL_TEMPLATE"
    echo "Tickets may not follow the expected format."
fi

IFS= read -r -d '' PROMPT <<'PROMPT_EOF' || true
You are generating Linear tickets for the "%MILESTONE_SLUG%" milestone.

## Context

Read the spec at: .claude/specs/%MILESTONE_SLUG%/SPEC.md
Also read:
- .claude/context/architecture.md (for tech stack and patterns)
- .claude/context/spec.md (for entity overview)
- .claude/pipeline.config.yml (for Linear config and release mapping)
- .claude/skills/linear-ticket/SKILL.md (for the ticket template and writing guidelines)

## Task

Decompose this milestone into implementable tickets following the linear-ticket skill template format EXACTLY.

## Ticket Format Rules (CRITICAL)

### Parent Issue (README.md) — MUST follow this format:

```
# [Verb] [Feature] — [User Outcome]

## Context
[2-3 sentences. What user workflow does this enable? Why now?]

## Scope
- [ ] [Capability 1]
- [ ] [Capability 2]

## Out of Scope
- [Thing that might be assumed but isn't included]

## Sub-Issues
| # | Title | Depends On | Est. |
|---|-------|-----------|------|
| 1 | [Sub-issue title] | — | S |

Sizes: XS (<2h), S (half day), M (1-2 days), L (3+ days)
```

### Sub-Issues (01-*.md, 02-*.md) — MUST follow this format:

```
# [Verb] [specific deliverable]

## Context
[1-2 sentences. Why this sub-issue exists, how it fits into the parent.]

## Task
[Clear description of what needs to be built/changed. Focus on WHAT, not HOW.]

## Acceptance Criteria
- [ ] [Observable, testable outcome — "User can..." or "System does..."]
- [ ] [3-6 criteria max. More means the ticket is too big.]

## Watch Out For
[ONLY include if there are genuine gotchas. Skip entirely if nothing non-obvious.]
- **[Gotcha name]**: [Why it's surprising and what to do about it]

## Pointers
- `path/to/relevant-file.ts:42` — [what's in it and why it matters]
- `path/to/similar-pattern.ts` — [existing pattern to follow]
```

## CRITICAL FORMAT RULES — VIOLATIONS WILL BE REJECTED

1. **NO metadata headers** — Do NOT include Priority, Estimate, Branch, Depends on, or Blocks lines. These are Linear fields, not description content.
2. **NO Verification sections** — Skip bash commands / test instructions. Acceptance criteria are sufficient.
3. **NO Patterns to Follow sections** — Fold relevant info into Pointers instead.
4. **NO code blocks in the body** — Describe what to build, don't write the code. Reference file paths + line numbers in Pointers.
5. **Titles start with a verb** — Add, Implement, Create, Update, Extract, Configure
6. **Sub-issue titles have NO number prefix** — Write "Extract services from monolith" not "01 — Extract services from monolith"
7. **Acceptance criteria are observable outcomes** — Not implementation steps
8. **Keep parent issues to 1 screen. Keep sub-issues to 2 screens max.**

## Requirements

Each ticket must be AI-agent-implementable:
- **Pointers**: Specific file paths with line numbers (find them via Grep/Glob)
- **Watch Out For**: Genuine gotchas only (skip if none)

Each sub-issue should be:
- A vertical slice (independently demo-able if possible)
- 1-3 days of work
- Individually PR-able into the milestone branch

## Output

Write tickets to:
- .claude/tickets/%MILESTONE_SLUG%/README.md (parent issue)
- .claude/tickets/%MILESTONE_SLUG%/01-*.md, 02-*.md, etc. (sub-issues)
PROMPT_EOF

# Replace placeholders with actual milestone slug
PROMPT="${PROMPT//%MILESTONE_SLUG%/$MILESTONE_SLUG}"

claude -p "$PROMPT" \
    --allowedTools "Read,Write,Glob,Grep" \
    2>&1 | tee "$LOG_DIR/tickets-$MILESTONE_SLUG-$(date +%Y%m%d-%H%M%S).log"

echo ""
echo "Tickets written to: .claude/tickets/$MILESTONE_SLUG/"
echo ""
echo "Generated files:"
ls -la "$TICKET_DIR/" 2>/dev/null || echo "  (check logs for errors)"

# Step 2: Push to Linear via curl API (if --push)
if [ "$PUSH_TO_LINEAR" = true ]; then
    echo ""
    echo "=== Pushing tickets to Linear ==="

    # Source the Linear API helper
    source "$SCRIPT_DIR/linear-api.sh"
    linear_init

    # Get release name for this milestone
    RELEASE=""
    current_slug=""
    while IFS= read -r line; do
        if [[ "$line" =~ "slug:" ]]; then
            current_slug=$(echo "$line" | sed 's/.*slug: //' | tr -d ' ')
        fi
        if [[ "$line" =~ "release:" ]] && [ "$current_slug" = "$MILESTONE_SLUG" ]; then
            RELEASE=$(echo "$line" | sed 's/.*release: //' | tr -d '"' | tr -d "'")
        fi
    done < "$CONFIG"

    # Find or create milestone in Linear
    MILESTONE_ID=""
    if [ -n "$RELEASE" ]; then
        echo "Finding/creating Linear milestone: $RELEASE"
        MILESTONE_ID=$(linear_find_or_create_milestone "$RELEASE")
        if [ -n "$MILESTONE_ID" ]; then
            echo "  Milestone ID: $MILESTONE_ID"
        fi
    fi

    # Calculate deadline (coming Wednesday)
    DEADLINE=$(date -v+wed +%Y-%m-%d 2>/dev/null || date -d "next wednesday" +%Y-%m-%d 2>/dev/null || echo "")

    # ─── Helper: Clean markdown file for Linear description ───
    # Strips: title line, metadata header, verification sections
    clean_for_linear() {
        local file="$1"
        local tmpclean
        tmpclean=$(mktemp)

        # Remove first line (# Title — already used as issue title)
        tail -n +2 "$file" > "$tmpclean"

        # Remove metadata lines (Priority, Estimate, Branch, Depends on, Blocks)
        sed -i.bak \
            -e '/^\*\*Priority:\*\*/d' \
            -e '/^\*\*Estimate:\*\*/d' \
            -e '/^\*\*Branch:\*\*/d' \
            -e '/^\*\*Depends on:\*\*/d' \
            -e '/^\*\*Blocks:\*\*/d' \
            -e '/^\*\*Release:\*\*/d' \
            -e '/^\*\*Team:\*\*/d' \
            -e '/^\*\*Assignee:\*\*/d' \
            "$tmpclean"
        rm -f "${tmpclean}.bak"

        # Remove leading blank lines (macOS-compatible via awk)
        awk 'NF{found=1} found' "$tmpclean" > "${tmpclean}.trimmed"
        mv "${tmpclean}.trimmed" "$tmpclean"

        cat "$tmpclean"
        rm -f "$tmpclean"
    }

    # ─── Helper: Extract clean title (strip # prefix and ticket number prefix) ───
    clean_title() {
        local file="$1"
        head -1 "$file" | sed 's/^#* *//' | sed 's/^[0-9]\{1,2\} — //'
    }

    # Create parent issue from README.md
    PARENT_FILE="$TICKET_DIR/README.md"
    if [ ! -f "$PARENT_FILE" ]; then
        echo "Error: No README.md (parent ticket) found in $TICKET_DIR"
        exit 1
    fi

    PARENT_TITLE=$(clean_title "$PARENT_FILE")
    PARENT_BODY=$(clean_for_linear "$PARENT_FILE")

    echo ""
    echo "Creating parent issue: $PARENT_TITLE"
    PARENT_RESULT=$(linear_create_issue "$PARENT_TITLE" "$PARENT_BODY" "$DEADLINE" "" "$MILESTONE_ID")
    PARENT_ID=$(echo "$PARENT_RESULT" | cut -d'|' -f1)
    PARENT_IDENT=$(echo "$PARENT_RESULT" | cut -d'|' -f2)
    PARENT_URL=$(echo "$PARENT_RESULT" | cut -d'|' -f3)
    echo "  Created: $PARENT_IDENT → $PARENT_URL"

    # Create sub-issues from numbered files
    for sub_file in "$TICKET_DIR"/[0-9]*.md; do
        [ -f "$sub_file" ] || continue
        SUB_TITLE=$(clean_title "$sub_file")
        SUB_BODY=$(clean_for_linear "$sub_file")

        echo ""
        echo "Creating sub-issue: $SUB_TITLE"
        SUB_RESULT=$(linear_create_sub_issue "$PARENT_ID" "$SUB_TITLE" "$SUB_BODY" "$DEADLINE" "" "$MILESTONE_ID")
        SUB_IDENT=$(echo "$SUB_RESULT" | cut -d'|' -f2)
        SUB_URL=$(echo "$SUB_RESULT" | cut -d'|' -f3)
        echo "  Created: $SUB_IDENT → $SUB_URL"
    done

    echo ""
    echo "=== All tickets pushed to Linear ==="
    echo "Parent: $PARENT_IDENT ($PARENT_URL)"
    # Machine-readable output for chaining with plan.sh → execute.sh
    echo "PARENT_ISSUE=$PARENT_IDENT"
fi
