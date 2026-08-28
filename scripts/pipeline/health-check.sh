#!/usr/bin/env bash
set -euo pipefail

# health-check.sh — Validate pipeline prerequisites before running
#
# Usage: .claude/scripts/pipeline/health-check.sh
#
# Checks: git state, env vars, Linear API, GitHub CLI, active milestone.
# Returns 0 if all checks pass, 1 if any critical check fails.
# Designed to be called at the start of implement-next-ticket.sh.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
CLAUDE_DIR="$REPO_ROOT/.claude"
CONFIG="$CLAUDE_DIR/pipeline.config.yml"
ENV_FILE="$CLAUDE_DIR/.env"

ERRORS=0
WARNINGS=0

pass() { echo "  ✓ $*"; }
fail() { echo "  ✗ $*"; ERRORS=$((ERRORS + 1)); }
warn() { echo "  ! $*"; WARNINGS=$((WARNINGS + 1)); }

echo "=== Pipeline Health Check ==="
echo ""

# --- Config file ---
echo "Config:"
if [ -f "$CONFIG" ]; then
    pass "pipeline.config.yml exists"
else
    fail "pipeline.config.yml not found at $CONFIG"
fi

# --- Environment variables ---
echo "Environment:"

# Load .env if it exists
if [ -f "$ENV_FILE" ]; then
    set -a
    source "$ENV_FILE"
    set +a
    pass ".env file loaded"
else
    warn ".env file not found — expecting env vars from environment"
fi

if [ -n "${LINEAR_API_KEY:-}" ]; then
    pass "LINEAR_API_KEY is set"
else
    fail "LINEAR_API_KEY is not set"
fi

if [ -n "${ANTHROPIC_API_KEY:-}" ]; then
    pass "ANTHROPIC_API_KEY is set"
else
    fail "ANTHROPIC_API_KEY is not set (Claude Code will fail)"
fi

# --- Git state ---
echo "Git:"

if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    pass "Inside a git repository"
else
    fail "Not inside a git repository"
fi

if [ -z "$(git status --porcelain 2>/dev/null)" ]; then
    pass "Working tree is clean"
else
    warn "Working tree has uncommitted changes"
fi

if ! git merge --check >/dev/null 2>&1; then
    : # merge --check not always available, skip
fi

# --- CLI tools ---
echo "Tools:"

if command -v claude >/dev/null 2>&1; then
    pass "claude CLI found"
else
    fail "claude CLI not found in PATH"
fi

if command -v gh >/dev/null 2>&1; then
    pass "gh CLI found"
    if gh auth status >/dev/null 2>&1; then
        pass "gh CLI is authenticated"
    else
        fail "gh CLI is not authenticated (run: gh auth login)"
    fi
else
    fail "gh CLI not found in PATH"
fi

if command -v jq >/dev/null 2>&1; then
    pass "jq found"
else
    fail "jq not found in PATH"
fi

# --- Linear API reachable ---
echo "Linear API:"

if [ -n "${LINEAR_API_KEY:-}" ]; then
    LINEAR_RESPONSE=$(curl -s -o /dev/null -w "%{http_code}" \
        -X POST https://api.linear.app/graphql \
        -H "Authorization: $LINEAR_API_KEY" \
        -H "Content-Type: application/json" \
        -d '{"query": "{ viewer { id } }"}' 2>/dev/null || echo "000")

    if [ "$LINEAR_RESPONSE" = "200" ]; then
        pass "Linear API reachable and authenticated"
    else
        fail "Linear API returned HTTP $LINEAR_RESPONSE"
    fi
else
    warn "Skipping Linear API check (no API key)"
fi

# --- Active milestone ---
echo "Milestone:"

if [ -f "$CONFIG" ]; then
    HAS_ACTIVE=false
    while IFS= read -r line; do
        if [[ "$line" =~ "status:" ]]; then
            status=$(echo "$line" | sed 's/.*status: //' | tr -d ' ')
            if [ "$status" = "in-progress" ] || [ "$status" = "pending" ]; then
                HAS_ACTIVE=true
            fi
        fi
    done < "$CONFIG"

    if [ "$HAS_ACTIVE" = true ]; then
        pass "Active milestone found (pending or in-progress)"
    else
        warn "No active milestone found — implement-next-ticket.sh will exit early"
    fi
fi

# --- Conventions file ---
echo "Conventions:"
if [ -f "$CLAUDE_DIR/conventions.md" ]; then
    pass "conventions.md found"
else
    warn "No conventions.md — Claude will use generic patterns (copy from scripts/pipeline/conventions.md.template)"
fi

# --- Summary ---
echo ""
echo "=== Results: $ERRORS errors, $WARNINGS warnings ==="

if [ "$ERRORS" -gt 0 ]; then
    echo "Pipeline is NOT ready to run. Fix the errors above."
    exit 1
fi

if [ "$WARNINGS" -gt 0 ]; then
    echo "Pipeline can run but may have issues. Review warnings above."
fi

exit 0
