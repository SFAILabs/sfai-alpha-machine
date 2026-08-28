#!/usr/bin/env bash
set -euo pipefail

# validate-conventions.sh — Run project linters after Claude's implementation
#
# Usage: .claude/scripts/pipeline/validate-conventions.sh [--auto-fix]
#   --auto-fix: If lint fails, run claude --task to fix, then re-lint once
#
# Reads lint_command from pipeline.config.yml validation section.
# Returns 0 if lint passes (or was fixed), 1 if lint fails after all attempts.
# Outputs lint errors to stdout for the caller to capture.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
CLAUDE_DIR="$REPO_ROOT/.claude"
CONFIG="$CLAUDE_DIR/pipeline.config.yml"
AUTO_FIX=false

if [ "${1:-}" = "--auto-fix" ]; then
    AUTO_FIX=true
fi

log() {
    echo "[validate] $*"
}

# Read lint command from config
LINT_COMMAND=$(grep "lint_command:" "$CONFIG" 2>/dev/null | sed 's/.*lint_command: //' | sed 's/^"//' | sed 's/"$//' | tr -d "'" || echo "")

if [ -z "$LINT_COMMAND" ]; then
    log "No validation.lint_command in pipeline.config.yml — skipping lint check"
    exit 0
fi

log "Running lint: $LINT_COMMAND"

LINT_OUTPUT=""
LINT_EXIT=0
LINT_OUTPUT=$(eval "$LINT_COMMAND" 2>&1) || LINT_EXIT=$?

if [ "$LINT_EXIT" -eq 0 ]; then
    log "Lint passed"
    exit 0
fi

log "Lint failed (exit code: $LINT_EXIT)"
echo "$LINT_OUTPUT"

if [ "$AUTO_FIX" = false ]; then
    exit 1
fi

# Auto-fix: run Claude to fix lint errors
log "Running Claude to fix lint errors..."

TIMEOUT_MINUTES=$(grep "timeout_minutes:" "$CONFIG" 2>/dev/null | sed 's/.*timeout_minutes: //' | tr -d ' ' || echo "15")
TIMEOUT_MINUTES="${TIMEOUT_MINUTES:-15}"

# Cap the lint output to avoid overly long prompts
LINT_EXCERPT=$(echo "$LINT_OUTPUT" | head -100)

FIX_PROMPT=$(cat <<FIX_EOF
## Fix Lint Errors

The following lint/type errors were found after implementation. Fix them.

### Lint Command
\`$LINT_COMMAND\`

### Errors
\`\`\`
$LINT_EXCERPT
\`\`\`

### Instructions
1. Fix ONLY the errors shown above
2. Do not change any logic or behavior
3. Stage and commit with message: "fix: resolve lint errors"
FIX_EOF
)

FIX_EXIT=0
timeout "${TIMEOUT_MINUTES}m" claude --task "$FIX_PROMPT" --print 2>&1 || FIX_EXIT=$?

if [ "$FIX_EXIT" -ne 0 ]; then
    log "Claude failed to fix lint errors (exit code: $FIX_EXIT)"
    exit 1
fi

# Re-run lint
log "Re-running lint after fix..."
LINT_OUTPUT2=""
LINT_EXIT2=0
LINT_OUTPUT2=$(eval "$LINT_COMMAND" 2>&1) || LINT_EXIT2=$?

if [ "$LINT_EXIT2" -eq 0 ]; then
    log "Lint passed after auto-fix"
    exit 0
fi

log "Lint still failing after auto-fix — proceeding with errors"
echo "$LINT_OUTPUT2"
exit 1
