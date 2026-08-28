#!/usr/bin/env bash
set -euo pipefail

# ingest-roadmap.sh — Parse a roadmap CSV into structured roadmap.md
#
# Usage: .claude/scripts/pipeline/ingest-roadmap.sh [csv-filename]
#   csv-filename: Name of the CSV file in .claude/context/ (default: auto-detect)
#
# Output: .claude/context/roadmap.md

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
CLAUDE_DIR="$REPO_ROOT/.claude"
CONTEXT_DIR="$CLAUDE_DIR/context"
LOG_DIR="$CLAUDE_DIR/logs"

mkdir -p "$LOG_DIR"

# Find the CSV file
if [ -n "${1:-}" ]; then
    CSV_FILE="$CONTEXT_DIR/$1"
else
    CSV_FILE=$(find "$CONTEXT_DIR" -maxdepth 1 -name "*.csv" -type f | head -1)
fi

if [ -z "$CSV_FILE" ] || [ ! -f "$CSV_FILE" ]; then
    echo "Error: No CSV file found in $CONTEXT_DIR"
    echo "Usage: $0 [csv-filename]"
    exit 1
fi

echo "Ingesting roadmap from: $(basename "$CSV_FILE")"

PROMPT=$(cat <<'PROMPT_EOF'
Read the CSV file at the path provided and convert it into a structured roadmap.md.

## Instructions

1. Read the CSV file contents
2. Parse each row as a milestone
3. Organize milestones by release timeline
4. Write the output to .claude/context/roadmap.md

## Output Format

Use this exact structure for each milestone:

```markdown
# AI Technical Roadmap

## Release #N — [Timeline]

### [Milestone Name] [✅ if customer-approved]
- **Objective**: [Primary objective from CSV]
- **Timeline**: [Timeline estimate]
- **Value**: [Value creation statement]
- **Notes**: [Any notes, skip if empty]
- **Key Components**:
  - [Bulleted list of technical components]
- **Open Questions**:
  - [Any questions or uncertainties, skip section if none]
```

## Rules
- Preserve ✅ marks — they mean "customer-approved", not "implemented"
- Group milestones under their release
- Order milestones within each release by their natural sequence
- Preserve all open questions verbatim
- Mark optional milestones with [Optional]
- If a milestone has no release assigned, put it under "## Core Milestones"

Write ONLY the roadmap.md file. Do not create any other files.
PROMPT_EOF
)

claude --task "$(printf '%s\n\nCSV file path: %s' "$PROMPT" "$CSV_FILE")" \
    --allowedTools "Read,Write" \
    --print 2>&1 | tee "$LOG_DIR/ingest-$(date +%Y%m%d-%H%M%S).log"

echo ""
echo "Done. Output written to .claude/context/roadmap.md"
echo "Review the output and verify all milestones were captured."
