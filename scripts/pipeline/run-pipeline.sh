#!/usr/bin/env bash
set -euo pipefail

# run-pipeline.sh — Combined planning + execution pipeline
#
# Chains plan.sh → execute.sh for when the same person does both.
#
# Usage:
#   run-pipeline.sh <milestone-slug> [options]
#   run-pipeline.sh chatgpt-ui-ux --push --execute       # Plan then execute
#   run-pipeline.sh chatgpt-ui-ux --push                  # Plan only
#   run-pipeline.sh chatgpt-ui-ux --execute-only SFAI-42  # Execute only
#
# Options:
#   --push              Push tickets to Linear during planning
#   --execute           Run executor after planning completes
#   --execute-only <id> Skip planning, just execute a parent issue
#   --dry-run           Dry run for both planning and execution
#   --skip-roadmap      Skip CSV roadmap ingestion
#   --skip-interview    Skip milestone interview

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Parse arguments
MILESTONE_SLUG=""
PUSH=false
EXECUTE=false
EXECUTE_ONLY=""
DRY_RUN=false
SKIP_ROADMAP=false
SKIP_INTERVIEW=false

while [ $# -gt 0 ]; do
    case "$1" in
        --push) PUSH=true; shift ;;
        --execute) EXECUTE=true; shift ;;
        --execute-only) EXECUTE_ONLY="${2:-}"; shift 2 ;;
        --dry-run) DRY_RUN=true; shift ;;
        --skip-roadmap) SKIP_ROADMAP=true; shift ;;
        --skip-interview) SKIP_INTERVIEW=true; shift ;;
        --*) echo "Unknown option: $1" >&2; exit 1 ;;
        *) MILESTONE_SLUG="$1"; shift ;;
    esac
done

if [ -z "$MILESTONE_SLUG" ] && [ -z "$EXECUTE_ONLY" ]; then
    echo "Usage: $0 <milestone-slug> [--push] [--execute] [--dry-run]"
    echo "       $0 --execute-only <parent-issue-id> [--dry-run]"
    echo ""
    echo "Examples:"
    echo "  $0 chatgpt-ui-ux --push --execute    # Plan + execute"
    echo "  $0 chatgpt-ui-ux --push               # Plan only"
    echo "  $0 --execute-only SFAI-42             # Execute only"
    exit 1
fi

# --- Execute-only mode ---
if [ -n "$EXECUTE_ONLY" ]; then
    echo "=== Execute-only mode ==="
    EXEC_ARGS="$EXECUTE_ONLY"
    if [ "$DRY_RUN" = true ]; then
        EXEC_ARGS="$EXEC_ARGS --dry-run"
    fi
    exec "$SCRIPT_DIR/execute.sh" $EXEC_ARGS
fi

# --- Planning phase ---
echo "=== Phase 1: Planning ==="

PLAN_ARGS="$MILESTONE_SLUG"
if [ "$PUSH" = true ]; then
    PLAN_ARGS="$PLAN_ARGS --push"
fi
if [ "$SKIP_ROADMAP" = true ]; then
    PLAN_ARGS="$PLAN_ARGS --skip-roadmap"
fi
if [ "$SKIP_INTERVIEW" = true ]; then
    PLAN_ARGS="$PLAN_ARGS --skip-interview"
fi

PLAN_OUTPUT=$("$SCRIPT_DIR/plan.sh" $PLAN_ARGS)
echo "$PLAN_OUTPUT"

# --- Execution phase ---
if [ "$EXECUTE" = false ]; then
    echo ""
    echo "Planning complete. To execute, run again with --execute"
    exit 0
fi

echo ""
echo "=== Phase 2: Execution ==="

# Extract parent issue from plan output
PARENT_ISSUE=$(echo "$PLAN_OUTPUT" | grep "^PARENT_ISSUE=" | cut -d= -f2 || echo "")

EXEC_ARGS=""
if [ -n "$PARENT_ISSUE" ]; then
    EXEC_ARGS="$PARENT_ISSUE"
else
    # No Linear parent — use legacy mode with local ticket fallback
    EXEC_ARGS="--legacy-mode"
fi

if [ "$DRY_RUN" = true ]; then
    EXEC_ARGS="$EXEC_ARGS --dry-run"
fi

exec "$SCRIPT_DIR/execute.sh" $EXEC_ARGS
