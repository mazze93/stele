# ADR 0004 — The extraction trust boundary

Status: **proposed — scoped, not built** · Date: 2026-08-04 · Amended: 2026-12-02 (key-custody principle, three scenarios, approved stopgap; see below)

## Context

`extractor.ts` posts to `api.anthropic.com` directly from the browser, with the
operator's key in `x-api-key` and `anthropic-dangerous-direct-browser-access:
'true'` (lines 45–47). The model credential lives in the least trusted tier of
a system whose entire thesis is that the harness, not the model, is the
security boundary.

That is the sharpest contradiction in the repo, and it is not theoretical:
browser extensions, devtools, a shared machine, or any XSS in a single-file
bundle all reach a key held there. STELE tells operators to treat pasted
content as hostile while handing the credential to the tier that renders it.

Two facts constrain the fix:

- **`bundle.html` is the product.** A single offline file dropped into a
  session is the delivery model, and ADR-0002 already leans on offline
  operation as a security property. Any relay makes extraction — and only
  extraction — network- and server-dependent.
- ~~**`stele-core` is not deployed.** It exists, is now authenticated (bearer on
  `/api/*`, loopback bind), and owns the durable audit chain. But it runs on
  localhost, so it cannot serve the hosted app at `stele.mazzeleczzare.com`.~~
  **Stale as of 2026-12-02, kept for the record.** `stele-core` is deployed as a
  Cloudflare Worker (`stele-core/wrangler.toml`, Hyperdrive to Postgres via
  Prisma); hosted builds point at it (`site/assemble.zsh`), and
  `docs/research/release-evidence/core-production.json` records the production
  probe. This line misled a later design pass; see the amendment.

## Decision

**Scope the boundary; do not implement it yet.** Browser-direct extraction
stays in place for now, and the README must say so plainly rather than let the
harness framing imply otherwise.

When it is built, the relay is a **first-party STELE surface**, not a borrowed
one. The two candidates were:

- **`stele-core`** — already STELE's trusted tier, already authenticated, keeps
  the extractor system prompt and Zod schema in this repo, no cross-repo
  coupling. Costs: local-only today, so the hosted app gains nothing until it
  is deployed.
- **`tools/adaptive-response`** — already at the edge, so the hosted app
  benefits immediately. Costs: it is a HIGH-posture repo with its own contract
  (`POST /v1/respond` returning `AdaptiveResponse` — confidence scores,
  clarifying-question routing, risk metadata). STELE needs a
  `DirectiveStatePatch`, not that shape. Serving STELE would mean widening a
  schema-driven service into a general relay, which erodes the property that
  makes it worth reusing.

Neither is chosen here. The decision that *is* made: the relay must not become
a generic pass-through in someone else's repo, and whichever tier holds the key
must also hold the extractor system prompt and the response scan — splitting
them puts the prompt on one side of the boundary and its enforcement on the
other.

## Constraints any implementation inherits

1. **The gate stays client-side.** `gate()` runs before content leaves the
   browser. A relay that gates server-side only would ship un-scanned paste
   content off-machine, which is strictly worse than today.
2. **The response scan stays wherever the response first lands.** T-006's
   YUGAMI/TESSITURA pass currently runs in `extractor.ts` before the caller
   sees anything; a relay must run it before returning, not delegate it back.
3. **`LOCKED_FIELDS` enforcement stays client-side regardless.** The browser
   applies the patch, so the browser validates it. Server-side validation is
   additional, never a replacement.
4. **No credential ever reaches the audit trail**, in either tier. ADR-0003
   holds unchanged: boolean only.
5. **EPOCHÉ must survive relay failure.** A relay that is down produces WABI —
   honest diminishment, extraction suspended — not a silent fallback to
   browser-direct.

## Consequences

- Until this is built, the README's harness claims carry an asterisk, and the
  blog post describing STELE's architecture must not present the trust boundary
  as closed.
- `stele-core` being undeployed is now on the critical path for the relay, not
  just for durable audit. That raises the value of deploying it and is the
  strongest argument for the `stele-core` option.
- Choosing `stele-core` and deploying it converges with ADR-0005: the same tier
  that holds the key is the one that would emit the policy envelope.

## Amendment 2026-12-02 — key custody

### The principle

In the owner's words: "we don't let people hang their coat where an attacker
can run off with it, whether my own key or theirs."

Restated as a rule: **no long-lived model credential is held anywhere code we
do not control can run.** That covers the page (any script on the origin,
browser extensions, a compromised dependency in the bundle), and it covers our
own servers when the key is someone else's.

### What an attacker actually wants

Usually the spend, not the key. Any design that moves the key server-side but
hands the browser a long-lived bearer for the relay has moved the target, not
removed it: the bearer is stolen by the same routes the key was. The deploy
path is also a key to the key: whoever can publish the page that collects keys
collects every key typed into it.

### Rules any implementation inherits

These add to the five constraints above.

6. **The page never holds a long-lived credential.** It holds, at most, a
   short-lived pass minted per session and per action, expiring in minutes,
   capped in spend, bound to one route. A stolen pass is worth one capped call.
7. **The operator's key lives in one custodian** that mints those passes. It
   carries a spend cap at the provider and is rotated with
   the pattern in `scripts/provision-cloudflare-secrets.zsh` (PR 129; stdin only, never
   argv, env or file). Which repo is the custodian (`stele-core` or
   `adaptive-response`) is still open; these rules hold either way.
8. **Other people's keys never enter our page or our servers.** Holding them
   server-side moves every coat onto one rack, where one breach takes them
   all. Their keys stay in custody they control, or there is no key.
9. **The custodian's extraction route is not gated by a session token alone.**
   `POST /api/sessions` in `stele-core` is deliberately unauthenticated
   (`stele-core/src/routes/sessions.ts`), so anyone can mint a session. A
   route that spends the operator's key needs its own gate (identity at the
   edge, or the admin secret) and a rate limit.
10. **Whatever the response scan drops, it shows.** Per the visible-only rule
    (2026-11-15): no context is hidden silently.

### Three scoped scenarios

**A. Operator only.** Hosted extraction is for the owner alone.
The custodian sits behind Cloudflare Access; the browser carries only the
Access session (an HttpOnly cookie scripts cannot read) and short-lived passes.

- Strengths: no long-lived secret reaches the page; identity is enforced at the
  edge before any code runs; spend is bounded by the provider cap and the
  pass cap; smallest build.
- Weaknesses: extraction needs the network, so the offline `bundle.html`
  cannot use the relay; ties the gate to one vendor's identity product; if
  `stele-core` is the custodian, one breach there exposes both the ledger
  database and the key.

**B. Hosted for others, operator pays.** Other people use the hosted app and
never supply a key; the custodian spends the operator's key on their behalf.

- Strengths: users hold nothing, so there is nothing to steal from them;
  simplest experience for them; the key stays in one place the operator
  controls.
- Weaknesses: the operator pays for strangers; needs real identity, per-user
  quotas and abuse controls, none of which exist today (session creation is
  open); the custodian becomes a high-value target; who may raise a quota or
  rotate the key is an authority question that waits on Stratum's R4
  registry.

**C. Self-custody.** Other people bring capacity, not a key: they run their
own copy of the custodian on their own Cloudflare account, or point STELE at a
local model and use no key at all.

- Strengths: no shared rack; a breach of the operator's systems takes no one
  else's key; fits the vendor-agnostic, sovereignty-first direction; a local
  model keeps `bundle.html` fully offline.
- Weaknesses: setup burden falls on them; a self-hosted custodian is only as
  secure as its operator; a browser calling a local endpoint meets CORS and
  private-network-access limits; no evidence yet that a local model meets the
  extractor contract (needs the eval suite run against it before any claim).

### Approved stopgap (2026-12-02)

Until a scenario is built, browser-held keys (BYOK) stay, explicitly labelled
as a stopgap that breaks rule 8:

- the key lives in tab memory for **one call**, then is cleared, and is never
  logged or persisted;
- the app UI says so, and says anything running in the page could read it
  while it is held;
- the hosted app at `/app/` gets an enforced CSP that limits where the page
  can send data (`connect-src`, `img-src`, `font-src`, `media-src`), so a
  script that reads the key cannot post it out by those routes. `script-src`
  stays unrestricted until Rocket Loader is off for the hostname; navigation
  is not covered by CSP and remains an exfiltration route.

### Still open

- Which scenario, or which combination (A now, C for others, is one reading).
- Which repo is the custodian, and whether Temenos owns that call (its
  description and its `AUTHORITY.md` disagree about binding STELE).
- Who may rotate, revoke or raise limits: Stratum R4.
