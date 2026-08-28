#!/usr/bin/env bash
set -euo pipefail

# plan.sh — Planning pipeline orchestrator
#
# Chains: roadmap ingestion → milestone spec → ticket generation → branch setup
#
# Usage:
#   plan.sh <milestone-slug> [options]
#   plan.sh chatgpt-ui-ux-alignment --push           # Full planning + push to Linear
#   plan.sh chatgpt-ui-ux-alignment                   # Local-only (no Linear push)
#   plan.sh chatgpt-ui-ux-alignment --push --skip-roadmap --skip-interview
#
# Options:
#   --push              Push tickets to Linear (otherwise local markdown only)
#   --skip-roadmap      Skip CSV roadmap ingestion step
#   --skip-interview    Skip milestone interview + spec generation
#   --skip-branch       Skip milestone branch creation

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
CLAUDE_DIR="$REPO_ROOT/.claude"
CONFIG="$CLAUDE_DIR/pipeline.config.yml"
LOG_DIR="$CLAUDE_DIR/logs"
TIMESTAMP=$(date +%Y%m%d-%H%M%S)
LOG_FILE="$LOG_DIR/plan-$TIMESTAMP.log"

# Parse arguments
MILESTONE_SLUG=""
PUSH=false
SKIP_ROADMAP=false
SKIP_INTERVIEW=false
SKIP_BRANCH=false

while [ $# -gt 0 ]; do
    case "$1" in
        --push) PUSH=true; shift ;;
        --skip-roadmap) SKIP_ROADMAP=true; shift ;;
        --skip-interview) SKIP_INTERVIEW=true; shift ;;
        --skip-branch) SKIP_BRANCH=true; shift ;;
        --*) echo "Unknown option: $1" >&2; exit 1 ;;
        *) MILESTONE_SLUG="$1"; shift ;;
    esac
done

if [ -z "$MILESTONE_SLUG" ]; then
    echo "Usage: $0 <milestone-slug> [--push] [--skip-roadmap] [--skip-interview] [--skip-branch]"
    echo ""
    echo "Examples:"
    echo "  $0 chatgpt-ui-ux-alignment --push     # Full planning + push to Linear"
    echo "  $0 chatgpt-ui-ux-alignment             # Local-only tickets"
    echo "  $0 chatgpt-ui-ux-alignment --push --skip-roadmap --skip-interview"
    exit 1
fi

mkdir -p "$LOG_DIR"

log() {
    echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG_FILE"
}

log "=== plan.sh starting for milestone: $MILESTONE_SLUG ==="

if [ ! -f "$CONFIG" ]; then
    log "Error: .claude/pipeline.config.yml not found"
    exit 1
fi

# Validate milestone exists in config
MILESTONE_FOUND=false
while IFS= read -r line; do
    if [[ "$line" =~ "slug:" ]]; then
        slug=$(echo "$line" | sed 's/.*slug: //' | tr -d ' ')
        if [ "$slug" = "$MILESTONE_SLUG" ]; then
            MILESTONE_FOUND=true
        fi
    fi
done < "$CONFIG"

if [ "$MILESTONE_FOUND" = false ]; then
    log "Warning: Milestone '$MILESTONE_SLUG' not found in pipeline.config.yml"
    log "Continuing anyway — it may be added later"
fi

# --- Step 1: Ingest roadmap ---
if [ "$SKIP_ROADMAP" = false ]; then
    log ""
    log "=== Step 1: Ingesting roadmap ==="
    if "$SCRIPT_DIR/ingest-roadmap.sh" 2>&1 | tee -a "$LOG_FILE"; then
        log "Roadmap ingested successfully"
    else
        log "Warning: Roadmap ingestion failed (continuing)"
    fi
else
    log "Skipping roadmap ingestion (--skip-roadmap)"
fi

# --- Step 2: Spec milestone (interview + generate) ---
if [ "$SKIP_INTERVIEW" = false ]; then
    log ""
    log "=== Step 2: Specifying milestone ==="
    log "This step is interactive — Claude will interview you about the milestone."
    if "$SCRIPT_DIR/spec-milestone.sh" "$MILESTONE_SLUG" 2>&1 | tee -a "$LOG_FILE"; then
        log "Milestone spec generated successfully"
    else
        log "Error: Milestone spec generation failed"
        exit 1
    fi
else
    log "Skipping milestone interview (--skip-interview)"
fi

# --- Step 3: Generate tickets ---
log ""
log "=== Step 3: Generating tickets ==="

GENERATE_ARGS="$MILESTONE_SLUG"
if [ "$PUSH" = true ]; then
    GENERATE_ARGS="$GENERATE_ARGS --push"
fi

PARENT_ISSUE=""
GENERATE_OUTPUT=$("$SCRIPT_DIR/generate-tickets.sh" $GENERATE_ARGS 2>&1 | tee -a "$LOG_FILE")

# Capture parent issue ID if pushed to Linear
if [ "$PUSH" = true ]; then
    PARENT_ISSUE=$(echo "$GENERATE_OUTPUT" | grep "^PARENT_ISSUE=" | cut -d= -f2 || echo "")
fi

log "Tickets generated"

# --- Step 4: Setup milestone branch ---
if [ "$SKIP_BRANCH" = false ]; then
    log ""
    log "=== Step 4: Setting up milestone branch ==="
    if "$SCRIPT_DIR/setup-milestone-branch.sh" "$MILESTONE_SLUG" 2>&1 | tee -a "$LOG_FILE"; then
        log "Milestone branch ready"
    else
        log "Warning: Branch setup failed (may already exist)"
    fi
else
    log "Skipping branch setup (--skip-branch)"
fi

# --- Summary ---
log ""
log "=========================================="
log "  Planning complete for: $MILESTONE_SLUG"
log "=========================================="
log ""

# Look up branch from config
ACTIVE_BRANCH=""
current_slug=""
while IFS= read -r line; do
    if [[ "$line" =~ "slug:" ]]; then
        current_slug=$(echo "$line" | sed 's/.*slug: //' | tr -d ' ')
    fi
    if [[ "$line" =~ "branch:" ]] && [ "$current_slug" = "$MILESTONE_SLUG" ]; then
        ACTIVE_BRANCH=$(echo "$line" | sed 's/.*branch: //' | tr -d ' ')
    fi
done < "$CONFIG"

log "  Milestone branch: ${ACTIVE_BRANCH:-not configured}"
log "  Local tickets: .claude/tickets/$MILESTONE_SLUG/"

if [ -n "$PARENT_ISSUE" ]; then
    log "  Linear parent issue: $PARENT_ISSUE"
    log ""
    log "  To execute:"
    log "    .claude/scripts/pipeline/execute.sh $PARENT_ISSUE"
    # Output machine-readable line for chaining
    echo "PARENT_ISSUE=$PARENT_ISSUE"
else
    log ""
    log "  Tickets are local-only. To push to Linear:"
    log "    .claude/scripts/pipeline/generate-tickets.sh $MILESTONE_SLUG --push"
    log ""
    log "  To execute (local fallback):"
    log "    .claude/scripts/pipeline/execute.sh --legacy-mode"
fi
