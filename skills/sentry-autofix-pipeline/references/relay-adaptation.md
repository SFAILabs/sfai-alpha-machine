# Relay adaptation — the contract, per platform

The relay is the pipeline's trust boundary: everything past it can start a
coding-agent run against the repo. `templates/relay-route.ts.tmpl` is the proven
Next.js App Router implementation (deployed on Vercel). For any other stack,
adapt the implementation but **every invariant below is mandatory** — each one
maps to a real failure or attack:

1. **Verify `Sentry-Hook-Signature`**: hex HMAC-SHA256 of the RAW request body
   with the internal integration's client secret, compared with a
   constant-time equality (guard the length-mismatch throw). 401 on failure.
2. **Respond 2xx in under ~1 second.** Sentry times out (`responseCode: 0` in
   its webhook log) and does not retry alert webhooks. All GitHub work happens
   after the response: Next.js `after()`, Cloudflare `ctx.waitUntil`, or a queue.
3. **Accept only `Sentry-Hook-Resource: event_alert`**; skip others 200.
4. **Tolerate unparseable bodies** (Sentry occasionally truncates; skip, 200).
5. **Strictly numeric issue id** (`/^\d+$/`) or skip — the id flows into
   workflow branch names and API URLs.
6. **Dedupe per issue** via `GET /repos/<slug>/git/matching-refs/heads/fix/sentry-<id>-`
   (exact-prefix query — immune to branch-list pagination). Fall OPEN on lookup
   failure: a duplicate run is bounded by the workflow's own pre-run guard,
   while a dropped first-seen alert never re-fires.
7. **Retry the dispatch** (3 attempts, backoff) — same never-re-fires reason.
8. **Send a `User-Agent` header on every GitHub call** — server-side fetch
   (undici) sends none and GitHub rejects such requests. curl testing masks this.
9. **503 when unconfigured** (`SENTRY_WEBHOOK_CLIENT_SECRET` /
   `GITHUB_DISPATCH_TOKEN` unset) so merging the code before secrets exist is a
   safe no-op.
10. **Dispatch payload**: `event_type: "sentry-alert"`, `client_payload` =
    `{issue_id, title, web_url, environment, triggered_rule}` — the workflow
    re-validates the id and treats the title as untrusted (env-var-only).

Keep the env var names (`SENTRY_WEBHOOK_CLIENT_SECRET`, `GITHUB_DISPATCH_TOKEN`)
identical across platforms so probes and docs stay uniform.

## Platform idioms

- **Vercel / Next.js** (proven): the template as-is. Route must be publicly
  reachable — add it to the auth middleware's public-path allowlist, and beware
  host-routing proxies 307ing unknown API paths (webhook URL = app host).
- **AWS**: API Gateway/Function URL + Lambda cannot "respond then continue" in
  one sync invocation. Two shapes: (a) Lambda verifies signature + validates,
  returns 202, and `InvokeAsync`s a second Lambda (or SQS message) that does
  dedupe+dispatch; (b) Function URL with response streaming + post-response
  work. (a) is simpler and testable.
- **GCP Cloud Run / Functions**: return the response, do GitHub work in a
  Cloud Tasks task (post-response compute on Cloud Run is throttled — don't
  rely on it).
- **Azure Functions**: HTTP trigger validates + 202, then a Queue-trigger
  function does dedupe+dispatch (Durable Functions is overkill).
- **Cloudflare Workers**: `ctx.waitUntil(dispatchWork())` — the closest match
  to the Next.js `after()` shape.

## Probes (identical everywhere)

- Unsigned POST `{}` → **401** expected. 503 = env missing; 307 = host/proxy
  trap; 404 = route not deployed.
- Signed canned `event_alert` body → **202** and a `repository_dispatch`
  workflow run within a minute. Compute the signature with:
  `printf '%s' "$BODY" | openssl dgst -sha256 -hmac "$SECRET" | awk '{print $2}'`.

Port `templates/relay-route.test.ts.tmpl` to the platform's test runner — its six
cases (config guard, bad signature, wrong resource, non-numeric id, happy-path
dispatch, dedupe skip) ARE the contract.
