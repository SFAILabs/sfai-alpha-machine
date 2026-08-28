---
name: docgen
description: Generate GitBook-compatible documentation organized by persona (Owner, Admin, Developer). Use when asked to generate docs, create documentation, or document a project.
allowed-tools: Read, Write, Glob, Grep, Bash(find:*, ls:*, cat:*, cp:*, mkdir:*)
argument-hint: [--quick]
---

# Docgen: AI Documentation Generator

Generate professional GitBook documentation by scanning and analyzing your codebase. Documentation is organized by persona: Owner (Overview), Admin (Setup), Developer (Codebase), and a comprehensive API Reference for mobile/external developers.

## Quick Start

- `/docgen` - Interactive mode (asks questions, generates all sections)
- `/docgen --quick` - Generate with defaults (auto-detect project info)

## What Gets Generated

**Always generates ALL 4 segments:**

### Overview (For Owners/Stakeholders)
- **Value Delivered** (`overview/value-delivered.md`) - What the system does and business value
- **Examples** (`overview/examples.md`) - Concrete input/output examples
- **Cost & Performance** (`overview/cost-performance.md`) - Operational costs and controls

### Setup (For Admins/Operators)
- **Quick Setup** (`setup/quick-setup.md`) - Get running in minutes
- **Architecture** (`setup/architecture.md`) - System design with Mermaid diagrams
- **Environments** (`setup/environments.md`) - Local/staging/production config
- **Monitoring** (`setup/monitoring.md`) - Logs, metrics, alerts
- **Failure Modes** (`setup/failure-modes.md`) - Troubleshooting FAQ

### Codebase (For Developers)
- **Repository Structure** (`codebase/structure.md`) - Where code lives
- **Models & Code** (`codebase/models.md`) - Key abstractions and patterns
- **Testing** (`codebase/testing.md`) - How to test changes
- **Tech Debt** (`codebase/tech-debt.md`) - Known issues and next steps

### API Reference (For Mobile/External Developers)
Subpages are **dynamically generated** based on API routes found in the codebase. Every project gets:
- **Overview** (`api-reference/README.md`) - Base URLs, auth summary, common patterns, error codes, pagination conventions
- **One subpage per API domain** (`api-reference/{domain}.md`) - e.g., `authentication.md`, `users.md`, `payments.md` — determined by scanning route files and grouping logically
- **Mobile Development Guide** (`api-reference/mobile-guide.md`) - Token storage, SSE consumption, retry strategies, offline patterns

## Instructions for Claude

When `/docgen` is invoked, follow this process:

### Step 1: Gather Project Info

Use AskUserQuestion to ask:
1. **Project name** - Or detect from package.json, pyproject.toml, or folder name
2. **Project description** - One sentence summary
3. **Logo path** - Optional, path to logo image (or skip)
4. **Output directory** - Default: `./docs/gitbook`

If `--quick` argument is passed, auto-detect everything and skip questions.

### Step 2: Scan Codebase

Use tools to understand the project structure:

```
# Find source files
Glob: **/*.py, **/*.ts, **/*.js, **/*.go, **/*.java

# Find configuration
Glob: **/package.json, **/pyproject.toml, **/*.yaml, **/*.yml, **/Dockerfile*

# Read key files
Read: README.md, package.json, pyproject.toml

# Find patterns
Grep: TODO|FIXME|HACK (for tech debt)
Grep: test_|_test.py|.test.ts (for tests)

# Find ALL API routes (critical for API Reference segment)
Glob: **/api/**/route.ts, **/api/**/route.js       # Next.js App Router
Glob: **/routes/**/*.py, **/api/**/*.py              # FastAPI/Flask/Django
Glob: **/controllers/**/*.ts, **/controllers/**/*.js # Express/NestJS
Grep: @app.route|@router|@Get|@Post|@Controller     # Decorator-based routing

# Find database type definitions (for accurate API response schemas)
Glob: **/types/supabase.ts, **/prisma/schema.prisma, **/models/**/*.py
```

### Step 3: Ask Clarifying Questions

Based on scan results, use AskUserQuestion to ask about:
- Any specific focus areas or priorities
- External services/APIs used (if not auto-detected)
- Deployment targets (if not obvious from config files)

**Important:** Always generate ALL 4 segments - they are not optional.

### Step 4: Generate Documentation

For each document, follow the 8-section mental framework:
1. **Role** - Write as expert technical writer for that persona
2. **Task Context** - Include scanned codebase information
3. **Task** - Generate the specific document type
4. **Instructions** - Follow the template structure
5. **How To Think** - Consider what that persona needs to know
6. **Rules** - Keep accurate, mark unknowns with `<!-- TODO: description -->`
7. **Output Format** - GitBook-compatible markdown
8. **Example Output** - Reference the templates

### Step 4b: Generate API Reference Segment

This is the most detail-intensive segment. Follow these instructions precisely:

**Route Discovery:**
- Read EVERY route handler file found in Step 2 — no skipping, no summarizing
- Group endpoints by logical domain (auth, users, payments, etc.)
- Create one subpage per domain

**Per-Endpoint Documentation (mandatory for EVERY endpoint):**
- HTTP method + full path
- Description (one sentence)
- Auth required (yes/no, what role if applicable)
- Path parameters with types
- Query parameters with types, defaults, required/optional
- Request body JSON example (full, realistic values — never use `...` or placeholders)
- Response JSON example (full, realistic values — never use `...` or placeholders)
- Error response examples (401, 403, 404, 422 as applicable)
- Notes/caveats (rate limits, side effects, streaming, etc.)

**Special Patterns to Document:**
- **Streaming endpoints (SSE)**: Document event format, include consumption examples for Swift (`URLSession`) and Kotlin (`OkHttp`)
- **WebSocket/Realtime subscriptions**: Channel names, event payloads, subscribe/unsubscribe patterns
- **File upload endpoints**: Multipart format, size limits, allowed MIME types
- **Webhook endpoints**: Signature verification, retry behavior, idempotency
- **Cron/internal endpoints**: Auth mechanism (e.g., `CRON_SECRET`), scheduling config

**Mobile Development Guide (`api-reference/mobile-guide.md`):**
- Token storage (Keychain on iOS, Keystore on Android — never localStorage)
- Network retry strategies with exponential backoff
- SSE consumption patterns with Swift and Kotlin code examples
- Pagination patterns (cursor vs offset, infinite scroll implementation)
- File upload from mobile (multipart, progress tracking)
- Offline-first considerations
- Push notification integration points

**Cross-referencing:**
- Read database type definition files (e.g., `types/supabase.ts`, Prisma schema, SQLAlchemy models) to get exact field types and enums
- Don't guess types — always read the source code

**Verification after generation:**
- Every route file found in scan must have at least one documented endpoint
- All JSON examples must be valid JSON
- No placeholder `...` in request/response examples
- Every endpoint must have auth requirements documented

### Step 5: Create Output Structure

Create this structure in the output directory:

```
docs/gitbook/
├── SUMMARY.md              # GitBook navigation
├── README.md               # Landing page with logo
├── assets/                 # Logo and images
│   └── logo.png
├── overview/               # Owner persona
│   ├── value-delivered.md
│   ├── examples.md
│   └── cost-performance.md
├── setup/                  # Admin persona
│   ├── quick-setup.md
│   ├── architecture.md
│   ├── environments.md
│   ├── monitoring.md
│   └── failure-modes.md
├── codebase/               # Developer persona
│   ├── structure.md
│   ├── models.md
│   ├── testing.md
│   └── tech-debt.md
└── api-reference/           # Mobile/External developer persona
    ├── README.md            # Overview: base URLs, auth, common patterns, error codes
    ├── {domain}.md          # One file per API domain (dynamically determined)
    └── mobile-guide.md      # Mobile development best practices
```

### Step 6: Generate SUMMARY.md

Create GitBook navigation:

```markdown
# Summary

* [Project Name](README.md)

## Overview
* [Value Delivered](overview/value-delivered.md)
* [Examples](overview/examples.md)
* [Cost & Performance](overview/cost-performance.md)

## Setup
* [Quick Setup](setup/quick-setup.md)
* [Architecture](setup/architecture.md)
* [Environments](setup/environments.md)
* [Monitoring](setup/monitoring.md)
* [Failure Modes](setup/failure-modes.md)

## Codebase
* [Repository Structure](codebase/structure.md)
* [Models & Code](codebase/models.md)
* [Testing](codebase/testing.md)
* [Tech Debt](codebase/tech-debt.md)

## API Reference
* [Overview](api-reference/README.md)
* [{Domain Name}](api-reference/{domain}.md)   <!-- one entry per API domain -->
* [Mobile Development Guide](api-reference/mobile-guide.md)
```

### Step 7: Generate README.md Landing Page

```markdown
![Project Name](assets/logo.png)  <!-- if logo provided -->

# Project Name

Project description here.

Welcome to the documentation. Use the navigation on the left to explore:

- **Overview** - What this system does, examples, and costs
- **Setup** - Architecture, environments, monitoring, and troubleshooting
- **Codebase** - Repository structure, models, and testing
- **API Reference** - Complete endpoint documentation for mobile and external developers

---

*Generated by docgen*
```

## Output Formatting Rules

All documents must be GitBook-compatible markdown:

1. **Heading hierarchy** - Start with H1, use proper nesting
2. **Code blocks** - Always include language tag (```python, ```bash, etc.)
3. **Tables** - Use for structured data (env vars, components, etc.)
4. **Hints** - Use `{% hint style="info|warning|danger" %}` for callouts
5. **TODOs** - Mark unknown info with `<!-- TODO: description -->`
6. **Mermaid** - Use for architecture diagrams (```mermaid)
7. **Links** - Use relative paths for cross-document links

## Example Hint Syntax

```markdown
{% hint style="info" %}
This is helpful information.
{% endhint %}

{% hint style="warning" %}
Be careful about this.
{% endhint %}

{% hint style="danger" %}
This is critical - don't skip this!
{% endhint %}
```

## After Generation

Tell the user:
1. Where the docs were generated
2. How to preview with GitBook (`npx gitbook serve` or GitBook app)
3. Any TODOs that need manual attention
