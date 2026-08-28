#!/usr/bin/env bash
set -euo pipefail

# sync-shared.sh — Sync .claude/ via git subtree pull
#
# Usage:
#   sync-shared.sh                     # Sync if stale (>24h), create PR
#   sync-shared.sh --dry-run           # Show upstream commits without merging
#   sync-shared.sh --force             # Sync regardless of staleness
#   sync-shared.sh --check-only        # Exit 0 if stale, 1 if fresh (for hooks)
#   sync-shared.sh --no-pr             # Subtree pull on current branch directly
#
# Options:
#   --dry-run       Show available upstream commits, don't merge
#   --force         Sync even if last sync was <24h ago
#   --check-only    Exit 0 if stale, exit 1 if fresh (used by git hooks)
#   --no-pr         Pull directly on current branch instead of creating a PR
#   --branch <name> Override upstream branch (default: main)
#   --repo <url>    Override upstream repo URL

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CLAUDE_DIR="$REPO_ROOT/.claude"
CONFIG="$CLAUDE_DIR/pipeline.config.yml"
LOG_DIR="$CLAUDE_DIR/logs"
STATE_DIR="$CLAUDE_DIR/state"
TIMESTAMP=$(date +%Y%m%d-%H%M%S)
LOG_FILE="$LOG_DIR/sync-$TIMESTAMP.log"
SYNC_STATE="$STATE_DIR/sync-shared.json"
SUBTREE_PREFIX=".claude"
REMOTE_NAME="sfai-claude-shared"

# --- Parse arguments ---
DRY_RUN=false
FORCE=false
CHECK_ONLY=false
NO_PR=false
ARG_BRANCH=""
ARG_REPO=""

while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) DRY_RUN=true; shift ;;
        --force) FORCE=true; shift ;;
        --check-only) CHECK_ONLY=true; shift ;;
        --no-pr) NO_PR=true; shift ;;
        --branch) ARG_BRANCH="${2:-}"; shift 2 ;;
        --repo) ARG_REPO="${2:-}"; shift 2 ;;
        --*) echo "Unknown option: $1" >&2; exit 1 ;;
        *) echo "Unknown argument: $1" >&2; exit 1 ;;
    esac
done

mkdir -p "$LOG_DIR" "$STATE_DIR"

log() {
    echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG_FILE"
}

# --- Config loading (sync section) ---
sync_config_get() {
    local key="$1"
    local default="${2:-}"
    if [ -f "$CONFIG" ]; then
        local val
        val=$(awk '/^sync:/{found=1; next} found && /^[^ #]/{exit} found{print}' "$CONFIG" 2>/dev/null | \
              grep -E "^[[:space:]]*${key}:" | head -1 | \
              sed "s/^[[:space:]]*${key}:[[:space:]]*//" | tr -d '"' | tr -d "'" | sed 's/[[:space:]]*#.*//')
        if [ -n "$val" ]; then echo "$val"; return; fi
    fi
    echo "$default"
}

REPO_URL="${ARG_REPO:-$(sync_config_get 'repo' 'https://github.com/SFAI-Labs/sfai-claude-shared.git')}"
BRANCH="${ARG_BRANCH:-$(sync_config_get 'branch' 'main')}"
STALE_HOURS=$(sync_config_get 'stale_hours' '24')

# --- Staleness check ---
is_stale() {
    if [ ! -f "$SYNC_STATE" ]; then return 0; fi

    local last_sync
    last_sync=$(python3 -c "
import json
try:
    with open('$SYNC_STATE') as f:
        print(json.load(f).get('last_sync', ''))
except:
    print('')
" 2>/dev/null || echo "")

    if [ -z "$last_sync" ]; then return 0; fi

    local last_epoch now_epoch diff_hours
    last_epoch=$(date -jf "%Y-%m-%dT%H:%M:%SZ" "$last_sync" +%s 2>/dev/null || \
                 date -d "$last_sync" +%s 2>/dev/null || echo 0)
    now_epoch=$(date +%s)
    diff_hours=$(( (now_epoch - last_epoch) / 3600 ))
    [ "$diff_hours" -ge "$STALE_HOURS" ]
}

# --check-only: report staleness for git hook
if [ "$CHECK_ONLY" = true ]; then
    if is_stale; then exit 0; else exit 1; fi
fi

# Skip if fresh (unless --force)
if [ "$FORCE" != true ] && ! is_stale; then
    log "Last sync is within ${STALE_HOURS}h — skipping (use --force to override)"
    exit 0
fi

log "=== sync-shared.sh starting ==="
log "Repo: $REPO_URL | Branch: $BRANCH | Stale threshold: ${STALE_HOURS}h"

# --- Atomic lock (mkdir-based) ---
# mkdir is atomic on POSIX — only one process can create the dir.
# Stale recovery uses mv (also atomic) to claim before cleanup.
LOCK_DIR="$STATE_DIR/sync-shared.lck"
if mkdir "$LOCK_DIR" 2>/dev/null; then
    echo "$$" > "$LOCK_DIR/pid"
else
    STALE_PID=$(cat "$LOCK_DIR/pid" 2>/dev/null || echo "")
    if [ -n "$STALE_PID" ] && kill -0 "$STALE_PID" 2>/dev/null; then
        log "Another sync is running (PID $STALE_PID). Skipping."
        exit 0
    fi
    # Atomically claim the stale lock by renaming it (mv is atomic on same fs).
    # Only one racer's mv will succeed; losers see "No such file" and exit.
    STALE_DIR="$STATE_DIR/sync-shared.stale.$$"
    if ! mv "$LOCK_DIR" "$STALE_DIR" 2>/dev/null; then
        log "Lost lock race to another process. Skipping."
        exit 0
    fi
    rm -rf "$STALE_DIR"
    log "Reclaimed stale lock (PID ${STALE_PID:-unknown} is dead)"
    if ! mkdir "$LOCK_DIR" 2>/dev/null; then
        log "Lost lock race after reclaim. Skipping."
        exit 0
    fi
    echo "$$" > "$LOCK_DIR/pid"
fi

# --- Cleanup trap ---
ORIGINAL_BRANCH=""
STASHED=false

cleanup() {
    local exit_code=$?
    cd "$REPO_ROOT" 2>/dev/null || true
    if [ -n "$ORIGINAL_BRANCH" ]; then
        git checkout "$ORIGINAL_BRANCH" 2>/dev/null || true
    fi
    if [ "$STASHED" = true ]; then
        git stash pop 2>/dev/null || true
    fi
    rm -rf "$LOCK_DIR"
    if [ "$exit_code" -ne 0 ]; then
        log "Exiting with code $exit_code"
    fi
}
trap cleanup EXIT

cd "$REPO_ROOT"

# --- Ensure remote exists ---
if ! git remote get-url "$REMOTE_NAME" &>/dev/null; then
    log "Adding remote $REMOTE_NAME → $REPO_URL"
    git remote add "$REMOTE_NAME" "$REPO_URL"
fi

# --- Fetch upstream ---
log "Fetching $REMOTE_NAME/$BRANCH..."
if ! git fetch "$REMOTE_NAME" "$BRANCH" 2>&1 | tee -a "$LOG_FILE"; then
    log "Warning: Fetch failed (no network?). Will retry next time."
    exit 0
fi

UPSTREAM_SHA=$(git rev-parse FETCH_HEAD)
log "Upstream HEAD: ${UPSTREAM_SHA:0:7}"

# --- Dry-run: show what's available upstream ---
if [ "$DRY_RUN" = true ]; then
    log "[DRY RUN] Checking for upstream changes..."
    # Show recent upstream commits
    log "Recent upstream commits:"
    git log --oneline FETCH_HEAD -10 2>&1 | while read -r line; do log "  $line"; done
    log "[DRY RUN] No changes applied"
    exit 0
fi

# --- Record sync metadata ---
update_sync_state() {
    python3 -c "
import json
from datetime import datetime, timezone
state = {'last_sync': datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
         'upstream_sha': '${UPSTREAM_SHA:0:7}', 'upstream_branch': '$BRANCH',
         'upstream_repo': '$REPO_URL'}
with open('$SYNC_STATE', 'w') as f:
    json.dump(state, f, indent=2)
" 2>/dev/null || true
}

# --- Stash working changes ---
ORIGINAL_BRANCH=$(git branch --show-current)
if ! git diff --quiet 2>/dev/null || ! git diff --cached --quiet 2>/dev/null; then
    git stash push -m "sync-shared: auto-stash before sync" 2>&1 | tee -a "$LOG_FILE"
    STASHED=true
fi

# ==========================================================================
# Pre-pull reconciliation: remove untracked local copies of merged proposals
# ==========================================================================
# Phase 6 (below) proposes locally-created skills upstream and tracks them in
# proposed-skills.json. When a proposal PR is merged, the subtree pull tries to
# deliver those same files — but they already exist locally as untracked files,
# causing git to abort. We check and clean up BEFORE the pull.
PROPOSED_STATE="$STATE_DIR/proposed-skills.json"

if [ -f "$PROPOSED_STATE" ]; then
    PROPOSED_SKILLS=$(python3 -c "
import json
with open('$PROPOSED_STATE') as f:
    data = json.load(f)
for name, info in data.items():
    if info.get('status') == 'proposed':
        print(name)
" 2>/dev/null || echo "")

    for skill_name in $PROPOSED_SKILLS; do
        PR_NUM=$(python3 -c "
import json
with open('$PROPOSED_STATE') as f:
    print(json.load(f).get('$skill_name', {}).get('pr', ''))
" 2>/dev/null || echo "")

        if [ -z "$PR_NUM" ]; then continue; fi

        PR_STATE=$(gh pr view "$PR_NUM" --repo "$REPO_URL" --json state -q '.state' 2>/dev/null || echo "UNKNOWN")

        if [ "$PR_STATE" = "MERGED" ]; then
            SKILL_DIR="$CLAUDE_DIR/skills/$skill_name"
            if [ -d "$SKILL_DIR" ] && ! git ls-files --error-unmatch "$SKILL_DIR/SKILL.md" &>/dev/null 2>&1; then
                log "Skill '$skill_name' merged upstream (PR #$PR_NUM) — removing local untracked copy before pull"
                rm -rf "$SKILL_DIR"
            fi
            python3 -c "
import json
with open('$PROPOSED_STATE', 'r+') as f:
    data = json.load(f); data['$skill_name']['status'] = 'merged'
    f.seek(0); json.dump(data, f, indent=2); f.truncate()
" 2>/dev/null || true
        elif [ "$PR_STATE" = "CLOSED" ]; then
            python3 -c "
import json
with open('$PROPOSED_STATE', 'r+') as f:
    data = json.load(f); data['$skill_name']['status'] = 'declined'
    f.seek(0); json.dump(data, f, indent=2); f.truncate()
" 2>/dev/null || true
            log "Skill '$skill_name' PR was declined — marked as declined"
        fi
    done
fi

if [ "$NO_PR" = true ]; then
    # --- Direct mode: subtree pull on current branch ---
    log "Pulling subtree on $ORIGINAL_BRANCH (direct mode)..."
    PULL_OUTPUT=$(git subtree pull --prefix="$SUBTREE_PREFIX" "$REMOTE_NAME" "$BRANCH" --squash 2>&1) || {
        log "Subtree pull failed:"
        echo "$PULL_OUTPUT" | while read -r line; do log "  $line"; done
        update_sync_state
        exit 1
    }
    echo "$PULL_OUTPUT" | while read -r line; do log "  $line"; done

    if echo "$PULL_OUTPUT" | grep -q "Already up to date"; then
        log "No changes — already up to date"
    else
        log "Subtree updated on $ORIGINAL_BRANCH"
    fi
    ORIGINAL_BRANCH=""  # prevent cleanup from switching
else
    # --- PR mode: subtree pull on a branch ---
    SYNC_BRANCH="chore/sync-claude-shared"

    # Check for existing open sync PR
    EXISTING_PR=$(gh pr list --head "$SYNC_BRANCH" --state open --json number -q '.[0].number' 2>/dev/null || echo "")

    # Create or reset sync branch from current HEAD
    git checkout -B "$SYNC_BRANCH" 2>&1 | tee -a "$LOG_FILE"

    log "Pulling subtree on $SYNC_BRANCH..."
    PULL_OUTPUT=$(git subtree pull --prefix="$SUBTREE_PREFIX" "$REMOTE_NAME" "$BRANCH" --squash 2>&1) || {
        log "Subtree pull failed:"
        echo "$PULL_OUTPUT" | while read -r line; do log "  $line"; done
        update_sync_state
        exit 1
    }
    echo "$PULL_OUTPUT" | while read -r line; do log "  $line"; done

    if echo "$PULL_OUTPUT" | grep -q "Already up to date"; then
        log "No changes — already up to date"
        git checkout "$ORIGINAL_BRANCH" 2>&1 | tee -a "$LOG_FILE"
        ORIGINAL_BRANCH=""
        update_sync_state
        exit 0
    fi

    # Push and create/update PR
    git push -u origin "$SYNC_BRANCH" --force-with-lease 2>&1 | tee -a "$LOG_FILE"

    if [ -n "$EXISTING_PR" ]; then
        gh pr comment "$EXISTING_PR" --body "Updated to sfai-claude-shared@${UPSTREAM_SHA:0:7} ($(date -u +%Y-%m-%dT%H:%M:%SZ))" 2>&1 | tee -a "$LOG_FILE"
        log "Updated existing PR #${EXISTING_PR}"
    else
        CHANGED_FILES=$(git diff --name-only HEAD~1 2>/dev/null || echo "(see commit)")
        PR_URL=$(gh pr create \
            --title "chore: sync .claude/sfai-claude-shared from upstream" \
            --body "$(cat <<PR_EOF
## Sync from sfai-claude-shared

**Upstream commit:** \`${UPSTREAM_SHA:0:7}\` on \`${BRANCH}\`
**Subtree prefix:** \`${SUBTREE_PREFIX}\`

### Changed files
\`\`\`
${CHANGED_FILES}
\`\`\`

> Auto-generated by \`sync-shared.sh\` via \`git subtree pull\`.
> Review the changes and merge to adopt.
PR_EOF
)" 2>&1) || {
            log "Warning: PR creation failed. Branch pushed — create PR manually."
            PR_URL="(failed)"
        }
        log "Created sync PR: $PR_URL"
    fi

    git checkout "$ORIGINAL_BRANCH" 2>&1 | tee -a "$LOG_FILE"
    ORIGINAL_BRANCH=""
fi

# Restore stash
if [ "$STASHED" = true ]; then
    git stash pop 2>&1 | tee -a "$LOG_FILE" || log "Warning: stash pop failed — check 'git stash list'"
    STASHED=false
fi

update_sync_state

# ==========================================================================
# Phase 6: Propose new local skills upstream
# ==========================================================================
# Detects untracked skill directories in .claude/skills/, commits them locally,
# and creates a PR on sfai-claude-shared for each. Tracks proposals in state
# so declined PRs aren't re-proposed.

# Initialize proposals state if missing
if [ ! -f "$PROPOSED_STATE" ]; then
    echo '{}' > "$PROPOSED_STATE"
fi

# Find untracked skill directories (immediate children of skills/ with a SKILL.md)
NEW_SKILLS=()
for skill_dir in "$CLAUDE_DIR"/skills/*/; do
    [ -d "$skill_dir" ] || continue
    skill_name=$(basename "$skill_dir")

    # Skip if already tracked in git (came from upstream)
    if git ls-files --error-unmatch "$CLAUDE_DIR/skills/$skill_name/SKILL.md" &>/dev/null 2>&1; then
        continue
    fi

    # Skip if no SKILL.md (not a valid skill)
    if [ ! -f "$skill_dir/SKILL.md" ]; then
        continue
    fi

    # Check proposal state
    PROPOSAL_STATUS=$(python3 -c "
import json
with open('$PROPOSED_STATE') as f:
    data = json.load(f)
entry = data.get('$skill_name', {})
print(entry.get('status', 'new'))
" 2>/dev/null || echo "new")

    if [ "$PROPOSAL_STATUS" = "proposed" ]; then
        # Check if the upstream PR was closed without merge (declined)
        PR_NUM=$(python3 -c "
import json
with open('$PROPOSED_STATE') as f:
    print(json.load(f).get('$skill_name', {}).get('pr', ''))
" 2>/dev/null || echo "")
        if [ -n "$PR_NUM" ]; then
            PR_STATE=$(gh pr view "$PR_NUM" --repo "$REPO_URL" --json state -q '.state' 2>/dev/null || echo "UNKNOWN")
            if [ "$PR_STATE" = "MERGED" ]; then
                # Will arrive via next subtree pull — mark done
                python3 -c "
import json
with open('$PROPOSED_STATE', 'r+') as f:
    data = json.load(f); data['$skill_name']['status'] = 'merged'
    f.seek(0); json.dump(data, f, indent=2); f.truncate()
" 2>/dev/null || true
                log "Skill '$skill_name' was merged upstream — will arrive via subtree pull"
                continue
            elif [ "$PR_STATE" = "CLOSED" ]; then
                # Declined — mark ignored, don't re-propose
                python3 -c "
import json
with open('$PROPOSED_STATE', 'r+') as f:
    data = json.load(f); data['$skill_name']['status'] = 'declined'
    f.seek(0); json.dump(data, f, indent=2); f.truncate()
" 2>/dev/null || true
                log "Skill '$skill_name' PR was declined — skipping permanently"
                continue
            fi
        fi
        log "Skill '$skill_name' already proposed (PR #${PR_NUM:-?}) — skipping"
        continue
    elif [ "$PROPOSAL_STATUS" = "declined" ] || [ "$PROPOSAL_STATUS" = "merged" ]; then
        continue
    fi

    NEW_SKILLS+=("$skill_name")
done

if [ ${#NEW_SKILLS[@]} -gt 0 ]; then
    log "--- Proposing ${#NEW_SKILLS[@]} new skill(s) upstream ---"
    log "Skills stay untracked locally — they arrive via subtree pull once merged upstream"

    # Clone upstream to temp, add skills, push branch, create PR
    UPSTREAM_TMP=$(mktemp -d)
    git clone --depth 1 --branch "$BRANCH" "$REPO_URL" "$UPSTREAM_TMP" 2>&1 | tee -a "$LOG_FILE" || {
        log "Warning: Failed to clone upstream for skill proposals"
        rm -rf "$UPSTREAM_TMP"
        NEW_SKILLS=()
    }

    if [ ${#NEW_SKILLS[@]} -gt 0 ]; then
        for skill_name in "${NEW_SKILLS[@]}"; do
            PROPOSAL_BRANCH="feat/add-${skill_name}-skill"
            log "Proposing skill: $skill_name → $PROPOSAL_BRANCH"

            cd "$UPSTREAM_TMP"
            git checkout -b "$PROPOSAL_BRANCH" 2>&1 | tee -a "$LOG_FILE"

            # Copy skill into upstream clone
            cp -R "$CLAUDE_DIR/skills/$skill_name" "$UPSTREAM_TMP/skills/$skill_name"
            git add "skills/$skill_name/" 2>&1 | tee -a "$LOG_FILE"
            git commit -m "feat: add $skill_name skill" 2>&1 | tee -a "$LOG_FILE"
            git push -u origin "$PROPOSAL_BRANCH" 2>&1 | tee -a "$LOG_FILE" || {
                log "Warning: Failed to push $PROPOSAL_BRANCH — skipping"
                git checkout "$BRANCH" 2>/dev/null
                continue
            }

            # Create PR on upstream repo
            SKILL_DESC=$(head -5 "$CLAUDE_DIR/skills/$skill_name/SKILL.md" | grep -i "description:" | sed 's/.*description:[[:space:]]*//' || echo "New skill")
            UPSTREAM_PR=$(gh pr create \
                --repo "$REPO_URL" \
                --base "$BRANCH" \
                --head "$PROPOSAL_BRANCH" \
                --title "feat: add $skill_name skill" \
                --body "$(cat <<SKILL_PR_EOF
## New skill: $skill_name

$SKILL_DESC

Proposed automatically by \`sync-shared.sh\` from a consumer repo.
Review and merge to make this skill available to all consumers.
SKILL_PR_EOF
)" 2>&1) || UPSTREAM_PR="(failed)"

            log "Created upstream PR: $UPSTREAM_PR"

            # Extract PR number and record
            PR_NUMBER=$(echo "$UPSTREAM_PR" | grep -o '[0-9]*$' || echo "")
            python3 -c "
import json
from datetime import datetime, timezone
with open('$PROPOSED_STATE', 'r+') as f:
    data = json.load(f)
    data['$skill_name'] = {
        'status': 'proposed',
        'pr': '$PR_NUMBER',
        'pr_url': '$UPSTREAM_PR',
        'proposed_at': datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'branch': '$PROPOSAL_BRANCH'
    }
    f.seek(0); json.dump(data, f, indent=2); f.truncate()
" 2>/dev/null || true

            git checkout "$BRANCH" 2>/dev/null
            cd "$REPO_ROOT"
        done

        rm -rf "$UPSTREAM_TMP"
    fi
else
    log "No new local skills to propose"
fi

log "=== sync-shared.sh done (upstream: ${UPSTREAM_SHA:0:7}) ==="
