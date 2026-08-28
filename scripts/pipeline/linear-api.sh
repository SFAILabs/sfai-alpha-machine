#!/usr/bin/env bash
set -euo pipefail

# linear-api.sh — Linear GraphQL API helper for pipeline scripts
#
# Usage:
#   Source this file:  source "$(dirname "$0")/linear-api.sh"
#
#   Commands (also callable standalone):
#     ./linear-api.sh init              Resolve team/project/user IDs and print them
#     ./linear-api.sh create-issue      Create a parent issue (reads from stdin or args)
#     ./linear-api.sh create-sub-issue  Create a sub-issue linked to a parent
#     ./linear-api.sh next-todo         Get next Todo sub-issue in the project
#     ./linear-api.sh set-status        Update issue status
#     ./linear-api.sh comment           Add comment to an issue
#
# Environment:
#   LINEAR_API_KEY    Required. Loaded from .claude/.env if not set.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
CLAUDE_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
REPO_ROOT="$(cd "$CLAUDE_DIR/.." && pwd)"
CONFIG="$CLAUDE_DIR/pipeline.config.yml"

# Load API key from .claude/.env if not in environment
if [ -z "${LINEAR_API_KEY:-}" ]; then
    ENV_FILE="$CLAUDE_DIR/.env"
    if [ -f "$ENV_FILE" ]; then
        LINEAR_API_KEY=$(grep '^LINEAR_API_KEY=' "$ENV_FILE" | sed 's/^LINEAR_API_KEY=//' | tr -d '"' | tr -d "'")
        export LINEAR_API_KEY
    fi
fi

if [ -z "${LINEAR_API_KEY:-}" ]; then
    echo "Error: LINEAR_API_KEY not set. Add it to .claude/.env" >&2
    exit 1
fi

LINEAR_API="https://api.linear.app/graphql"

# ─── Helper: GraphQL request ───

linear_query() {
    local query="$1"
    local variables="${2:-}"
    local response

    # Build JSON payload entirely via temp files to avoid shell escaping issues
    # (backticks, !, and other special chars break with --arg in some shells)
    local tmpfile qfile varfile
    tmpfile=$(mktemp)
    qfile=$(mktemp)
    varfile=$(mktemp)

    # Write query to file, collapse to single line
    printf '%s' "$query" | tr '\n' ' ' | sed 's/  */ /g' > "$qfile"

    # Build base payload with query
    jq -n --rawfile q "$qfile" '{query: $q, variables: {}}' > "$tmpfile"

    # Merge in variables if provided
    if [ -n "$variables" ]; then
        printf '%s' "$variables" > "$varfile"
        jq --slurpfile v "$varfile" '.variables = $v[0]' "$tmpfile" > "${tmpfile}.merged"
        mv "${tmpfile}.merged" "$tmpfile"
    fi
    rm -f "$qfile" "$varfile"

    response=$(curl -s "$LINEAR_API" \
        -H "Content-Type: application/json" \
        -H "Authorization: $LINEAR_API_KEY" \
        -d @"$tmpfile")

    rm -f "$tmpfile"

    # Check for errors
    local errors
    errors=$(echo "$response" | jq -r '.errors // empty')
    if [ -n "$errors" ] && [ "$errors" != "null" ]; then
        echo "Linear API error: $errors" >&2
        return 1
    fi

    echo "$response"
}

# ─── Helper: Read config value (matches exact key at YAML indent level) ───

config_get() {
    local key="$1"
    # Match key with leading whitespace, colon, then value — avoids partial matches
    grep -E "^[[:space:]]*${key}:" "$CONFIG" | head -1 | sed "s/^[[:space:]]*${key}:[[:space:]]*//" | tr -d '"' | tr -d "'" | sed 's/[[:space:]]*#.*//' | sed 's/[[:space:]]*$//'
}

# ─── init: Resolve human-readable names to IDs ───

linear_init() {
    local team_name project_name assignee_name
    team_name=$(config_get "team")
    project_name=$(config_get "project")
    assignee_name=$(config_get "assignee")

    echo "Resolving Linear IDs..."

    # Find team + states
    local team_response
    team_response=$(linear_query '
        query($name: String!) {
            teams(filter: { name: { containsIgnoreCase: $name } }) {
                nodes { id name key states { nodes { id name type } } }
            }
        }
    ' "$(jq -n --arg n "$team_name" '{name: $n}')")

    local team_id team_key
    team_id=$(echo "$team_response" | jq -r '.data.teams.nodes[0].id // empty')
    team_key=$(echo "$team_response" | jq -r '.data.teams.nodes[0].key // empty')

    if [ -z "$team_id" ]; then
        echo "Error: Team '$team_name' not found" >&2
        return 1
    fi
    echo "  Team: $team_name ($team_key) → $team_id"

    # Extract state IDs
    local states
    states=$(echo "$team_response" | jq -r '.data.teams.nodes[0].states.nodes')

    local todo_id ip_id ir_id done_id blocked_id
    # Map states flexibly — try exact names first, then fall back to type-based matching
    todo_id=$(echo "$states" | jq -r '.[] | select(.name == "Todo") | .id' | head -1)
    [ -z "$todo_id" ] && todo_id=$(echo "$states" | jq -r '.[] | select(.type == "unstarted") | .id' | head -1)

    ip_id=$(echo "$states" | jq -r '.[] | select(.name == "In Progress") | .id' | head -1)
    [ -z "$ip_id" ] && ip_id=$(echo "$states" | jq -r '.[] | select(.type == "started") | .id' | head -1)

    ir_id=$(echo "$states" | jq -r '.[] | select(.name == "In Review" or .name == "Quality Assurance") | .id' | head -1)

    done_id=$(echo "$states" | jq -r '.[] | select(.name == "Done" or .name == "Deployed") | .id' | head -1)
    [ -z "$done_id" ] && done_id=$(echo "$states" | jq -r '.[] | select(.type == "completed") | .id' | head -1)

    blocked_id=$(echo "$states" | jq -r '.[] | select(.name == "Blocked" or .name == "Canceled") | .id' | head -1)

    echo "  States: Todo=$todo_id | InProgress=$ip_id | InReview=$ir_id | Done=$done_id | Blocked=$blocked_id"

    # Find project
    local project_response project_id
    project_response=$(linear_query '
        query($name: String!) {
            projects(filter: { name: { containsIgnoreCase: $name } }) {
                nodes { id name }
            }
        }
    ' "$(jq -n --arg n "$project_name" '{name: $n}')")

    project_id=$(echo "$project_response" | jq -r '.data.projects.nodes[0].id // empty')
    if [ -z "$project_id" ]; then
        echo "  Warning: Project '$project_name' not found (will skip project assignment)" >&2
    else
        echo "  Project: $project_name → $project_id"
    fi

    # Find assignee
    local user_response assignee_id
    user_response=$(linear_query '
        query($name: String!) {
            users(filter: { displayName: { containsIgnoreCase: $name } }) {
                nodes { id name displayName }
            }
        }
    ' "$(jq -n --arg n "$assignee_name" '{name: $n}')")

    assignee_id=$(echo "$user_response" | jq -r '.data.users.nodes[0].id // empty')
    if [ -z "$assignee_id" ]; then
        # Try name field as fallback
        user_response=$(linear_query '
            query($name: String!) {
                users(filter: { name: { containsIgnoreCase: $name } }) {
                    nodes { id name displayName }
                }
            }
        ' "$(jq -n --arg n "$assignee_name" '{name: $n}')")
        assignee_id=$(echo "$user_response" | jq -r '.data.users.nodes[0].id // empty')
    fi

    if [ -z "$assignee_id" ]; then
        echo "  Warning: User '$assignee_name' not found (will skip assignee)" >&2
    else
        local display_name
        display_name=$(echo "$user_response" | jq -r '.data.users.nodes[0].displayName // .data.users.nodes[0].name')
        echo "  Assignee: $display_name → $assignee_id"
    fi

    # Export for use by other functions
    export LINEAR_TEAM_ID="$team_id"
    export LINEAR_PROJECT_ID="${project_id:-}"
    export LINEAR_ASSIGNEE_ID="${assignee_id:-}"
    export LINEAR_STATE_TODO="${todo_id:-}"
    export LINEAR_STATE_IN_PROGRESS="${ip_id:-}"
    export LINEAR_STATE_IN_REVIEW="${ir_id:-}"
    export LINEAR_STATE_DONE="${done_id:-}"
    export LINEAR_STATE_BLOCKED="${blocked_id:-}"

    echo ""
    echo "IDs resolved. Export variables set."
}

# ─── create-issue: Create a parent issue ───

linear_create_issue() {
    local title="$1"
    local description="${2:-}"
    local due_date="${3:-}"
    local estimate="${4:-}"
    local milestone_id="${5:-}"
    local priority
    priority=$(config_get "priority")

    # Write description to temp file to avoid shell escaping issues with code blocks
    local desc_file
    desc_file=$(mktemp)
    printf '%s' "$description" > "$desc_file"

    local vars
    vars=$(jq -n \
        --arg teamId "${LINEAR_TEAM_ID:-}" \
        --arg title "$title" \
        --rawfile desc "$desc_file" \
        --argjson priority "${priority:-2}" \
        --arg assigneeId "${LINEAR_ASSIGNEE_ID:-}" \
        --arg stateId "${LINEAR_STATE_TODO:-}" \
        --arg dueDate "$due_date" \
        --arg projectId "${LINEAR_PROJECT_ID:-}" \
        --arg milestoneId "$milestone_id" \
        '{
            teamId: $teamId,
            title: $title,
            description: $desc,
            priority: $priority,
            assigneeId: (if $assigneeId != "" then $assigneeId else null end),
            stateId: (if $stateId != "" then $stateId else null end),
            dueDate: (if $dueDate != "" then $dueDate else null end),
            projectId: (if $projectId != "" then $projectId else null end),
            projectMilestoneId: (if $milestoneId != "" then $milestoneId else null end)
        } | with_entries(select(.value != null))')

    rm -f "$desc_file"

    # Add estimate separately (it's an Int, not String)
    if [ -n "$estimate" ]; then
        vars=$(echo "$vars" | jq --argjson est "$estimate" '. + {estimate: $est}')
    fi

    local response
    response=$(linear_query '
        mutation($input: IssueCreateInput!) {
            issueCreate(input: $input) {
                success
                issue { id identifier title url }
            }
        }
    ' "$(jq -n --argjson input "$vars" '{input: $input}')")

    local issue_id identifier url
    issue_id=$(echo "$response" | jq -r '.data.issueCreate.issue.id // empty')
    identifier=$(echo "$response" | jq -r '.data.issueCreate.issue.identifier // empty')
    url=$(echo "$response" | jq -r '.data.issueCreate.issue.url // empty')

    if [ -z "$issue_id" ]; then
        echo "Error: Failed to create issue" >&2
        echo "$response" | jq . >&2
        return 1
    fi

    echo "$issue_id|$identifier|$url"
}

# ─── create-sub-issue: Create a sub-issue linked to parent ───

linear_create_sub_issue() {
    local parent_id="$1"
    local title="$2"
    local description="${3:-}"
    local due_date="${4:-}"
    local estimate="${5:-}"
    local milestone_id="${6:-}"
    local priority
    priority=$(config_get "priority")

    # Write description to temp file to avoid shell escaping issues with code blocks
    local desc_file
    desc_file=$(mktemp)
    printf '%s' "$description" > "$desc_file"

    local vars
    vars=$(jq -n \
        --arg teamId "${LINEAR_TEAM_ID:-}" \
        --arg title "$title" \
        --rawfile desc "$desc_file" \
        --argjson priority "${priority:-2}" \
        --arg assigneeId "${LINEAR_ASSIGNEE_ID:-}" \
        --arg stateId "${LINEAR_STATE_TODO:-}" \
        --arg dueDate "$due_date" \
        --arg projectId "${LINEAR_PROJECT_ID:-}" \
        --arg milestoneId "$milestone_id" \
        --arg parentId "$parent_id" \
        '{
            teamId: $teamId,
            title: $title,
            description: $desc,
            priority: $priority,
            parentId: $parentId,
            assigneeId: (if $assigneeId != "" then $assigneeId else null end),
            stateId: (if $stateId != "" then $stateId else null end),
            dueDate: (if $dueDate != "" then $dueDate else null end),
            projectId: (if $projectId != "" then $projectId else null end),
            projectMilestoneId: (if $milestoneId != "" then $milestoneId else null end)
        } | with_entries(select(.value != null))')

    rm -f "$desc_file"

    if [ -n "$estimate" ]; then
        vars=$(echo "$vars" | jq --argjson est "$estimate" '. + {estimate: $est}')
    fi

    local response
    response=$(linear_query '
        mutation($input: IssueCreateInput!) {
            issueCreate(input: $input) {
                success
                issue { id identifier title url parent { id identifier } }
            }
        }
    ' "$(jq -n --argjson input "$vars" '{input: $input}')")

    local issue_id identifier url
    issue_id=$(echo "$response" | jq -r '.data.issueCreate.issue.id // empty')
    identifier=$(echo "$response" | jq -r '.data.issueCreate.issue.identifier // empty')
    url=$(echo "$response" | jq -r '.data.issueCreate.issue.url // empty')

    if [ -z "$issue_id" ]; then
        echo "Error: Failed to create sub-issue" >&2
        echo "$response" | jq . >&2
        return 1
    fi

    echo "$issue_id|$identifier|$url"
}

# ─── next-todo: Get next unstarted sub-issue ───

linear_next_todo() {
    local response
    response=$(linear_query '
        query($projectId: String!, $teamId: String!) {
            issues(
                filter: {
                    project: { id: { eq: $projectId } }
                    team: { id: { eq: $teamId } }
                    state: { type: { eq: "unstarted" } }
                    parent: { null: false }
                }
                first: 1
            ) {
                nodes {
                    id identifier title description url
                    priority estimate dueDate
                    state { id name }
                    parent { id identifier title }
                    projectMilestone { id name }
                }
            }
        }
    ' "$(jq -n --arg p "${LINEAR_PROJECT_ID:-}" --arg t "${LINEAR_TEAM_ID:-}" '{projectId: $p, teamId: $t}')")

    local node
    node=$(echo "$response" | jq '.data.issues.nodes[0] // empty')

    if [ -z "$node" ] || [ "$node" = "null" ]; then
        echo ""  # No tickets
        return 0
    fi

    echo "$node"
}

# ─── resolve-issue: Resolve issue identifier to full issue data ───

linear_resolve_issue() {
    local identifier="$1"  # e.g., "SFAI-42"

    local response
    response=$(linear_query '
        query($identifier: String!) {
            issueVcsBranchSearch(branchName: $identifier) {
                id identifier title description url
                state { id name type }
                parent { id identifier title }
                children { nodes { id identifier title state { name type } } }
            }
        }
    ' "$(jq -n --arg id "$identifier" '{identifier: $id}')")

    # issueVcsBranchSearch might not work with identifiers, use search instead
    # Try the issue filter approach
    local team_key issue_number
    team_key=$(echo "$identifier" | sed 's/-.*//')
    issue_number=$(echo "$identifier" | sed 's/.*-//')

    response=$(linear_query '
        query($teamKey: String!, $number: Float!) {
            issues(
                filter: {
                    team: { key: { eq: $teamKey } }
                    number: { eq: $number }
                }
                first: 1
            ) {
                nodes {
                    id identifier title description url
                    state { id name type }
                    parent { id identifier title }
                    children {
                        nodes {
                            id identifier title
                            state { id name type }
                        }
                    }
                }
            }
        }
    ' "$(jq -n --arg k "$team_key" --argjson n "$issue_number" '{teamKey: $k, number: $n}')")

    local node
    node=$(echo "$response" | jq '.data.issues.nodes[0] // empty')

    if [ -z "$node" ] || [ "$node" = "null" ]; then
        echo "Error: Issue '$identifier' not found" >&2
        return 1
    fi

    echo "$node"
}

# ─── next-todo-for-parent: Get next unstarted sub-issue of a specific parent ───

linear_next_todo_for_parent() {
    local parent_id="$1"  # Linear internal ID (UUID)

    local response
    response=$(linear_query '
        query($teamId: String!, $parentId: ID!) {
            issues(
                filter: {
                    team: { id: { eq: $teamId } }
                    state: { type: { eq: "unstarted" } }
                    parent: { id: { eq: $parentId } }
                }
                first: 1
                orderBy: createdAt
            ) {
                nodes {
                    id identifier title description url
                    priority estimate dueDate
                    state { id name }
                    parent { id identifier title }
                    projectMilestone { id name }
                }
            }
        }
    ' "$(jq -n --arg t "${LINEAR_TEAM_ID:-}" --arg p "$parent_id" '{teamId: $t, parentId: $p}')")

    local node
    node=$(echo "$response" | jq '.data.issues.nodes[0] // empty')

    if [ -z "$node" ] || [ "$node" = "null" ]; then
        echo ""  # No tickets
        return 0
    fi

    echo "$node"
}

# ─── get-sub-issues: Get all sub-issues of a parent (any state) ───

linear_get_sub_issues() {
    local parent_id="$1"

    local response
    response=$(linear_query '
        query($teamId: String!, $parentId: ID!) {
            issues(
                filter: {
                    team: { id: { eq: $teamId } }
                    parent: { id: { eq: $parentId } }
                }
                orderBy: createdAt
            ) {
                nodes {
                    id identifier title
                    state { id name type }
                    assignee { displayName }
                }
            }
        }
    ' "$(jq -n --arg t "${LINEAR_TEAM_ID:-}" --arg p "$parent_id" '{teamId: $t, parentId: $p}')")

    echo "$response" | jq '.data.issues.nodes // []'
}

# ─── set-status: Update issue state ───

linear_set_status() {
    local issue_id="$1"
    local status="$2"  # todo | in_progress | in_review | done | blocked

    local state_id
    case "$status" in
        todo)        state_id="${LINEAR_STATE_TODO:-}" ;;
        in_progress) state_id="${LINEAR_STATE_IN_PROGRESS:-}" ;;
        in_review)   state_id="${LINEAR_STATE_IN_REVIEW:-}" ;;
        done)        state_id="${LINEAR_STATE_DONE:-}" ;;
        blocked)     state_id="${LINEAR_STATE_BLOCKED:-}" ;;
        *)           echo "Unknown status: $status" >&2; return 1 ;;
    esac

    if [ -z "$state_id" ]; then
        echo "Warning: State ID for '$status' not resolved. Run 'linear-api.sh init' first." >&2
        return 1
    fi

    local response
    response=$(linear_query '
        mutation($id: String!, $stateId: String!) {
            issueUpdate(id: $id, input: { stateId: $stateId }) {
                success
                issue { id identifier state { name } }
            }
        }
    ' "$(jq -n --arg id "$issue_id" --arg s "$state_id" '{id: $id, stateId: $s}')")

    local success
    success=$(echo "$response" | jq -r '.data.issueUpdate.success // false')
    if [ "$success" != "true" ]; then
        echo "Error: Failed to update status" >&2
        echo "$response" | jq . >&2
        return 1
    fi

    local new_state
    new_state=$(echo "$response" | jq -r '.data.issueUpdate.issue.state.name')
    echo "Updated $(echo "$response" | jq -r '.data.issueUpdate.issue.identifier') → $new_state"
}

# ─── comment: Add comment to issue ───

linear_comment() {
    local issue_id="$1"
    local body="$2"

    local response
    response=$(linear_query '
        mutation($issueId: String!, $body: String!) {
            commentCreate(input: { issueId: $issueId, body: $body }) {
                success
                comment { id }
            }
        }
    ' "$(jq -n --arg id "$issue_id" --arg b "$body" '{issueId: $id, body: $b}')")

    local success
    success=$(echo "$response" | jq -r '.data.commentCreate.success // false')
    if [ "$success" != "true" ]; then
        echo "Error: Failed to add comment" >&2
        return 1
    fi

    echo "Comment added."
}

# ─── find-or-create-milestone: Get milestone ID for a release name ───

linear_find_or_create_milestone() {
    local milestone_name="$1"
    local target_date="${2:-}"

    if [ -z "${LINEAR_PROJECT_ID:-}" ]; then
        echo ""
        return 0
    fi

    # Try to find existing
    local response
    response=$(linear_query '
        query($projectId: String!) {
            project(id: $projectId) {
                projectMilestones {
                    nodes { id name }
                }
            }
        }
    ' "$(jq -n --arg p "$LINEAR_PROJECT_ID" '{projectId: $p}')")

    local milestone_id
    milestone_id=$(echo "$response" | jq -r --arg name "$milestone_name" \
        '.data.project.projectMilestones.nodes[] | select(.name == $name) | .id' | head -1)

    if [ -n "$milestone_id" ]; then
        echo "$milestone_id"
        return 0
    fi

    # Create new milestone
    local create_vars
    create_vars=$(jq -n \
        --arg projectId "$LINEAR_PROJECT_ID" \
        --arg name "$milestone_name" \
        --arg targetDate "$target_date" \
        '{
            projectId: $projectId,
            name: $name,
            targetDate: (if $targetDate != "" then $targetDate else null end),
            sortOrder: 0
        } | with_entries(select(.value != null))')

    local create_response
    create_response=$(linear_query '
        mutation($input: ProjectMilestoneCreateInput!) {
            projectMilestoneCreate(input: $input) {
                success
                projectMilestone { id name }
            }
        }
    ' "$(jq -n --argjson input "$create_vars" '{input: $input}')")

    milestone_id=$(echo "$create_response" | jq -r '.data.projectMilestoneCreate.projectMilestone.id // empty')
    echo "$milestone_id"
}

# ─── CLI mode: run as standalone command ───

if [[ "${BASH_SOURCE[0]:-$0}" == "${0}" ]]; then
    cmd="${1:-help}"
    shift || true

    case "$cmd" in
        init)
            linear_init
            ;;
        create-issue)
            linear_init >/dev/null 2>&1
            linear_create_issue "$@"
            ;;
        create-sub-issue)
            linear_init >/dev/null 2>&1
            linear_create_sub_issue "$@"
            ;;
        next-todo)
            linear_init >/dev/null 2>&1
            linear_next_todo
            ;;
        next-todo-for-parent)
            linear_init >/dev/null 2>&1
            # Resolve identifier to ID first
            local parent_data parent_id
            parent_data=$(linear_resolve_issue "$1")
            parent_id=$(echo "$parent_data" | jq -r '.id')
            linear_next_todo_for_parent "$parent_id"
            ;;
        resolve-issue)
            linear_init >/dev/null 2>&1
            linear_resolve_issue "$@"
            ;;
        get-sub-issues)
            linear_init >/dev/null 2>&1
            local parent_data parent_id
            parent_data=$(linear_resolve_issue "$1")
            parent_id=$(echo "$parent_data" | jq -r '.id')
            linear_get_sub_issues "$parent_id"
            ;;
        set-status)
            linear_init >/dev/null 2>&1
            linear_set_status "$@"
            ;;
        comment)
            linear_init >/dev/null 2>&1
            linear_comment "$@"
            ;;
        help|*)
            echo "Usage: $0 <command> [args]"
            echo ""
            echo "Commands:"
            echo "  init                    Resolve team/project/user/state IDs"
            echo "  create-issue            <title> [description] [due_date] [estimate] [milestone_id]"
            echo "  create-sub-issue        <parent_id> <title> [description] [due_date] [estimate] [milestone_id]"
            echo "  next-todo               Get next unstarted sub-issue in the project"
            echo "  next-todo-for-parent    <identifier> Get next unstarted sub-issue of a parent"
            echo "  resolve-issue           <identifier> Resolve issue identifier to full data"
            echo "  get-sub-issues          <identifier> Get all sub-issues of a parent"
            echo "  set-status              <issue_id> <todo|in_progress|in_review|done|blocked>"
            echo "  comment                 <issue_id> <body>"
            ;;
    esac
fi
