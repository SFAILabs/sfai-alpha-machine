# Sentry setup — every artifact, MCP path and dashboard path

Prefer the Sentry MCP (`https://mcp.sentry.dev/mcp`) when connected — you can do
most of this without the user. Note: an MCP server added mid-session does not
attach to a running session; the user connects it and you continue in a session
that has it, or fall back to the dashboard paths + REST with the personal token
(`Authorization: Bearer`, host `https://sentry.io/api/0/`).

## Org / project / DSN

- MCP: `find_organizations` → `find_projects` → catalog tool `find_dsns`
  (via `search_sentry_tools` + `execute_sentry_tool`). `create_project` if none.
- Dashboard: Settings → Projects → <project> → **Client Keys (DSN)** (left menu,
  under SDK Setup; the direct URL shape is
  `https://<org>.sentry.io/settings/projects/<project>/keys/`).
- The DSN is publishable — safe in chat and in `NEXT_PUBLIC_*` vars.

## Environment variables (hosting)

All scopes (integration + production): `NEXT_PUBLIC_SENTRY_DSN` (or platform
equivalent). Build-time (for source maps): `SENTRY_ORG`, `SENTRY_PROJECT`,
`SENTRY_AUTH_TOKEN` — the auth token here is an **org token** (Settings → Auth
Tokens), which is correct for source maps and ONLY source maps. Verify upload by
checking a release exists after a deploy and deployed chunks carry
`//# debugId=` comments.

## GitHub integration + code mapping

- Dashboard: Settings → Integrations → GitHub → install on the account/org that
  owns the repo; grant the repo.
- Code mapping via API (personal token):
  `POST /api/0/organizations/<org>/code-mappings/` with `{integrationId,
  repositoryId, projectId, stackRoot: "", sourceRoot: "<app_path>/",
  defaultBranch: "<integration_branch>"}` — repo/integration ids from
  `GET /organizations/<org>/repos/` and `/integrations/?includeConfig=0`.
  Enables stack-trace links, suspect commits, and Seer repo access.

## Seer

Settings → Projects → <project> → Seer: connect the repository; Handoff agent =
Seer; **Automation Steps = "Stop after Root Cause"**. Never "Stop after PR
drafted" alongside this pipeline — two fixers, duplicate PRs.

## Alert rule (production loop)

API (personal token) `POST /api/0/projects/<org>/<project>/rules/`:

```json
{
  "name": "Production: new or regressed issue",
  "environment": "production",
  "actionMatch": "any", "filterMatch": "all", "frequency": 30,
  "conditions": [
    {"id": "sentry.rules.conditions.first_seen_event.FirstSeenEventCondition"},
    {"id": "sentry.rules.conditions.regression_event.RegressionEventCondition"}
  ],
  "actions": [
    {"id": "sentry.mail.actions.NotifyEmailAction", "targetType": "IssueOwners",
     "fallthroughType": "ActiveMembers"}
  ]
}
```

Add-on actions to the same rule:
- **Linear** (optional): install the Linear sentry-app (Settings → Integrations →
  Linear; needs a public Linear team). Find its installation uuid via
  `GET /organizations/<org>/sentry-app-installations/`; team choices via
  `GET /sentry-app-installations/<uuid>/external-requests/?projectId=<id>&uri=/hooks/sentry/issues/teams`;
  then append `{"id": "sentry.rules.actions.notify_event_sentry_app.NotifyEventSentryAppAction",
  "sentryAppInstallationUuid": "<uuid>", "hasSchemaFormConfig": true,
  "settings": [{"name":"teamId","value":"<team-uuid>"},{"name":"projectId","value":"<project-uuid>"},{"name":"priority","value":"2"}]}`.
  Set **projectId** — without it tickets land loose in the team instead of the
  product's project. Project choices come from the same external-requests
  endpoint with `uri=/hooks/sentry/issues/projects` (it depends on teamId, so
  pass `dependentData={"teamId":"<team-uuid>"}` url-encoded). The schema also
  offers `assigneeId`, `labelId` and `stateId`.
- **Relay webhook**: after the internal integration exists, append
  `{"id": "sentry.rules.actions.notify_event_service.NotifyEventServiceAction",
  "service": "<internal-integration-slug>"}` (slug from
  `GET /organizations/<org>/sentry-apps/`).

## Internal integration (the webhook)

Dashboard only: Settings → Developer Settings → **New Internal Integration** —
name `autofix-relay`, Webhook URL = the relay URL **on the app host**, toggle
**Alert Rule Action** ON, permissions Event: Read. Copy the **Client Secret**
(→ hosting env `SENTRY_WEBHOOK_CLIENT_SECRET`). The webhook URL is editable later
via `PUT /api/0/sentry-apps/<slug>/ {"webhookUrl": ...}`.

Delivery log for debugging: `GET /api/0/sentry-apps/<slug>/webhook-requests/`
(`responseCode: 0` = Sentry timed out; alert webhooks are not retried).

## Reading the ticket link back

Once the ticket action has run, the Sentry issue exposes it as
`annotations: [{url, displayName}]` on `GET /issues/<id>/` — that is where the
autofix workflow's Slack ping reads the ticket URL from (via the pre-fetched
`issue.json`). Integration-platform apps leave `integrationIssues` and
`pluginIssues` null; `annotations` is the field.

## Verification helpers

- Issues: MCP `search_issues` / `get_sentry_resource`, or
  `GET /organizations/<org>/issues/<id>/` and `.../events/latest/?full=true`.
- Numeric issue id from an event: `GET /projects/<org>/<project>/events/<event-id>/`
  → `groupID`.
- Resolve drill issues when done: MCP `update_issue` status resolved.
