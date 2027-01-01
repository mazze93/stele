# stele.mazzeleczzare.com

Landing page + hosted app for STELE, served from the `stele` Cloudflare
Pages project (direct upload — not git-connected).

- `public/` — the landing page source (self-hosted fonts, no third-party requests)
- `src/` — the last screen, a React component. `assemble.zsh` builds it to
  `deploy/epoche-finale.js`; the page fetches it only near the end of the scroll
- `vite.config.ts` — build for that component only (the app has its own at the root)
- `public/_headers` — security headers and cache lifetimes (Pages reads it from the upload)
- `public/404.html` — real 404s; without it Pages answers unknown paths with the landing page
- `public/robots.txt`, `public/sitemap.xml` — crawl hints
- `deploy/` is assembled at deploy time and not committed

Font files are named with a content hash (`ebgaramond-wght.7776671e.woff2`) because
`_headers` caches them as immutable. Replace a font by adding a new hashed file
and updating the `@font-face` URL and preload in `index.html`.

To see the last screen locally, serve the assembled `deploy/`. `public/` on its own
is a complete page without it, which is also what visitors get with JavaScript off
or Reduce Motion on.

Cloudflare zone settings live outside this repo. Rocket Loader should be off for
this hostname: it re-defers the walkthrough script, and the landing page's CSP
stays report-only until it is.

Deploy from CI (preferred, once the `CLOUDFLARE_API_TOKEN` and
`CLOUDFLARE_ACCOUNT_ID` repository secrets exist): run the `deploy-site`
workflow on `main`. It runs `pnpm check` and the story check, assembles, and
uploads with the commit hash, so the live site always maps to a commit.

To create or refresh those two secrets, run this on your own machine. It works
for any repository that deploys to Cloudflare Pages: it asks for the repository
and Pages project (suggesting the clone you're in), or takes `--repo` and
`--project`. It asks you to sign in to GitHub if needed, then for a Cloudflare
*bootstrap* token: one you make once in the dashboard (My Profile → API Tokens
→ Create Token → template "Create Additional Tokens"), typed at a hidden prompt
or read from Proton Pass with `--pass-vault` and `--pass-item`. With it the
script creates one deploy token allowed only Pages Write on the account, with a
one-year expiry, checks the new token can read the `stele` project, sets both
secrets and offers to run a deploy workflow you pick. Rerunning updates and
rolls that same token rather than adding another. It never prints a token.
`--check` changes nothing; `--existing-token` skips minting and takes a deploy
token you already have.

```sh
zsh scripts/provision-cloudflare-secrets.zsh
```

Deploy by hand:

```bash
zsh site/assemble.zsh
npm exec --prefix stele-core --no -- wrangler pages deploy site/deploy --project-name=stele --branch=main --commit-hash="$(git rev-parse HEAD)"
```

Routes: `/` landing (primary CTA → `/app/`), `/app/` the compiler.


The root Wrangler output directory is `site/deploy`, matching this assembly.
Hosted builds explicitly enable the public core origin. Plain `pnpm build`
leaves the downloaded/offline bundle's mirror disabled unless configured.
Deploy only a tested committed revision; inspect the active deployment and
exercise the production app and core after upload. Worker rollback does not
reverse database writes. Prior deployment IDs are recorded in release evidence.
