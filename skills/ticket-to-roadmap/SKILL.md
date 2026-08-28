---
name: ticket-to-roadmap
description: Use when asked to create a project roadmap, timeline, or delivery plan from a ticket, spec, or feature description. Generates a non-technical roadmap table suitable for stakeholders.
allowed-tools: Read, Write, Glob, Grep, Bash, AskUserQuestion, WebFetch
---

# Ticket to Roadmap

Turn a parent ticket into a structured project roadmap for non-technical stakeholders. Outputs a markdown table that pastes cleanly into Notion.

## Process

### Step 1: Gather the Ticket

Ask the user to point you to the ticket. It lives either:
- **In a folder**: a file path to a spec, ticket markdown, or feature description
- **On Linear**: a Linear ticket ID or URL (use LINEAR_API_KEY from `.env` to fetch)

Read the ticket and all linked/child content to understand the full scope.

### Step 2: Collect Parameters

Ask the user the following using AskUserQuestion:

1. **Project start date** — "What is the project start date? (e.g. 2026-04-06)"
2. **Total timeframe** — "How many weeks should this project fit into?"
3. **Total project cost** — "What is the total project budget? (leave blank to skip pricing)"

### Step 3: Analyze and Decompose

Break the ticket into deliverable rows. Each row is a logical work item that a non-technical person can understand.

**Rules for decomposition:**
- Each row should be a clear, self-contained deliverable
- Order rows by dependency (what must come first)
- Group related work into milestones
- Keep cell content short — max 5-6 words per bullet, max 5 bullets per cell
- Timeline per row: **0.5 weeks** (half a week) or **1 week** — no other increments
- Rows must fit within the total timeframe the user specified
- Dates should not overlap for dependent items; independent items can run in parallel

**Language rules (non-technical audience):**
- Primary Objective: plain English, no jargon (e.g. "User Login System" not "OAuth2 PKCE Implementation")
- Key Technical Components: brief, scannable bullet points. Use terms the client would understand where possible, but technical component names are acceptable here.

### Step 4: Calculate Dates

- Start from the user-provided start date
- Each row gets a start date and end date based on its timeline and dependencies
- Half-week = starts Monday ends Wednesday, or starts Thursday ends Friday
- Full week = starts Monday ends Friday
- Dependent rows start after their dependency ends (next half-week boundary)
- Independent rows can overlap

### Step 5: Distribute Cost (if provided)

If the user gave a total project cost:
- Distribute proportionally by timeline (a 1-week row gets 2x the cost of a 0.5-week row)
- Round to clean numbers
- Show as currency in the Price column

If no cost was provided:
- Include the Price column but leave all cells empty

### Step 6: Output the Roadmap

Output a single markdown table with these columns in this exact order:

```
| # | Dependencies | Milestone | Primary Objective | Key Technical Components | Timeline | Price | Start Date | End Date |
```

**Column definitions:**

| Column | Content |
|--------|---------|
| # | Row number (1, 2, 3...) |
| Dependencies | Row numbers this depends on, or "—" if none |
| Milestone | Milestone number (1, 2, 3...) — group related rows under the same milestone |
| Primary Objective | Short name for the deliverable |
| Key Technical Components | Brief bullet list of what is included (use line breaks within cell) |
| Timeline | "0.5" or "1" (in weeks) |
| Price | Cost for this row, or empty if no budget was given |
| Start Date | e.g. "March 2, 2026" |
| End Date | e.g. "March 9, 2026" |

### Step 7: Present and Confirm

Show the roadmap to the user. Ask if they want to:
- Adjust any row's scope, timeline, or grouping
- Add or remove rows
- Change milestone groupings
- Save to a file

## Rules

- NEVER use emojis anywhere in the output
- NEVER put more than 5 bullet points in a single cell
- NEVER use timeline values other than 0.5 or 1 (weeks)
- NEVER exceed the user's specified total timeframe
- ALWAYS include the Price column, even if empty
- ALWAYS order rows so dependencies come before the rows that depend on them
- ALWAYS use plain, non-technical language for Primary Objective
- KEEP each cell concise — if you need a paragraph, the row should be split

## Example Output

```markdown
| # | Dependencies | Milestone | Primary Objective | Key Technical Components | Timeline | Price | Start Date | End Date |
|---|--------------|-----------|-------------------|--------------------------|----------|-------|------------|----------|
| 1 | — | 1 | Project Setup | Project configuration, Navigation architecture, App state management, Base data layer, Async structure | 1 | $5,000 | March 2, 2026 | March 9, 2026 |
| 2 | 1 | 1 | User Login System | Apple and Google sign-in, Email authentication, Session persistence, Login and registration flows, Account state handling | 0.5 | $2,500 | March 2, 2026 | March 9, 2026 |
| 3 | 1, 2 | 2 | Onboarding Flow | Relationship selection, Setup steps, Preference configuration, Navigation logic, Progress persistence | 0.5 | $2,500 | March 2, 2026 | March 9, 2026 |
| 4 | 1, 2 | 2 | Profile Management | Profile list, Create and edit profiles, Metadata handling, Duplication and deletion, Backend sync | 1 | $5,000 | March 9, 2026 | March 16, 2026 |
| 5 | 1, 2 | 2 | Media and Voice | Photo selection and upload, Audio recording, Playback preview, Cloud storage integration, Upload state handling | 0.5 | $2,500 | March 16, 2026 | March 23, 2026 |
```

## Start

Parse the provided argument (file path, Linear ticket ID, or URL). If no argument given, ask the user to point you to the ticket.

$ARGUMENTS
