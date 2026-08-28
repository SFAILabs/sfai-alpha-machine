# Roadmap-to-Tickets Pipeline

Autonomous AI implementation pipeline that transforms customer roadmaps into shipped, reviewed code.

The pipeline has **two standalone phases** that can be run independently or chained together:

```
  ┌────────────────────────────────────────────────────────────────┐
  │ PLANNING PIPELINE — plan.sh (human-in-the-loop, run once)     │
  ├────────────────────────────────────────────────────────────────┤
  │                                                                │
  │  Roadmap CSV ──► ingest-roadmap.sh ──► .claude/context/roadmap.md
  │                                              │                 │
  │                                  ┌───────────┘                 │
  │                                  ▼                             │
  │                       spec-milestone.sh                        │
  │                       (runs /interview-me interactively)       │
  │                                  │                             │
  │                                  ▼                             │
  │                       .claude/specs/[milestone]/SPEC.md        │
  │                                  │                             │
  │                                  ▼                             │
  │                       generate-tickets.sh [--push]             │
  │                                  │                             │
  │                       ┌──────────┴──────────┐                  │
  │                       ▼                     ▼                  │
  │              .claude/tickets/       Linear (via API)            │
  │              (local markdown)       Parent issue + sub-issues   │
  │                                     → outputs PARENT_ISSUE_ID  │
  └────────────────────────────────────────────────────────────────┘
                                  │
                    (hand off parent issue ID)
                                  │
  ┌────────────────────────────────────────────────────────────────┐
  │ EXECUTING PIPELINE — execute.sh (autonomous, per sub-issue)    │
  ├────────────────────────────────────────────────────────────────┤
  │                                                                │
  │  execute.sh <PARENT_ISSUE_ID>                                  │
  │                    │                                           │
  │                    ▼                                           │
  │           health-check.sh (validate prerequisites)             │
  │                    │                                           │
  │                    ▼                                           │
  │           Resolve parent → query sub-issues (status: Todo)     │
  │                    │                                           │
  │                    ▼                                           │
  │           Acquire lock file (crash recovery)                   │
  │                    │                                           │
  │                    ▼                                           │
  │           Mark "In Progress" in Linear                         │
  │                    │                                           │
  │                    ▼                                           │
  │           claude --task "<ticket>" + conventions.md (worktree) │
  │                    │                                           │
  │                    ▼                                           │
  │           validate-conventions.sh (lint check, auto-fix)       │
  │                    │                                           │
  │                    ▼                                           │
  │           run-e2e-check.sh (optional)                          │
  │                    │                                           │
  │                    ▼                                           │
  │           git push + gh pr create → milestone/* branch         │
  │                    │                                           │
  │                    ▼                                           │
  │           Mark "In Review" in Linear (with PR URL)             │
  └────────────────────────────────────────────────────────────────┘
                                  │
                                  ▼
           Cubic GitHub App auto-reviews PR
                    │
              ┌─────┴─────┐
              ▼            ▼
         Approved     Changes requested
              │            │
              ▼            ▼
         Ready for    fix-cubic-feedback.sh (via GH Actions or local)
         human demo   (structured feedback + attempt memory)
                           │
                      Max 3 retries, then → "Blocked" in Linear

  COMBINED — run-pipeline.sh (plan + execute in sequence)
  ═══════════════════════════════════════════════════════

  run-pipeline.sh <slug> --push --execute
  → Runs plan.sh, captures parent issue ID, then runs execute.sh

  DEMO & RELEASE (human-controlled)
  ═════════════════════════════════

  Vercel preview URL (auto-deployed per milestone branch)
       +
  Loom recording of milestone walkthrough
       │
       ▼
  Human merges milestone/* → main
  Mark all tickets "Done" in Linear
```

---

## Architecture

### Design Principles

- **Each milestone is independently demo-able** via Vercel preview on its `milestone/*` branch
- **Linear is the single source of truth** for ticket state (Todo → In Progress → In Review → Done/Blocked)
- **Human gate at merge** — AI implements and reviews, human decides when to ship
- **Generalizes across customers** — pipeline lives in `sfai-claude-shared` subtree, customer-specific config stays in each repo

### Linear Structure

```
Linear Project: "yachtmasters"           ← one per customer
  └── Linear Milestone: "Release #1"     ← one per release
        ├── Parent Issue: "ChatGPT UI/UX Alignment"    ← one per roadmap milestone
        │     ├── Sub-issue: "01 — Conversational UI"   ← AI-implementable work unit
        │     ├── Sub-issue: "02 — System prompts"
        │     └── Sub-issue: "03 — Confirmations"
        └── Parent Issue: "AI Chat Refactor"
              └── ...
```

The cron queries Linear for: `project = yachtmasters` AND `status = Todo` AND `parent != null` (sub-issues only).

### Linear Ticket Lifecycle

```
  ┌──────────┐     implement-next-ticket.sh     ┌─────────────┐
  │   Todo   │ ────────────────────────────────► │ In Progress │
  └──────────┘                                   └──────┬──────┘
                                                        │
                                          claude --task completes
                                           + PR created
                                                        │
                                                        ▼
                                                 ┌─────────────┐
                                                 │  In Review   │
                                                 │ (QA state)   │
                                                 └──────┬──────┘
                                                        │
                                          ┌─────────────┴─────────────┐
                                          ▼                           ▼
                                 Cubic approves              Cubic requests changes
                                          │                           │
                                          ▼                    fix-cubic-feedback.sh
                                  Human merges PR              (max 3 retries)
                                          │                           │
                                          ▼                           ▼
                                 ┌────────────┐              ┌───────────┐
                                 │  Deployed   │              │  Canceled  │
                                 │   (Done)    │              │ (Blocked)  │
                                 └────────────┘              └───────────┘
```

### Branching Strategy

```
main (production)
 ├── milestone/chatgpt-ui-ux-alignment     ← Vercel preview = demo URL
 │     ├── feat/chatgpt-ui-ux-alignment/sfai-42    ← one PR per sub-issue
 │     └── feat/chatgpt-ui-ux-alignment/sfai-43
 ├── milestone/ai-chat-refactor
 └── milestone/preventive-maintenance
```

---

## Scripts

All scripts live in `.claude/scripts/pipeline/` and are executable.

### Pipeline Orchestrators

| Script | Purpose | Usage |
|--------|---------|-------|
| `plan.sh` | **PLANNING pipeline** — chains roadmap → spec → tickets → branch | `./plan.sh <slug> [--push] [--skip-roadmap] [--skip-interview]` |
| `execute.sh` | **EXECUTING pipeline** — implements next sub-issue of a parent ticket | `./execute.sh <parent-issue-id> [--dry-run] [--milestone-slug <slug>]` |
| `run-pipeline.sh` | **Combined** — runs planning then execution in sequence | `./run-pipeline.sh <slug> --push --execute` |

### Planning Phase (called by plan.sh)

| Script | Purpose | Usage |
|--------|---------|-------|
| `ingest-roadmap.sh` | Parse roadmap CSV into structured `roadmap.md` | `./ingest-roadmap.sh [csv-filename]` |
| `spec-milestone.sh` | Run `/interview-me` to produce a milestone spec | `./spec-milestone.sh <milestone-slug>` |
| `generate-tickets.sh` | Run `/linear-ticket` to create tickets, optionally push to Linear | `./generate-tickets.sh <milestone-slug> [--push]` |
| `setup-milestone-branch.sh` | Create `milestone/*` branch from main | `./setup-milestone-branch.sh <milestone-slug>` |

### Execution Phase (called by execute.sh)

| Script | Purpose | Usage |
|--------|---------|-------|
| `fix-cubic-feedback.sh` | Auto-fix Cubic review comments on a PR (with structured state tracking) | `./fix-cubic-feedback.sh <pr-number> [--linear-issue-id <id>]` |
| `validate-conventions.sh` | Run project linters after implementation | `./validate-conventions.sh [--auto-fix]` |
| `run-e2e-check.sh` | Run E2E tests against local dev server | `./run-e2e-check.sh --worktree <path> [--workflow <filter>]` |
| `health-check.sh` | Validate pipeline prerequisites | `./health-check.sh` |

### Deprecated

| Script | Status | Replacement |
|--------|--------|-------------|
| `implement-next-ticket.sh` | Deprecated shim | Forwards to `execute.sh --legacy-mode` |

### Shared Library

| Script | Purpose | Usage |
|--------|---------|-------|
| `linear-api.sh` | Linear GraphQL API helper (source or standalone) | `./linear-api.sh <command> [args]` |

### Templates

| File | Purpose |
|------|---------|
| `conventions.md.template` | Starter conventions file — copy to `.claude/conventions.md` |
| `templates/cubic-autofix.yml` | GitHub Actions workflow for Cubic autofix — copy to `.github/workflows/` |
| `templates/e2e-on-approve.yml` | GitHub Actions workflow for E2E on PR approval — copy to `.github/workflows/` |

`linear-api.sh` provides these functions (when sourced) / commands (when run standalone):

```
init                    Resolve team/project/user/state IDs from pipeline.config.yml
create-issue            <title> [description] [due_date] [estimate] [milestone_id]
create-sub-issue        <parent_id> <title> [description] [due_date] [estimate] [milestone_id]
next-todo               Get next unstarted sub-issue in the project (project-wide)
next-todo-for-parent    <identifier> Get next unstarted sub-issue of a specific parent
resolve-issue           <identifier> Resolve issue identifier (e.g., SFAI-42) to full data
get-sub-issues          <identifier> Get all sub-issues of a parent (any state)
set-status              <issue_id> <todo|in_progress|in_review|done|blocked>
comment                 <issue_id> <body>
```

---

## Configuration

### `.claude/pipeline.config.yml` — Customer-specific

```yaml
customer: yacht-masters-hub

linear:
  team: SFAI                           # resolved to ID at runtime
  project: yachtmasters                # resolved to ID at runtime
  assignee: dj                         # resolved to ID at runtime
  priority: 2                          # 1=urgent, 2=high, 3=medium, 4=low
  active_milestone: "Release #1 — End Feb"

milestones:
  - slug: chatgpt-ui-ux-alignment
    branch: milestone/chatgpt-ui-ux-alignment
    release: "Release #1 — End Feb"
    status: pending                    # pending | in-progress | demo-ready | completed

cron:
  schedule: "0 9-17/2 * * 1-5"        # every 2hrs, business hours, weekdays
  timeout_minutes: 30
  max_cubic_retries: 3

validation:
  lint_command: "pnpm lint && pnpm tsc --noEmit"
  auto_fix: true                       # give Claude one fix attempt on lint failure

e2e:
  enabled: false                       # set to true after running /e2e-setup
  dev_command: "pnpm dev"
  health_url: "http://localhost:3000"
  timeout_minutes: 10
  on_failure: "fix_and_retry"          # fix_and_retry | block | skip
```

### `.claude/conventions.md` — Project Conventions

Optional file that gets injected into Claude's task prompt during implementation and autofix.
Copy from `scripts/pipeline/conventions.md.template` and customize for your project.
Defines naming conventions, file structure, patterns, and anti-patterns.

### `.claude/.env` — Secrets (gitignored)

```
LINEAR_API_KEY="lin_api_..."
```

### `cubic.yaml` — Cubic review config (repo root)

Cubic GitHub App reads this for review behavior. Key settings:
- `sensitivity: high` — thorough reviews
- `custom_instructions` — checks acceptance criteria, codebase patterns, demo-ability
- `ignore.files` — skips `.claude/**`, `specs/**`, `tickets/**`, `dist/**`
- `pr_descriptions.generate: true` — auto-generates PR descriptions

### `.github/workflows/cubic-autofix.yml` — Auto-fix trigger

Listens for `pull_request_review` events where Cubic requests changes on `milestone/*` branches. Installs Claude Code in CI, fetches review comments, runs `claude --task` to fix, pushes. Max 3 attempts before commenting and exiting.

---

## File Structure

```
.claude/
├── .env                                    # LINEAR_API_KEY (gitignored)
├── pipeline.config.yml                     # customer-specific pipeline config
├── conventions.md                          # project conventions for Claude (from template)
├── scripts/pipeline/
│   ├── README.md                           # this file
│   ├── plan.sh                            # PLANNING pipeline orchestrator
│   ├── execute.sh                         # EXECUTING pipeline (standalone)
│   ├── run-pipeline.sh                    # Combined: plan → execute
│   ├── implement-next-ticket.sh           # DEPRECATED (forwards to execute.sh)
│   ├── linear-api.sh                       # Linear GraphQL API helper
│   ├── ingest-roadmap.sh                   # CSV → roadmap.md
│   ├── spec-milestone.sh                   # /interview-me orchestrator
│   ├── generate-tickets.sh                 # /linear-ticket → Linear API
│   ├── setup-milestone-branch.sh           # milestone branch creation
│   ├── fix-cubic-feedback.sh              # auto-fix Cubic review comments
│   ├── validate-conventions.sh            # post-implementation lint check
│   ├── run-e2e-check.sh                   # E2E testing integration
│   ├── health-check.sh                    # prerequisite validation
│   ├── conventions.md.template            # conventions starter template
│   └── templates/
│       ├── cubic-autofix.yml              # GH Actions: Cubic autofix
│       └── e2e-on-approve.yml             # GH Actions: E2E on PR approval
├── state/                                  # pipeline state files (gitignored)
│   ├── pr-<number>.json                   # per-PR autofix attempt tracking
│   └── implementing.lock                  # crash recovery lock file
├── specs/                                  # milestone specs (from /interview-me)
│   └── <milestone-slug>/SPEC.md
├── tickets/                                # generated tickets (from /linear-ticket)
│   └── <milestone-slug>/
│       ├── README.md                       # parent issue
│       ├── 01-<sub-issue>.md
│       └── 02-<sub-issue>.md
├── logs/                                   # pipeline execution logs (gitignored)
└── worktrees/                              # git worktrees for implementation (gitignored)

cubic.yaml                                  # Cubic review config (repo root)
.github/workflows/cubic-autofix.yml         # auto-fix trigger (from template)
.github/workflows/e2e-on-approve.yml        # E2E on PR approval (from template)
```

---

## Linear State Mapping (SFAI Team)

The SFAI team has these workflow states. `linear-api.sh` maps them automatically:

| Pipeline State | Linear State | Linear Type |
|---|---|---|
| Todo | Todo | `unstarted` |
| In Progress | In Progress | `started` |
| In Review | Quality Assurance | `canceled` (miscategorized) |
| Done | Deployed | `completed` |
| Blocked | Canceled | `canceled` |

IDs are resolved at runtime by `linear-api.sh init` from human-readable names in `pipeline.config.yml`.

---

## Quickstart

### First-time setup (per customer repo)

```bash
# 1. Add Linear API key
echo 'LINEAR_API_KEY="lin_api_..."' > .claude/.env

# 2. Verify Linear connection
.claude/scripts/pipeline/linear-api.sh init

# 3. Install Cubic GitHub App on the repo
#    → https://github.com/apps/cubic-dev-ai

# 4. Set up project conventions (customize for your codebase)
cp .claude/scripts/pipeline/conventions.md.template .claude/conventions.md
# Edit .claude/conventions.md with your project's naming, patterns, etc.

# 5. Run health check to verify prerequisites
.claude/scripts/pipeline/health-check.sh

# 6. Run the PLANNING pipeline (roadmap → spec → tickets → branch)
.claude/scripts/pipeline/plan.sh chatgpt-ui-ux-alignment --push
# Outputs: PARENT_ISSUE=SFAI-42

# 7. Run the EXECUTING pipeline (implements one sub-issue per call)
.claude/scripts/pipeline/execute.sh SFAI-42 --dry-run   # test first
.claude/scripts/pipeline/execute.sh SFAI-42              # run for real

# 8. Set up cron for autonomous execution
crontab -e
# Add: 0 9-17/2 * * 1-5 cd /path/to/repo && .claude/scripts/pipeline/execute.sh SFAI-42

# 9. (Optional) Run planning + execution in one command
.claude/scripts/pipeline/run-pipeline.sh chatgpt-ui-ux-alignment --push --execute

# 10. (Optional) Copy GitHub Actions workflows
cp .claude/scripts/pipeline/templates/cubic-autofix.yml .github/workflows/
cp .claude/scripts/pipeline/templates/e2e-on-approve.yml .github/workflows/

# 11. (Optional) Set up E2E testing
# First, install the ai-e2e-testing plugin from the marketplace:
#   → https://github.com/SFAILabs/ai-e2e-testing
# In Claude Code: Manage Plugins → Marketplaces → add the URL above → install & activate
# Then run /e2e-setup in Claude Code to scaffold the testing agent
# Finally, set e2e.enabled: true in pipeline.config.yml
```

### Standalone executor (someone else did the planning)

If you receive a Linear parent ticket ID from the planning team:

```bash
# See what sub-issues exist
.claude/scripts/pipeline/linear-api.sh get-sub-issues SFAI-42

# Execute the next Todo sub-issue
.claude/scripts/pipeline/execute.sh SFAI-42

# Set up cron for autonomous execution of all sub-issues
crontab -e
# Add: 0 9-17/2 * * 1-5 cd /path/to/repo && .claude/scripts/pipeline/execute.sh SFAI-42
```

### Adding a new customer

1. Create a new repo (or clone template)
2. Pull `sfai-claude-shared` subtree into `.claude/`
3. Create `.claude/.env` with their Linear API key
4. Edit `.claude/pipeline.config.yml` with their team, project, milestones
5. Install Cubic GitHub App
6. Run the quickstart from step 4

---

## Multi-Customer Architecture

```
sfai-claude-shared (subtree repo)
├── scripts/pipeline/*              # shared pipeline scripts
├── skills/interview-me/            # shared skills
├── skills/linear-ticket/
└── CLAUDE.md                       # shared config template

customer-repo-a/                    customer-repo-b/
├── .claude/ (subtree)              ├── .claude/ (subtree)
│   ├── pipeline.config.yml         │   ├── pipeline.config.yml
│   ├── .env                        │   ├── .env
│   ├── specs/                      │   ├── specs/
│   └── tickets/                    │   └── tickets/
├── cubic.yaml                      ├── cubic.yaml
└── src/                            └── src/
```

Each customer repo:
- Pulls shared tooling from `sfai-claude-shared` via git subtree
- Has its own `pipeline.config.yml` with milestones and Linear config
- Has its own `.claude/.env` with API key
- Runs its own crontab independently
- Has Cubic GitHub App installed independently
