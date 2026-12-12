# Tab navigation regression — 2026-12-12

Base: 09b87c7ce3dc57a73a857ef1f4cb514e8c6a1598.
Branch: fix/preserve-tab-navigation.

## Reproduced before the patch

At 390 × 844, open Levers → Modes, enter `Navigation draft`, open Output,
and return to Levers. The selected page becomes Session instead of Modes;
reopening Modes shows an empty name field. A focused browser probe reported:

```json
{"probe":"mobile round trip","selected":"Session","expected":"Modes"}
{"probe":"draft retained","value":""}
```

App conditionally removed the complete LeverPanel. Within LeverPanel, switching
tools also removed the outgoing panel, dropping its component-local draft.
The wrapping tool bar used 107px at 667 × 375, reducing usable content height.

## Change and boundaries

Keep keyed Levers and Output views mounted through mobile navigation and layout
breakpoints. Lazily retain visited operator pages, with separate scroll areas.
Use a single horizontally scrolling tool row, focus indicators, and ArrowLeft,
ArrowRight, Home and End navigation. All controls reference stable page IDs.
Audit headings use React-generated IDs to avoid duplicates across retained pages.

Model-input pages remain active-view-only, so leaving them still clears
unconfirmed key input and transient model-response state. The selected route is
preserved, but no new credential retention is introduced. Collaborator context
reinitializes when selected projects change. EPOCHÉ still unmounts the workspace
and offers only deliberate reset; nothing persists across reset or reload.

## Verification

Node 24.22.3, system Chromium with Playwright 1.62.1. Frozen repository lockfile;
no dependency changes. Run:

```sh
pnpm check
pnpm build
# Start pnpm preview on port 4173, then:
STELE_TEST_URL=http://localhost:4173/bundle.html node docs/research/ui-alignment/navigation-smoke.cjs
STELE_TEST_URL=http://localhost:4173/bundle.html node docs/research/ui-alignment/browser-smoke.cjs
```

Typecheck, lint and 193 tests passed. The browser regression passed on the dev
app and compiled single-file bundle: mobile Output round-trip, inner tool changes,
draft preservation across responsive layouts, all ten pages, keyboard traversal,
four small viewport sizes (820/390/667/320px), no document overflow, unique IDs,
and unconfirmed-key clearing on both inner and outer navigation. The existing
mode-authoring/audit-export browser smoke also passed against the bundle, with
no uncaught page exceptions.

The browser scripts require Playwright and Chromium and are explicit checks;
they are not silently represented as part of the Vitest CI suite. No model API
calls or durable server sessions are needed by navigation-smoke.cjs. Remote CI
and deployment status are recorded in the associated PR after publication.
