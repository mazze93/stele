# STELE reconciliation — 2026-10-26

Local validation record. No production deployment or runtime assurance is implied.
Baseline: origin/main `3d3a9596cf5e5e62a297b10a1f22b7cbd0b5d4ac`.
Work branch: `security/zanshin-reconciliation`.

## Resolved, with corroboration

| Artifact or finding | Independent evidence | Disposition |
| --- | --- | --- |
| Local branch appeared ahead/behind main | Fresh fetch; `git diff HEAD origin/main` empty; equivalent patches for local `0919432` and squash merge `3d3a959` | Fast-forward local main and branch from current upstream; no replay |
| Old markup-sink security branch | Rule, eval and SECURITY.md byte-identical to main | Already integrated in 1.2; retain branch |
| Independent release clone | Startup changes from `ec79efc` present in main's PR #104, `c5155b2` | Preserve clone; no cherry-pick |
| Earlier audit/perimeter/parser recommendations | Current server-owned chain, authorization middleware, queue, strict parser, recurrence suites | Already implemented; do not reintroduce historical patches |
| Model response instruction/credential gap | Mocked HTTP responses exercise both exported API operations | Scan raw text, canonical JSON and decoded values before exposing fields |
| Parse exceptions losing response findings | Malformed-response tests inspect callback decisions before rejection | Publish YUGAMI/WABI or the stronger detected transition, then withhold |
| Fenced or empty customAppend attempts | Fenced-object and non-string/empty-member regressions | KAPU-003 detects any member; EPOCHÉ remains a hard stop |
| Narrative schema silently stripping unknown members | Extra-field fixture | Strict narrative object; YUGAMI/WABI on unexpected structure |
| Vulnerable dependency versions | Fresh package-manager audits and advisory ranges | App/core Zod 4.6.7; core Hono 4.13.14, fast-uri 3.1.9, undici 7.30.1 |
| Stale agent instructions | Current App, package, workflow, and registry source | Correct release/version source, queue/state publication, scan names, three CI jobs and still-missing mode UI |

The response boundary reuses the existing TOBIRA registry and severity calculation.
APOCRYPHA remains boolean-only. Error messages contain no provider-response excerpts.
Both panels deliver response decisions to the existing enforcement/audit handler.
Manual narrative editing and per-field patch confirmation remain the operator loop.

The undici override is necessary because Miniflare pins an affected version even
in the currently published newer Wrangler manifest. It stays on the patched 7.x
line; no forced Wrangler downgrade or advisory suppression was used.

Relevant advisory records:

- [Zod constrained-collection resource exhaustion](https://github.com/advisories/GHSA-mrhx-c7xc-m3w5)
- [Hono serveStatic path decoding](https://github.com/advisories/GHSA-5r4p-p66f-jhc7)
- [undici excessive content encodings](https://github.com/advisories/GHSA-xjj6-f33q-929c)
- [fast-uri scheme decoding](https://github.com/advisories/GHSA-w74x-v6f9-j3xg)

An affected dependency version is not proof that STELE exposes every advisory's
exploit path. For example, core does not currently mount serveStatic.

## Validation

- Pinned pnpm 12.11.2; frozen app install with lifecycle scripts disabled.
  The initial installed tree was stale, so final checks use the current lockfile.
- `pnpm check`: TypeScript build-mode check, ESLint, 474 tests in 39 files.
  This includes 29 response-boundary tests with mocked fetch; no model request.
- `pnpm build`: self-contained `dist/bundle.html` produced.
- Core: TypeScript check and 56 tests, no database required.
- Worker: Wrangler deployment dry run bundles successfully; no upload.
- Public story examples agree with the real gate and capability table.
- Pinned Apatea against STELE: 5 atoms, 190 variants, 390 checks; no violations
  within case, invisible-character and Unicode-adjacency transformations.
- Three mutations detected: removing decoded-value scanning, removing canonical
  KAPU scanning, and removing integrity-decision publication each turn the
  response-boundary suite red. Source restored after each mutation.
- Four isolated hook cases passed using a stub pnpm: each script exits without
  the Claude remote flag, and requests exactly `install --frozen-lockfile
  --ignore-scripts` when the flag is true. No real installer ran in these cases.
- App and core audits: zero known advisories as of this date.

Local machine-readable receipts are in ignored
`.release/reconciliation-2026-10-26/`: before/after audits, hook checks, operator
file hashes, mutation results, pairing report, and Worker dry-run output.

## Left, with reasons

- **ADR-0004 relay:** browser-direct provider credentials remain a known limit.
  A first-party relay needs a credential-ownership/configuration decision; the
  operator was asked during reconciliation. No implicit fallback relay or
  credential migration was introduced.
- **Hook approval:** this review neither enables nor auto-approves hooks. The
  operator-local Codex copy still depends on Claude-specific environment
  variables and an absolute local command path. Its bytes are unchanged. It
  should not be advertised as a working Codex bootstrap without a separate
  configuration change and lifecycle test in that host.
- **Detection perimeter:** lexical matching does not close semantic paraphrase,
  arbitrary encodings, homoglyphs, or intra-word separators. Existing quarantine
  tests and the research threat model retain those limits. Applying these rules
  to narrative text may surface new legitimate-text signals; no live-model false
  positive rate was measured in this reconciliation.
- **Durability and abuse:** the best-effort audit mirror, unanchored chain,
  anonymous session creation and deployment-specific rate controls retain their
  documented limits. No live database, rate-limit or authorization configuration
  was changed or verified here.
- **Browser/runtime proof:** mocked HTTP plus real enforcement/chain tests are
  bounded evidence. This pass has not driven the modified response flow through
  a rendered browser or verified it in production.
- **Other product work:** user-mode authoring UI and an optional portable machine
  profile are separate work. Narrative persistence remains intentionally
  session-only. Independent release and private session-record clones are retained.

## Discarded

Nothing was discarded, stashed, reset, or deleted. Existing operator-local
`.codex` content is hash-identical to its starting state. No historical security
branch was merged merely because its commit hashes were absent from main.

## Commit checkpoint

The patch is staged locally. Commit signing could not resolve uid 501, with
both the configured SSH signer and the native macOS signer. Signing was not
disabled and no commit was created. Publication and deployment were not attempted.
