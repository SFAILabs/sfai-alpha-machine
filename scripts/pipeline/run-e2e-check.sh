#!/usr/bin/env bash
set -euo pipefail

# run-e2e-check.sh — Run E2E tests against a local dev server
#
# Usage: .claude/scripts/pipeline/run-e2e-check.sh --worktree <path> [--workflow <filter>]
#
# Prerequisites:
#   - Install the ai-e2e-testing plugin: https://github.com/SFAILabs/ai-e2e-testing
#     (In Claude Code: Manage Plugins → Marketplaces → add URL → install & activate)
#   - Run /e2e-setup in Claude Code to scaffold the testing agent into the repo
#   - Node.js and npm must be available
#   - ANTHROPIC_API_KEY must be set
#
# Flow:
#   1. Check if e2e agent is set up (skip gracefully if not)
#   2. Install deps if needed
#   3. Start dev server (from config)
#   4. Wait for health check
#   5. Run test agent
#   6. Parse and output results
#   7. Kill dev server
#
# Returns: 0 if all tests pass, 1 if bugs found or tests failed
# Outputs: Structured test results to stdout

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
CLAUDE_DIR="$REPO_ROOT/.claude"
CONFIG="$CLAUDE_DIR/pipeline.config.yml"

WORKTREE_DIR=""
WORKFLOW_FILTER=""
DEV_SERVER_PID=""

for arg in "$@"; do
    case "$arg" in
        --worktree=*) WORKTREE_DIR="${arg#*=}" ;;
        --workflow=*) WORKFLOW_FILTER="${arg#*=}" ;;
    esac
done

# Handle --worktree <value> form
while [ $# -gt 0 ]; do
    case "$1" in
        --worktree) WORKTREE_DIR="${2:-}"; shift 2 ;;
        --workflow) WORKFLOW_FILTER="${2:-}"; shift 2 ;;
        *) shift ;;
    esac
done

if [ -z "$WORKTREE_DIR" ]; then
    WORKTREE_DIR="$REPO_ROOT"
fi

log() {
    echo "[e2e] $*" >&2
}

cleanup() {
    if [ -n "$DEV_SERVER_PID" ]; then
        log "Stopping dev server (PID $DEV_SERVER_PID)..."
        kill "$DEV_SERVER_PID" 2>/dev/null || true
        wait "$DEV_SERVER_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT

# --- Check if e2e agent is set up ---
E2E_RUN_SCRIPT="$WORKTREE_DIR/scripts/testing-agent/run.ts"
if [ ! -f "$E2E_RUN_SCRIPT" ]; then
    log "E2E testing agent not set up (scripts/testing-agent/run.ts not found) — skipping"
    exit 0
fi

# --- Read e2e config ---
DEV_COMMAND=$(grep "dev_command:" "$CONFIG" 2>/dev/null | sed 's/.*dev_command: //' | sed 's/^"//' | sed 's/"$//' | tr -d "'" || echo "")
HEALTH_URL=$(grep "health_url:" "$CONFIG" 2>/dev/null | sed 's/.*health_url: //' | sed 's/^"//' | sed 's/"$//' | tr -d "'" || echo "http://localhost:3000")
E2E_TIMEOUT=$(grep -A5 "e2e:" "$CONFIG" 2>/dev/null | grep "timeout_minutes:" | sed 's/.*timeout_minutes: //' | tr -d ' ' || echo "10")

if [ -z "$DEV_COMMAND" ]; then
    log "No e2e.dev_command in pipeline.config.yml — skipping e2e tests"
    exit 0
fi

cd "$WORKTREE_DIR"

# --- Install dependencies if needed ---
if [ ! -d "node_modules" ]; then
    log "Installing dependencies..."
    npm install 2>&1 >&2 || { log "npm install failed"; exit 1; }
fi

# Ensure Playwright browsers are installed
npx playwright install chromium 2>&1 >&2 || log "Playwright chromium install warning (may already be installed)"

# --- Start dev server ---
log "Starting dev server: $DEV_COMMAND"
eval "$DEV_COMMAND" >/dev/null 2>&1 &
DEV_SERVER_PID=$!

# Wait for server to be ready
log "Waiting for server at $HEALTH_URL..."
MAX_WAIT=60
WAITED=0
while [ "$WAITED" -lt "$MAX_WAIT" ]; do
    if curl -s -o /dev/null -w "%{http_code}" "$HEALTH_URL" 2>/dev/null | grep -qE '^[23]'; then
        break
    fi
    sleep 2
    WAITED=$((WAITED + 2))
done

if [ "$WAITED" -ge "$MAX_WAIT" ]; then
    log "Dev server did not start within ${MAX_WAIT}s — aborting e2e tests"
    exit 1
fi

log "Dev server ready"

# --- Run E2E tests ---
log "Running E2E test agent (timeout: ${E2E_TIMEOUT}m)..."

E2E_ARGS="--mode=workflow"
if [ -n "$WORKFLOW_FILTER" ]; then
    E2E_ARGS="$E2E_ARGS --workflow=$WORKFLOW_FILTER"
fi

E2E_EXIT=0
timeout "${E2E_TIMEOUT}m" npm run test:agent -- $E2E_ARGS 2>&1 | tee /dev/stderr || E2E_EXIT=$?

# --- Parse results ---
REPORT_FILE=$(ls -t "$WORKTREE_DIR/test-results/reports/"report-*.json 2>/dev/null | head -1 || echo "")

if [ -n "$REPORT_FILE" ] && [ -f "$REPORT_FILE" ]; then
    BUGS_FOUND=$(jq '.totalBugsFound // 0' "$REPORT_FILE")
    BUG_URLS=$(jq -r '.bugUrls[]? // empty' "$REPORT_FILE" | head -10)

    echo "=== E2E Test Results ==="
    echo "Bugs found: $BUGS_FOUND"
    if [ -n "$BUG_URLS" ]; then
        echo "Bug URLs:"
        echo "$BUG_URLS"
    fi

    # Check workflow results
    FAILED_WORKFLOWS=$(jq '[.workflowResults[]? | select(.status == "failed")] | length' "$REPORT_FILE" 2>/dev/null || echo "0")
    TOTAL_WORKFLOWS=$(jq '[.workflowResults[]?] | length' "$REPORT_FILE" 2>/dev/null || echo "0")
    echo "Workflows: $((TOTAL_WORKFLOWS - FAILED_WORKFLOWS))/$TOTAL_WORKFLOWS passed"

    if [ "$BUGS_FOUND" -gt 0 ] || [ "$FAILED_WORKFLOWS" -gt 0 ]; then
        exit 1
    fi
else
    log "No test report found"
    if [ "$E2E_EXIT" -ne 0 ]; then
        echo "=== E2E Test Results ==="
        echo "Test agent exited with code $E2E_EXIT (no report generated)"
        exit 1
    fi
fi

echo "=== All E2E tests passed ==="
exit 0
