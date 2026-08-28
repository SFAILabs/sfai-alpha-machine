#!/usr/bin/env bash
set -euo pipefail

# execute.sh — Execute the next sub-issue of a Linear parent ticket
#
# Usage:
#   execute.sh <parent-issue-id> [options]
#   execute.sh SFAI-42                            # Execute next sub-issue
#   execute.sh SFAI-42 --dry-run                  # Show what would happen
#   execute.sh SFAI-42 --milestone-slug <slug>    # Explicit milestone slug
#   execute.sh --legacy-mode [--dry-run]           # Project-wide query (backward compat)
#
# Options:
#   --dry-run             Show what would be done without executing
#   --skip-health-check   Skip prerequisite validation
#   --milestone-slug <s>  Override milestone slug (otherwise uses first active from config)
#   --legacy-mode         Query project-wide instead of by parent (backward compat)
#
# Flow:
#   1. Resolve parent issue from Linear
#   2. Find next "Todo" sub-issue of that parent
#   3. Look up milestone branch from config
#   4. Create git worktree, run claude --task
#   5. Lint + E2E validation
#   6. Push, create PR, update Linear status

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
CLAUDE_DIR="$REPO_ROOT/.claude"
CONFIG="$CLAUDE_DIR/pipeline.config.yml"
LOG_DIR="$CLAUDE_DIR/logs"
STATE_DIR="$CLAUDE_DIR/state"
TIMESTAMP=$(date +%Y%m%d-%H%M%S)
LOG_FILE="$LOG_DIR/execute-$TIMESTAMP.log"
LOCK_FILE="$STATE_DIR/implementing.lock"

# Parse arguments
PARENT_IDENTIFIER=""
DRY_RUN=false
SKIP_HEALTH_CHECK=false
MILESTONE_SLUG=""
LEGACY_MODE=false

while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) DRY_RUN=true; shift ;;
        --skip-health-check) SKIP_HEALTH_CHECK=true; shift ;;
        --milestone-slug) MILESTONE_SLUG="${2:-}"; shift 2 ;;
        --legacy-mode) LEGACY_MODE=true; shift ;;
        --*) echo "Unknown option: $1" >&2; exit 1 ;;
        *) PARENT_IDENTIFIER="$1"; shift ;;
    esac
done

if [ -z "$PARENT_IDENTIFIER" ] && [ "$LEGACY_MODE" = false ]; then
    echo "Usage: $0 <parent-issue-id> [--dry-run] [--skip-health-check] [--milestone-slug <slug>]"
    echo ""
    echo "Examples:"
    echo "  $0 SFAI-42                   # Execute next sub-issue of SFAI-42"
    echo "  $0 SFAI-42 --dry-run         # Show what would happen"
    echo "  $0 --legacy-mode             # Project-wide query (backward compat)"
    exit 1
fi

mkdir -p "$LOG_DIR" "$STATE_DIR"

log() {
    echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG_FILE"
}

log "=== execute.sh starting ==="

if [ ! -f "$CONFIG" ]; then
    log "Error: .claude/pipeline.config.yml not found"
    exit 1
fi

# --- Health check ---
if [ "$SKIP_HEALTH_CHECK" = false ] && [ "$DRY_RUN" = false ]; then
    log "Running health check..."
    if ! "$SCRIPT_DIR/health-check.sh" 2>&1 | tee -a "$LOG_FILE"; then
        log "Health check failed. Aborting."
        exit 1
    fi
fi

# --- Crash recovery: check for stale lock ---
if [ -f "$LOCK_FILE" ]; then
    STALE_TICKET=$(head -1 "$LOCK_FILE")
    STALE_PID=$(sed -n '2p' "$LOCK_FILE" 2>/dev/null || echo "")
    log "Found lock file for ticket: $STALE_TICKET (PID: ${STALE_PID:-unknown})"

    if [ -n "$STALE_PID" ] && kill -0 "$STALE_PID" 2>/dev/null; then
        log "Previous execution is still running (PID $STALE_PID). Aborting."
        exit 0
    fi

    log "Previous process is dead. Cleaning up stale lock..."
    STALE_BRANCH=$(sed -n '3p' "$LOCK_FILE" 2>/dev/null || echo "")
    if [ -n "$STALE_BRANCH" ] && git ls-remote --exit-code --heads origin "$STALE_BRANCH" >/dev/null 2>&1; then
        log "Stale branch $STALE_BRANCH exists on remote — previous run may have partially succeeded"
    fi

    STALE_WORKTREE="$CLAUDE_DIR/worktrees/$STALE_TICKET"
    if [ -d "$STALE_WORKTREE" ]; then
        git worktree remove "$STALE_WORKTREE" --force 2>/dev/null || rm -rf "$STALE_WORKTREE"
        log "Cleaned up stale worktree"
    fi
    rm -f "$LOCK_FILE"
fi

# --- Source Linear API and initialize ---
source "$SCRIPT_DIR/linear-api.sh"

log "Initializing Linear API..."
linear_init 2>&1 | while read -r line; do log "  $line"; done

# --- Resolve milestone from config ---

find_active_milestone() {
    local target_slug="${1:-}"
    local found_slug="" found_branch=""
    local current_slug="" current_branch=""

    while IFS= read -r line; do
        if [[ "$line" =~ "slug:" ]]; then
            current_slug=$(echo "$line" | sed 's/.*slug: //' | tr -d ' ')
        fi
        if [[ "$line" =~ "branch:" ]]; then
            current_branch=$(echo "$line" | sed 's/.*branch: //' | tr -d ' ')
        fi
        if [[ "$line" =~ "status:" ]]; then
            local status
            status=$(echo "$line" | sed 's/.*status: //' | tr -d ' ')

            if [ -n "$target_slug" ]; then
                # Match specific slug
                if [ "$current_slug" = "$target_slug" ]; then
                    found_slug="$current_slug"
                    found_branch="$current_branch"
                    break
                fi
            else
                # Find first active milestone
                if [ "$status" = "in-progress" ] || [ "$status" = "pending" ]; then
                    if [ -z "$found_slug" ]; then
                        found_slug="$current_slug"
                        found_branch="$current_branch"
                    fi
                fi
            fi
        fi
    done < "$CONFIG"

    echo "$found_slug|$found_branch"
}

if [ -n "$MILESTONE_SLUG" ]; then
    MILESTONE_RESULT=$(find_active_milestone "$MILESTONE_SLUG")
else
    MILESTONE_RESULT=$(find_active_milestone)
fi

ACTIVE_SLUG=$(echo "$MILESTONE_RESULT" | cut -d'|' -f1)
ACTIVE_BRANCH=$(echo "$MILESTONE_RESULT" | cut -d'|' -f2)

if [ -z "$ACTIVE_SLUG" ]; then
    log "No active milestone found (all completed or none configured)"
    exit 0
fi

log "Active milestone: $ACTIVE_SLUG (branch: $ACTIVE_BRANCH)"

# --- Find next ticket ---

LINEAR_ISSUE_ID=""
LINEAR_ISSUE_IDENT=""
NEXT_TICKET=""
TICKET_CONTENT=""
FEAT_BRANCH=""

if [ "$LEGACY_MODE" = true ]; then
    # Legacy mode: project-wide query (backward compat with implement-next-ticket.sh)
    log "Legacy mode: querying project-wide for next Todo sub-issue..."
    NEXT_TODO=$(linear_next_todo)
else
    # Normal mode: query sub-issues of specific parent
    log "Resolving parent issue: $PARENT_IDENTIFIER..."
    PARENT_DATA=$(linear_resolve_issue "$PARENT_IDENTIFIER")

    if [ -z "$PARENT_DATA" ] || [ "$PARENT_DATA" = "null" ]; then
        log "Error: Could not resolve parent issue $PARENT_IDENTIFIER"
        exit 1
    fi

    PARENT_ID=$(echo "$PARENT_DATA" | jq -r '.id')
    PARENT_TITLE=$(echo "$PARENT_DATA" | jq -r '.title')
    log "Parent: $PARENT_IDENTIFIER — $PARENT_TITLE"

    # Show sub-issue summary
    SUB_ISSUES=$(linear_get_sub_issues "$PARENT_ID")
    TOTAL=$(echo "$SUB_ISSUES" | jq 'length')
    TODO_COUNT=$(echo "$SUB_ISSUES" | jq '[.[] | select(.state.type == "unstarted")] | length')
    DONE_COUNT=$(echo "$SUB_ISSUES" | jq '[.[] | select(.state.type == "completed")] | length')
    log "Sub-issues: $TOTAL total, $TODO_COUNT todo, $DONE_COUNT done"

    log "Querying next Todo sub-issue of $PARENT_IDENTIFIER..."
    NEXT_TODO=$(linear_next_todo_for_parent "$PARENT_ID")
fi

if [ -n "$NEXT_TODO" ] && [ "$NEXT_TODO" != "null" ]; then
    LINEAR_ISSUE_ID=$(echo "$NEXT_TODO" | jq -r '.id')
    LINEAR_ISSUE_IDENT=$(echo "$NEXT_TODO" | jq -r '.identifier')
    NEXT_TICKET=$(echo "$NEXT_TODO" | jq -r '.identifier' | tr '[:upper:]' '[:lower:]' | tr ' ' '-')
    TICKET_CONTENT=$(echo "$NEXT_TODO" | jq -r '"# " + .title + "\n\n" + (.description // "")')
    FEAT_BRANCH="feat/$ACTIVE_SLUG/$NEXT_TICKET"
    log "Found ticket: $LINEAR_ISSUE_IDENT — $(echo "$NEXT_TODO" | jq -r '.title')"
else
    # Fallback to local ticket files
    log "No Linear tickets found, falling back to local ticket files..."
    TICKET_DIR="$CLAUDE_DIR/tickets/$ACTIVE_SLUG"
    if [ ! -d "$TICKET_DIR" ]; then
        log "No tickets found at .claude/tickets/$ACTIVE_SLUG"
        log "All sub-issues implemented or in progress."
        exit 0
    fi

    for ticket_file in "$TICKET_DIR"/[0-9]*.md; do
        [ -f "$ticket_file" ] || continue
        ticket_basename=$(basename "$ticket_file" .md)
        feat_branch="feat/$ACTIVE_SLUG/$ticket_basename"

        if git show-ref --verify --quiet "refs/heads/$feat_branch" 2>/dev/null || \
           git ls-remote --exit-code --heads origin "$feat_branch" >/dev/null 2>&1; then
            log "Skipping $ticket_basename (branch exists)"
            continue
        fi

        NEXT_TICKET="$ticket_basename"
        TICKET_CONTENT=$(cat "$ticket_file")
        FEAT_BRANCH="$feat_branch"
        break
    done
fi

if [ -z "$NEXT_TICKET" ]; then
    log "No remaining tickets for milestone $ACTIVE_SLUG. All implemented or in progress."
    exit 0
fi

log "Next ticket: $NEXT_TICKET"

if [ "$DRY_RUN" = true ]; then
    log "[DRY RUN] Would implement: $NEXT_TICKET"
    log "[DRY RUN] Branch: $FEAT_BRANCH → $ACTIVE_BRANCH"
    log "[DRY RUN] Linear issue: ${LINEAR_ISSUE_IDENT:-local}"
    log "[DRY RUN] Parent: ${PARENT_IDENTIFIER:-project-wide}"
    exit 0
fi

# --- Acquire lock ---
printf '%s\n%s\n%s\n' "$NEXT_TICKET" "$$" "$FEAT_BRANCH" > "$LOCK_FILE"
log "Lock acquired for $NEXT_TICKET (PID $$)"

WORKTREE_DIR=""
cleanup() {
    local exit_code=$?
    cd "$REPO_ROOT" 2>/dev/null || true
    if [ -d "${WORKTREE_DIR:-}" ]; then
        git worktree remove "$WORKTREE_DIR" --force 2>/dev/null || true
    fi
    rm -f "$LOCK_FILE"
    if [ "$exit_code" -ne 0 ]; then
        log "Exiting with code $exit_code"
    fi
}
trap cleanup EXIT

# Mark "In Progress" in Linear
if [ -n "$LINEAR_ISSUE_ID" ]; then
    log "Marking $LINEAR_ISSUE_IDENT as In Progress..."
    linear_set_status "$LINEAR_ISSUE_ID" "in_progress" 2>&1 | while read -r line; do log "  $line"; done
fi

# Read timeout from config
TIMEOUT_MINUTES=$(grep "timeout_minutes:" "$CONFIG" | sed 's/.*timeout_minutes: //' | tr -d ' ')
TIMEOUT_MINUTES="${TIMEOUT_MINUTES:-30}"

cd "$REPO_ROOT"

# Ensure milestone branch is up to date
git fetch origin "$ACTIVE_BRANCH" 2>/dev/null || true

# Create worktree for isolated implementation
WORKTREE_DIR="$CLAUDE_DIR/worktrees/$NEXT_TICKET"
mkdir -p "$(dirname "$WORKTREE_DIR")"

if [ -d "$WORKTREE_DIR" ]; then
    log "Cleaning up stale worktree at $WORKTREE_DIR"
    git worktree remove "$WORKTREE_DIR" --force 2>/dev/null || rm -rf "$WORKTREE_DIR"
fi

log "Creating worktree at $WORKTREE_DIR"
git worktree add -b "$FEAT_BRANCH" "$WORKTREE_DIR" "origin/$ACTIVE_BRANCH"

# Load conventions file if it exists
CONVENTIONS_FILE="$CLAUDE_DIR/conventions.md"
CONVENTIONS_BLOCK=""
if [ -f "$CONVENTIONS_FILE" ]; then
    CONVENTIONS_BLOCK="## Project Conventions (MUST follow these exactly)

$(cat "$CONVENTIONS_FILE")

"
    log "Loaded conventions from .claude/conventions.md"
fi

# --- Run Claude Code in the worktree ---
log "Running claude --task (timeout: ${TIMEOUT_MINUTES}m)"

TASK_PROMPT=$(cat <<TASK_EOF
## Ticket: $NEXT_TICKET

$TICKET_CONTENT

${CONVENTIONS_BLOCK}## Instructions

Implement this ticket. Follow these rules:
1. Read the CLAUDE.md and .claude/context/ files for project context
2. Follow existing patterns in the codebase — match naming, file structure, and import style exactly
3. Do not create fallback behavior not specified in the ticket
4. Do not invent new patterns — reuse existing utilities, components, and abstractions
5. After implementation, stage and commit your changes with a descriptive message
6. The commit message should reference the ticket: "$NEXT_TICKET"

## Verification

After implementing, run the verification steps from the ticket's acceptance criteria.
If tests exist, run them. If the build should pass, run pnpm build.
TASK_EOF
)

IMPLEMENT_EXIT_CODE=0
cd "$WORKTREE_DIR"
timeout "${TIMEOUT_MINUTES}m" claude --task "$TASK_PROMPT" \
    --print 2>&1 | tee -a "$LOG_FILE" || IMPLEMENT_EXIT_CODE=$?

cd "$REPO_ROOT"

if [ "$IMPLEMENT_EXIT_CODE" -ne 0 ]; then
    log "Error: Claude Code failed (exit code: $IMPLEMENT_EXIT_CODE)"
    # On failure, push as draft PR to preserve work
    cd "$WORKTREE_DIR"
    if git diff --quiet HEAD 2>/dev/null; then
        log "No changes to preserve"
    else
        log "Pushing partial work as draft PR..."
        git push -u origin "$FEAT_BRANCH" 2>&1 | tee -a "$LOG_FILE" || true
        gh pr create --draft \
            --base "$ACTIVE_BRANCH" \
            --head "$FEAT_BRANCH" \
            --title "WIP: $NEXT_TICKET" \
            --body "Implementation failed (exit code: $IMPLEMENT_EXIT_CODE). Partial work preserved for human review.

Check logs: execute-$TIMESTAMP.log" 2>&1 | tee -a "$LOG_FILE" || true
    fi
    cd "$REPO_ROOT"

    if [ -n "$LINEAR_ISSUE_ID" ]; then
        log "Marking $LINEAR_ISSUE_IDENT as Blocked..."
        linear_set_status "$LINEAR_ISSUE_ID" "blocked" 2>&1 | while read -r line; do log "  $line"; done
        linear_comment "$LINEAR_ISSUE_ID" "Pipeline: Claude Code failed (exit code: $IMPLEMENT_EXIT_CODE). Check logs: execute-$TIMESTAMP.log" 2>/dev/null || true
    fi
    exit 1
fi

# --- Post-implementation lint validation ---
cd "$WORKTREE_DIR"
LINT_PASSED=true
if [ -f "$SCRIPT_DIR/validate-conventions.sh" ]; then
    log "Running lint validation..."
    LINT_OUTPUT=""
    if LINT_OUTPUT=$("$SCRIPT_DIR/validate-conventions.sh" --auto-fix 2>&1); then
        log "Lint validation passed"
    else
        log "Lint validation failed (continuing with push)"
        LINT_PASSED=false
        log "$LINT_OUTPUT"
    fi
fi

# --- E2E testing (if configured) ---
E2E_PASSED=true
E2E_REPORT=""
if [ -f "$SCRIPT_DIR/run-e2e-check.sh" ]; then
    E2E_ENABLED=$(grep "enabled:" "$CONFIG" 2>/dev/null | grep -A0 "enabled:" | head -1 | sed 's/.*enabled: //' | tr -d ' ' || echo "false")
    if [ "$E2E_ENABLED" = "true" ] && [ -f "$WORKTREE_DIR/scripts/testing-agent/run.ts" ]; then
        log "Running E2E tests..."
        if E2E_REPORT=$("$SCRIPT_DIR/run-e2e-check.sh" --worktree "$WORKTREE_DIR" 2>&1); then
            log "E2E tests passed"
        else
            E2E_PASSED=false
            log "E2E tests failed"
            log "$E2E_REPORT"

            E2E_ON_FAILURE=$(grep "on_failure:" "$CONFIG" 2>/dev/null | head -1 | sed 's/.*on_failure: //' | tr -d ' "'"'" || echo "skip")
            if [ "$E2E_ON_FAILURE" = "fix_and_retry" ]; then
                log "Attempting to fix E2E failures..."
                E2E_FIX_PROMPT=$(cat <<E2E_FIX_EOF
## Fix E2E Test Failures

The E2E tests found issues after implementation. Fix them.

### Test Report
\`\`\`
$(echo "$E2E_REPORT" | head -80)
\`\`\`

### Instructions
1. Fix ONLY the issues found by E2E tests
2. Do not change unrelated code
3. Stage and commit with message: "fix: resolve E2E test failures for $NEXT_TICKET"
E2E_FIX_EOF
)
                cd "$WORKTREE_DIR"
                timeout "${TIMEOUT_MINUTES}m" claude --task "$E2E_FIX_PROMPT" --print 2>&1 | tee -a "$LOG_FILE" || true

                if E2E_REPORT=$("$SCRIPT_DIR/run-e2e-check.sh" --worktree "$WORKTREE_DIR" 2>&1); then
                    E2E_PASSED=true
                    log "E2E tests passed after fix"
                else
                    log "E2E tests still failing after fix attempt — continuing with push"
                fi
                cd "$REPO_ROOT"
            elif [ "$E2E_ON_FAILURE" = "block" ]; then
                log "E2E failure policy is 'block' — aborting"
                if [ -n "$LINEAR_ISSUE_ID" ]; then
                    linear_set_status "$LINEAR_ISSUE_ID" "blocked" 2>/dev/null || true
                    linear_comment "$LINEAR_ISSUE_ID" "Pipeline: E2E tests failed for $NEXT_TICKET. Check logs: execute-$TIMESTAMP.log" 2>/dev/null || true
                fi
                exit 1
            fi
        fi
    fi
fi

# --- Push the feature branch ---
cd "$WORKTREE_DIR"
log "Pushing $FEAT_BRANCH to remote"
git push -u origin "$FEAT_BRANCH" 2>&1 | tee -a "$LOG_FILE"

# Build PR body with status notes
PR_NOTES=""
if [ "$LINT_PASSED" = false ]; then
    PR_NOTES="${PR_NOTES}
> **Note**: Lint validation had warnings/errors. Review carefully."
fi
if [ "$E2E_PASSED" = false ]; then
    PR_NOTES="${PR_NOTES}
> **Note**: E2E tests had failures. Check test report in logs."
fi

# Create PR targeting the milestone branch
log "Creating PR: $FEAT_BRANCH → $ACTIVE_BRANCH"

PR_URL=$(gh pr create \
    --base "$ACTIVE_BRANCH" \
    --head "$FEAT_BRANCH" \
    --title "$NEXT_TICKET" \
    --body "$(cat <<PR_EOF
## Ticket

$TICKET_CONTENT
${PR_NOTES}

---

Implemented autonomously by Claude Code via execute.sh.
Parent: ${PARENT_IDENTIFIER:-project-wide}
PR_EOF
)" 2>&1) || {
    log "Warning: PR creation failed. Branch pushed — create PR manually."
    PR_URL="(failed)"
}

log "PR created: $PR_URL"

# Mark "In Review" in Linear with PR link
if [ -n "$LINEAR_ISSUE_ID" ]; then
    log "Marking $LINEAR_ISSUE_IDENT as In Review..."
    linear_set_status "$LINEAR_ISSUE_ID" "in_review" 2>&1 | while read -r line; do log "  $line"; done
    linear_comment "$LINEAR_ISSUE_ID" "PR opened: $PR_URL

Implemented autonomously by Claude Code pipeline (execute.sh)." 2>/dev/null || true
fi

cd "$REPO_ROOT"

log "=== Done. Ticket: $NEXT_TICKET | PR: $PR_URL ==="
