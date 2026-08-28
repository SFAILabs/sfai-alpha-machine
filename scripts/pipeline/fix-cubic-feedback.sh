#!/usr/bin/env bash
set -euo pipefail

# fix-cubic-feedback.sh — Auto-fix Cubic review comments on a PR
#
# Usage: .claude/scripts/pipeline/fix-cubic-feedback.sh <pr-number> [--linear-issue-id <id>]
#
# Flow:
#   1. Load or create state file for this PR (.claude/state/pr-<number>.json)
#   2. Fetch structured Cubic review comments from the PR
#   3. Build task prompt with previous attempt context
#   4. Run claude --task to fix the issues
#   5. Record attempt in state file
#   6. Push fixes
#   7. Cubic re-reviews automatically
#   8. If max retries reached, mark Linear ticket as "Blocked"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
CLAUDE_DIR="$REPO_ROOT/.claude"
CONFIG="$CLAUDE_DIR/pipeline.config.yml"
LOG_DIR="$CLAUDE_DIR/logs"
STATE_DIR="$CLAUDE_DIR/state"
TIMESTAMP=$(date +%Y%m%d-%H%M%S)
ISO_TIMESTAMP=$(date -u +%Y-%m-%dT%H:%M:%SZ)

if [ -z "${1:-}" ]; then
    echo "Usage: $0 <pr-number> [--linear-issue-id <id>]"
    exit 1
fi

PR_NUMBER="$1"
LINEAR_ISSUE_ID=""
if [ "${2:-}" = "--linear-issue-id" ] && [ -n "${3:-}" ]; then
    LINEAR_ISSUE_ID="$3"
fi

LOG_FILE="$LOG_DIR/fix-pr$PR_NUMBER-$TIMESTAMP.log"
STATE_FILE="$STATE_DIR/pr-$PR_NUMBER.json"
mkdir -p "$LOG_DIR" "$STATE_DIR"

# Source Linear API helper
source "$SCRIPT_DIR/linear-api.sh"

log() {
    echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG_FILE"
}

log "=== fix-cubic-feedback.sh for PR #$PR_NUMBER ==="

cd "$REPO_ROOT"

# Read max retries from config
MAX_RETRIES=$(grep "max_cubic_retries:" "$CONFIG" | sed 's/.*max_cubic_retries: //' | tr -d ' ')
MAX_RETRIES="${MAX_RETRIES:-3}"

# Get PR info
PR_BRANCH=$(gh pr view "$PR_NUMBER" --json headRefName -q '.headRefName')
PR_BASE=$(gh pr view "$PR_NUMBER" --json baseRefName -q '.baseRefName')

log "PR branch: $PR_BRANCH → $PR_BASE"

# --- State file management ---

init_state_file() {
    if [ ! -f "$STATE_FILE" ]; then
        cat > "$STATE_FILE" <<EOF
{
  "pr_number": $PR_NUMBER,
  "linear_issue_id": "${LINEAR_ISSUE_ID}",
  "branch": "$PR_BRANCH",
  "base": "$PR_BASE",
  "attempts": []
}
EOF
        log "Created state file: $STATE_FILE"
    fi
}

get_attempt_count() {
    if [ -f "$STATE_FILE" ]; then
        jq '.attempts | length' "$STATE_FILE"
    else
        echo "0"
    fi
}

record_attempt() {
    local feedback_json="$1"
    local changes_summary="$2"
    local result="$3"
    local commit_sha
    commit_sha=$(git rev-parse HEAD 2>/dev/null || echo "unknown")

    local attempt_num
    attempt_num=$(($(get_attempt_count) + 1))

    # Use jq to append the attempt to the state file
    local tmp_file="${STATE_FILE}.tmp"
    jq --arg ts "$ISO_TIMESTAMP" \
       --arg sha "$commit_sha" \
       --arg summary "$changes_summary" \
       --arg res "$result" \
       --argjson num "$attempt_num" \
       --argjson feedback "$feedback_json" \
       '.attempts += [{
           attempt: $num,
           timestamp: $ts,
           commit_sha: $sha,
           feedback_items: $feedback,
           changes_summary: $summary,
           result: $res
       }]' "$STATE_FILE" > "$tmp_file" && mv "$tmp_file" "$STATE_FILE"
}

get_previous_attempts_summary() {
    if [ ! -f "$STATE_FILE" ] || [ "$(get_attempt_count)" -eq 0 ]; then
        echo ""
        return
    fi

    jq -r '.attempts[] | "### Attempt \(.attempt) (\(.timestamp))\n**Changes made**: \(.changes_summary)\n**Result**: \(.result)\n**Feedback items addressed**: \(.feedback_items | length)\n"' "$STATE_FILE"
}

init_state_file

# Count attempts from state file (not commit messages)
AUTOFIX_COUNT=$(get_attempt_count)
log "Previous autofix attempts: $AUTOFIX_COUNT / $MAX_RETRIES"

if [ "$AUTOFIX_COUNT" -ge "$MAX_RETRIES" ]; then
    log "Max retries ($MAX_RETRIES) reached. Escalating to human."
    gh pr comment "$PR_NUMBER" --body "Pipeline: Max autofix retries ($MAX_RETRIES) reached. This ticket needs human attention."
    if [ -n "$LINEAR_ISSUE_ID" ]; then
        linear_init >/dev/null 2>&1
        linear_set_status "$LINEAR_ISSUE_ID" "blocked" 2>/dev/null || true
        linear_comment "$LINEAR_ISSUE_ID" "Pipeline: Max Cubic autofix retries ($MAX_RETRIES) reached on PR #$PR_NUMBER. Needs human attention." 2>/dev/null || true
    fi
    exit 1
fi

# --- Structured feedback extraction ---

log "Fetching Cubic review comments..."

# Extract structured inline comments as JSON
INLINE_FEEDBACK_JSON=$(gh api "repos/{owner}/{repo}/pulls/$PR_NUMBER/comments" \
    --jq '[.[] | select(.user.login == "cubic-dev-ai[bot]") | {
        file: .path,
        line: (.line // .original_line // 0),
        comment: .body,
        diff_hunk: (.diff_hunk // "")
    }]' 2>/dev/null || echo "[]")

# Extract review-level comments (summary feedback)
REVIEW_BODY=$(gh pr view "$PR_NUMBER" --json reviews -q '
    [.reviews[]
    | select(.author.login == "cubic-dev-ai[bot]" and .state == "CHANGES_REQUESTED")
    | .body] | last // ""
' 2>/dev/null || echo "")

INLINE_COUNT=$(echo "$INLINE_FEEDBACK_JSON" | jq 'length')

if [ "$INLINE_COUNT" -eq 0 ] && [ -z "$REVIEW_BODY" ]; then
    log "No Cubic review comments found. Nothing to fix."
    exit 0
fi

log "Found $INLINE_COUNT inline comments"

# Build structured feedback for the prompt
STRUCTURED_COMMENTS=""
if [ -n "$REVIEW_BODY" ]; then
    STRUCTURED_COMMENTS="### Overall Review Summary

$REVIEW_BODY

"
fi

if [ "$INLINE_COUNT" -gt 0 ]; then
    STRUCTURED_COMMENTS="${STRUCTURED_COMMENTS}### Inline Issues

"
    # Format each inline comment as a numbered issue
    ISSUE_NUM=0
    while IFS= read -r comment_json; do
        ISSUE_NUM=$((ISSUE_NUM + 1))
        file=$(echo "$comment_json" | jq -r '.file')
        line=$(echo "$comment_json" | jq -r '.line')
        comment=$(echo "$comment_json" | jq -r '.comment')
        diff_hunk=$(echo "$comment_json" | jq -r '.diff_hunk')

        STRUCTURED_COMMENTS="${STRUCTURED_COMMENTS}#### Issue $ISSUE_NUM: \`$file:$line\`
**Comment**: $comment
"
        if [ -n "$diff_hunk" ]; then
            STRUCTURED_COMMENTS="${STRUCTURED_COMMENTS}**Diff context**:
\`\`\`diff
$diff_hunk
\`\`\`
"
        fi
        STRUCTURED_COMMENTS="${STRUCTURED_COMMENTS}
"
    done < <(echo "$INLINE_FEEDBACK_JSON" | jq -c '.[]')
fi

log "Structured feedback built ($ISSUE_NUM issues)"

# --- Previous attempt context ---

PREVIOUS_ATTEMPTS=$(get_previous_attempts_summary)
PREVIOUS_ATTEMPTS_BLOCK=""
if [ -n "$PREVIOUS_ATTEMPTS" ]; then
    PREVIOUS_ATTEMPTS_BLOCK="## Previous Attempts (DO NOT repeat failed approaches)

$PREVIOUS_ATTEMPTS
Review the changes made in previous attempts. If a previous approach failed, try a different strategy.

"
fi

# Checkout the PR branch
git fetch origin "$PR_BRANCH"
git checkout "$PR_BRANCH"
git pull origin "$PR_BRANCH"

# Read timeout from config
TIMEOUT_MINUTES=$(grep "timeout_minutes:" "$CONFIG" | sed 's/.*timeout_minutes: //' | tr -d ' ')
TIMEOUT_MINUTES="${TIMEOUT_MINUTES:-30}"

# Load conventions file if it exists
CONVENTIONS_FILE="$CLAUDE_DIR/conventions.md"
CONVENTIONS_BLOCK=""
if [ -f "$CONVENTIONS_FILE" ]; then
    CONVENTIONS_BLOCK="### Project Conventions (MUST follow these exactly)

$(cat "$CONVENTIONS_FILE")

"
    log "Loaded conventions from .claude/conventions.md"
fi

TASK_PROMPT=$(cat <<TASK_EOF
## Fix Cubic Code Review Feedback (Attempt $((AUTOFIX_COUNT + 1)) of $MAX_RETRIES)

The following review comments were left by Cubic (AI code reviewer) on PR #$PR_NUMBER.

$STRUCTURED_COMMENTS

${PREVIOUS_ATTEMPTS_BLOCK}${CONVENTIONS_BLOCK}### Instructions

1. Read each review comment carefully
2. Fix the issues identified — make the minimal changes needed
3. Follow existing codebase patterns — match naming, file structure, and import style exactly
4. Stage and commit with message: "autofix: address Cubic review feedback (attempt $((AUTOFIX_COUNT + 1)))"
5. Do NOT change anything unrelated to the review comments

### Context

- PR branch: $PR_BRANCH targeting $PR_BASE
- This is autofix attempt $((AUTOFIX_COUNT + 1)) of $MAX_RETRIES
TASK_EOF
)

log "Running claude --task to fix issues (timeout: ${TIMEOUT_MINUTES}m)"

FIX_EXIT_CODE=0
timeout "${TIMEOUT_MINUTES}m" claude --task "$TASK_PROMPT" \
    --print 2>&1 | tee -a "$LOG_FILE" || FIX_EXIT_CODE=$?

# Capture a summary of changes made (for state tracking)
CHANGES_SUMMARY=$(git diff --stat HEAD~1 2>/dev/null | tail -1 || echo "no changes detected")

if [ "$FIX_EXIT_CODE" -ne 0 ]; then
    log "Error: Claude Code failed to fix issues (exit code: $FIX_EXIT_CODE)"
    record_attempt "$INLINE_FEEDBACK_JSON" "$CHANGES_SUMMARY" "claude_failed_exit_$FIX_EXIT_CODE"
    gh pr comment "$PR_NUMBER" --body "Pipeline: Autofix attempt $((AUTOFIX_COUNT + 1)) failed. Claude Code exited with code $FIX_EXIT_CODE."
    exit 1
fi

# Push fixes
log "Pushing fixes..."
git push origin "$PR_BRANCH" 2>&1 | tee -a "$LOG_FILE"

# Record successful attempt in state file
record_attempt "$INLINE_FEEDBACK_JSON" "$CHANGES_SUMMARY" "pushed_awaiting_review"

log "=== Done. Fixes pushed. Cubic will re-review automatically. ==="
log "Attempt $((AUTOFIX_COUNT + 1)) of $MAX_RETRIES completed."
