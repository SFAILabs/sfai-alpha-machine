---
name: bug-patterns
description: Use in two moments on any project — (1) after fixing a bug, especially one reported by a client or found in a bug bash, to capture the bug's underlying pattern before it's forgotten; (2) before a release, demo, or client hand-off, to QA the product against the accumulated pattern library. Provides a method for turning individual bugs into reusable, project-agnostic bug classes, plus a growing library of known classes with a test procedure and fix pattern for each.
---

# Bug patterns — capture the class, not the instance

Every bug you fix is an instance of a class. Fixing the instance closes one
ticket; naming the class lets you hunt the same bug in every other project
before a client finds it. This skill is both the **method** for capturing a
bug's nature and the **library** of classes captured so far.

## Part 1 — Capturing a bug's nature (do this after every fix)

When you've root-caused and fixed a bug, spend five minutes generalizing it:

1. **Strip the instance details.** Remove product names, feature names,
   ticket numbers, vendor names, and specific field labels. What's left is
   the shape of the bug.
2. **Ask what property of the system allowed it.** Not "the dropdown was
   missing three options" but "an option list drifted from its
   source-of-truth spec and nothing compared them."
3. **Write the class in three parts:**
   - **Nature** — one or two sentences describing the failure shape in
     words that apply to any project.
   - **How to test** — a procedure someone can run on an app they've never
     seen. If the test needs project knowledge (a spec, a list of expected
     people), say what to ask for, not what the answer was.
   - **Fix pattern** — the change that closes the *class*, not the
     instance: a shared component, a middleware rule, a reconciliation
     path, a validation aligned in both directions.
4. **Check it against the library below.** If the class already exists,
   sharpen the existing entry instead of adding a near-duplicate.
5. **Add it to this file via PR** (this repo's contribution flow). The
   library only compounds if every bug bash feeds it.

The litmus test for a well-captured class: it should **predict** bugs in an
app you haven't seen yet. "The provider dropdown was missing three options"
fails that test; "enum-backed option lists drift from the client's spec
because nobody diffs them after the form first ships" passes it.

## Part 2 — The pattern library

Known classes. During QA, treat each as a hypothesis: assume the bug exists
and try to demonstrate it.

### 1. Cross-actor propagation gaps
**Nature:** in any multi-role/multi-actor system, an action performed by
actor A (create, assign, schedule, cancel) must be observable by every actor
it affects — in *their* view. Writes are usually verified only from the
actor's own account, so the other side's list quietly stays empty.
**How to test:** build a matrix before testing: rows = every mutating action,
columns = every role that should observe it. Log in as each affected role
(one browser profile per role) and verify the artifact appears where that
role expects it. Never accept "it worked for the actor" as a pass.
**Fix pattern:** each role's list has its own query with its own filters
(status, ownership, join tables). Diff the write path's columns against
every reader's filters; add the missing row/status/join the readers key on.

### 2. Role-gated lists vs. multi-hat users
**Nature:** pickers populated by `role = X` filters miss real people,
because real organizations have multi-hat users (a manager who also does
the work). Single-role data models make this structural.
**How to test:** for every people-picker, ask the client for the full list
of people they expect in it and compare. Missing people usually hold a
"higher" role the filter excludes.
**Fix pattern:** broaden the filter to every role that can perform the
function — and align any write-side validation with the same rule (a
stricter validator than the picker means the picker offers people who then
fail to save). Longer term, model capabilities separately from rank.

### 3. Option lists vs. the source-of-truth spec
**Nature:** a select/radio/checkbox list ships with a subset of the
specced options and nobody re-diffs it once the form "works". Conditional
reveals (Other → free text, country → region) drift the same way.
**How to test:** open the client's spec and compare every option list
value-by-value — count, exact labels, order, and every conditional branch.
**Fix pattern:** option lists are often enum-backed, so the fix is a
migration plus the UI list — budget for both. Keep one source of truth the
form, the validator, and the DB all derive from.

### 4. Post-flow redirect dead ends
**Nature:** after completing a flow (signup, onboarding, checkout), the
user lands somewhere that looks logged-out — a marketing page or login
screen — even though their session is fine. Reported as "it made me log
in again". Root cause is usually a redirect to `/` where `/` has no
role/auth dispatch.
**How to test:** walk every flow to its final submit and record the landing
URL. Also hit the app root as an authenticated user. Acceptance rule: an
authenticated user never lands on a marketing or login surface.
**Fix pattern:** redirect to an explicit destination, never to `/` unless
it genuinely dispatches; add a middleware rule bouncing authenticated users
from public surfaces into the app so the class can't recur.

### 5. Silent best-effort failures
**Nature:** a multi-step action (book with a vendor → save locally → send
notifications) where later steps are best-effort. When one fails, the user
saw success on the vendor side and nothing anywhere else. The bug report
sounds impossible: "I did it, but it doesn't exist."
**How to test:** force each step to fail in a dev environment (unset the
API token, point at a failing endpoint) and watch the UX. A transient toast
is a fail; logs that swallow the error are a fail.
**Fix pattern:** persistent inline errors that state what succeeded and
what didn't; a server-side reconciliation path (webhook/cron) that replays
what the client-side call failed to record; structured log lines for every
swallowed exception.

### 6. Cross-system identifier mismatches
**Nature:** joining local records to an external system's by comparing two
"IDs" or "URLs" from different namespaces (a public page URL vs. an API
resource URI; a display slug vs. a canonical id). The equality never fires,
so the integration is silently dead for every event — often forever,
because the failure path returns quietly.
**How to test:** for each webhook/callback handler, capture a real inbound
payload and diff every matching key against what's actually stored. Do this
once with production-shaped data; sample payloads in docs lie.
**Fix pattern:** resolve one namespace to the other via the vendor's API at
match time; add a fallback key (email, secondary id); alert on unmatched
events instead of returning silent 404s.

### 7. UI sized to demo data
**Nature:** dropdowns, cards, and columns sized to placeholder text
truncate real values. Real labels, names, and emails are longer than the
demo data the UI was built with.
**How to test:** populate every constrained control with the longest real
value from the spec (not lorem ipsum); check narrow viewports. Beware CSS
subtleties: `min-width` beats `max-width`, so a "capped" popup can still
overflow.
**Fix pattern:** fix the shared component (e.g. a Select whose popup is
pinned to trigger width), not each form — one change closes the class
app-wide.

### 8. Terminology drift
**Nature:** two words for one concept ("member" vs. "user", "session" vs.
"meeting") used interchangeably across screens — or worse, one word reused
for two different concepts. Clients read it as sloppiness; support reads it
as ambiguity.
**How to test:** list the domain nouns, then grep the codebase for each and
its synonyms. Check the reverse too: is any word doing double duty?
**Fix pattern:** pick one term per concept with the client; sweep
user-facing copy only. Leave internal identifiers (tables, component names)
unless a rename is planned work. Refuse renames that would collide with an
existing concept's name.

## Running a full QA pass

1. Gather inputs first: the client's spec and their expected-people lists
   (classes 2, 3).
2. Build the propagation matrix (class 1) — it's an hour of work and finds
   the worst bugs.
3. Walk every flow end-to-end per role, recording landing URLs (class 4).
4. Force-fail each integration in a dev environment (classes 5, 6).
5. Sweep with real-length data and the terminology grep (classes 7, 8).
6. File one ticket per finding, naming the class — and push the fix that
   closes the class, not just the instance.
7. Found a bug that fits no class? That's a new one — capture it (Part 1)
   and PR it into this library.
