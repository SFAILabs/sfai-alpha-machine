#!/usr/bin/env bash
set -euo pipefail

# implement-next-ticket.sh — DEPRECATED
#
# This script has been replaced by:
#   execute.sh <parent-issue-id>   — Execute sub-issues of a specific parent
#   plan.sh <milestone-slug>       — Run the planning pipeline
#   run-pipeline.sh <slug>         — Combined planning + execution
#
# This shim forwards to execute.sh --legacy-mode for backward compatibility.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "NOTE: implement-next-ticket.sh is deprecated." >&2
echo "Use instead:" >&2
echo "  execute.sh <parent-issue-id>      — Execute sub-issues of a specific Linear parent" >&2
echo "  run-pipeline.sh <milestone-slug>  — Full plan + execute pipeline" >&2
echo "" >&2
echo "Forwarding to execute.sh --legacy-mode..." >&2
echo "" >&2

exec "$SCRIPT_DIR/execute.sh" --legacy-mode "$@"
