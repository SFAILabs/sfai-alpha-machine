#!/usr/bin/env bash
set -euo pipefail

# setup-milestone-branch.sh — Create a milestone branch for demo-able development
#
# Usage: .claude/scripts/pipeline/setup-milestone-branch.sh <milestone-slug>
#
# Creates: milestone/<milestone-slug> branch from the configured base branch
#          (defaults to 'sfai', configurable via base_branch in pipeline.config.yml)
# Vercel automatically deploys a preview URL for the branch.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
CONFIG="$REPO_ROOT/.claude/pipeline.config.yml"

if [ -z "${1:-}" ]; then
    echo "Usage: $0 <milestone-slug>"
    echo ""
    echo "Available milestones (from pipeline.config.yml):"
    grep "slug:" "$CONFIG" | sed 's/.*slug: /  /'
    exit 1
fi

MILESTONE_SLUG="$1"
BRANCH_NAME="milestone/$MILESTONE_SLUG"

# Read base branch from config (default: sfai)
BASE_BRANCH=$(grep '^base_branch:' "$CONFIG" | sed 's/^base_branch:[[:space:]]*//' | sed 's/[[:space:]]*#.*//' | tr -d '"' | tr -d "'")
BASE_BRANCH="${BASE_BRANCH:-sfai}"

cd "$REPO_ROOT"

# Check if branch already exists
if git show-ref --verify --quiet "refs/heads/$BRANCH_NAME" 2>/dev/null; then
    echo "Branch '$BRANCH_NAME' already exists locally."
    echo "Switching to it and pulling latest..."
    git checkout "$BRANCH_NAME"
    git pull origin "$BRANCH_NAME" 2>/dev/null || true
    exit 0
fi

if git ls-remote --exit-code --heads origin "$BRANCH_NAME" >/dev/null 2>&1; then
    echo "Branch '$BRANCH_NAME' exists on remote. Checking out..."
    git checkout -b "$BRANCH_NAME" "origin/$BRANCH_NAME"
    exit 0
fi

# Create new branch from latest base branch
echo "Creating branch '$BRANCH_NAME' from $BASE_BRANCH..."
git fetch origin "$BASE_BRANCH"
git checkout -b "$BRANCH_NAME" "origin/$BASE_BRANCH"

echo "Pushing branch to remote..."
git push -u origin "$BRANCH_NAME"

echo ""
echo "Branch '$BRANCH_NAME' created and pushed."
echo ""
echo "Vercel will auto-deploy a preview at:"
echo "  https://<project>-git-${BRANCH_NAME//\//-}.vercel.app"
echo ""
echo "This preview URL is your demo environment for the '$MILESTONE_SLUG' milestone."
