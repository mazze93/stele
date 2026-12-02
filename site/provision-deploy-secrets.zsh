#!/usr/bin/env zsh
# =============================================================================
# provision-deploy-secrets.zsh — Cloudflare deploy credentials into GitHub
# =============================================================================
# Reads a Cloudflare API token (hidden prompt, or Proton Pass), finds the
# Cloudflare account that owns the Pages project, checks the token is active,
# and writes CLOUDFLARE_API_TOKEN and CLOUDFLARE_ACCOUNT_ID as GitHub Actions
# repository secrets for .github/workflows/deploy-site.yml. Optionally runs
# that workflow on main and watches it.
#
# Deterministic: the account is the one that owns the Pages project, never the
#   first in a list; the same token and flags always produce the same secrets.
# Idempotent: secrets are upserts, so a rerun rewrites the same values and
#   changes nothing else. --check verifies everything and sets nothing.
# The token never reaches argv, an environment variable, a file or the output.
#   It lives in one shell variable, goes to Cloudflare through `curl --config -`
#   on stdin and to `gh secret set` on stdin, and is cleared when used.
#
# Usage:    zsh site/provision-deploy-secrets.zsh [options]
# Requires: zsh 5.8+, gh, curl, jq; pass-cli only with --pass-vault/--pass-item
# Token:    Cloudflare API token with Account → Cloudflare Pages → Edit
# Platform: macOS ARM (M-series) + Linux
# =============================================================================

emulate -R zsh
setopt err_exit no_unset pipe_fail
unsetopt xtrace verbose   # tracing would echo the token
IFS=$'\n\t'

# ── Constants ────────────────────────────────────────────────────────────────
readonly CF_API='https://api.cloudflare.com/client/v4'
readonly TOKEN_SECRET='CLOUDFLARE_API_TOKEN'
readonly ACCOUNT_SECRET='CLOUDFLARE_ACCOUNT_ID'
readonly DEPLOY_WORKFLOW='deploy-site.yml'
readonly DEPLOY_REF='main'
readonly TOKEN_PATTERN='^[A-Za-z0-9_-]{20,}$'
readonly ACCOUNT_PATTERN='^[0-9a-f]{32}$'

# ── Settings (flags override) ────────────────────────────────────────────────
typeset -g REPO='mazze93/stele' PROJECT='stele' ACCOUNT_ID=''
typeset -g PASS_VAULT='' PASS_ITEM='' PASS_FIELD='password'
typeset -g MODE='set' DEPLOY='ask'
typeset -g CF_TOKEN=''
typeset -ga DONE_STEPS=() NEXT_STEPS=()

# ── Color helpers (skip formatting when not a TTY) ───────────────────────────
tty_bold='' tty_reset='' tty_green='' tty_yellow='' tty_red=''
if [[ -t 1 ]]; then
  tty_bold=$'\e[1m' tty_reset=$'\e[0m'
  tty_green=$'\e[32m' tty_yellow=$'\e[33m' tty_red=$'\e[31m'
fi
info()    { printf '%s[INFO]%s  %s\n' "$tty_green" "$tty_reset" "$*"; }
warn()    { printf '%s[WARN]%s  %s\n' "$tty_yellow" "$tty_reset" "$*"; }
err()     { printf '%s[ERROR]%s %s\n' "$tty_red" "$tty_reset" "$*" >&2; }
die()     { err "$*"; exit 1; }
section() { printf '\n%s▸ %s%s\n' "$tty_bold" "$*" "$tty_reset"; }

# ── Cleanup ──────────────────────────────────────────────────────────────────
# Nothing is written to disk; the only thing to clear is the token variable.
cleanup() { CF_TOKEN=''; unset CF_TOKEN; }

usage() {
  cat <<'EOF'
Usage: zsh site/provision-deploy-secrets.zsh [options]

  --repo OWNER/NAME     GitHub repository to receive the secrets  [mazze93/stele]
  --project NAME        Cloudflare Pages project to deploy        [stele]
  --account-id ID       use this Cloudflare account instead of discovering it
  --pass-vault VAULT    read the token from Proton Pass (with --pass-item)
  --pass-item TITLE     Proton Pass item title
  --pass-field FIELD    Proton Pass field                         [password]
  --check               verify GitHub access and the token; set nothing
  --deploy              after setting the secrets, deploy main and watch it
  --no-deploy           set the secrets and stop, without asking
  -h, --help            show this help
EOF
}

# ── Arguments ────────────────────────────────────────────────────────────────
parse_args() {
  while (( $# )); do
    case $1 in
      --repo)       REPO=${2:?--repo needs OWNER/NAME}; shift 2 ;;
      --project)    PROJECT=${2:?--project needs a name}; shift 2 ;;
      --account-id) ACCOUNT_ID=${2:?--account-id needs an id}; shift 2 ;;
      --pass-vault) PASS_VAULT=${2:?--pass-vault needs a vault}; shift 2 ;;
      --pass-item)  PASS_ITEM=${2:?--pass-item needs a title}; shift 2 ;;
      --pass-field) PASS_FIELD=${2:?--pass-field needs a field}; shift 2 ;;
      --check)      MODE='check'; shift ;;
      --deploy)     DEPLOY='yes'; shift ;;
      --no-deploy)  DEPLOY='no'; shift ;;
      -h|--help)    usage; exit 0 ;;
      *)            die "Unknown option: $1 (see --help)" ;;
    esac
  done
  validate_args
}

validate_args() {
  if [[ ! $REPO =~ '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' ]]; then
    die "--repo must look like OWNER/NAME"
  fi
  if [[ ! $PROJECT =~ '^[a-z0-9-]+$' ]]; then
    die "--project must be a Pages project name (lowercase, digits, -)"
  fi
  if [[ -n $ACCOUNT_ID && ! $ACCOUNT_ID =~ $ACCOUNT_PATTERN ]]; then
    die "--account-id must be 32 lowercase hex characters"
  fi
  if [[ -n $PASS_VAULT && -z $PASS_ITEM ]] || [[ -z $PASS_VAULT && -n $PASS_ITEM ]]; then
    die "--pass-vault and --pass-item go together"
  fi
  if [[ $MODE == check && $DEPLOY == yes ]]; then
    die "--check sets nothing, so it can't be combined with --deploy"
  fi
}

# ── Pre-flight ───────────────────────────────────────────────────────────────
check_dependencies() {
  section "Checking tools"
  autoload -Uz is-at-least
  if ! is-at-least 5.8; then die "zsh 5.8 or newer is required (this is $ZSH_VERSION)"; fi
  local -a need=(gh curl jq) missing=()
  if [[ -n $PASS_VAULT ]]; then need+=(pass-cli); fi
  local cmd
  for cmd in $need; do
    if (( $+commands[$cmd] )); then info "$cmd: OK"; else missing+=($cmd); fi
  done
  if (( $#missing )); then
    die "Missing tools: ${(j:, :)missing}. Install them, then rerun."
  fi
}

# ── GitHub ───────────────────────────────────────────────────────────────────
ensure_github_auth() {
  section "GitHub sign-in"
  if ! gh auth status --hostname github.com >/dev/null 2>&1; then
    info "The GitHub CLI isn't signed in; starting gh auth login"
    gh auth login --hostname github.com --git-protocol https --web \
      || die "GitHub sign-in didn't finish"
  fi
  local login admin
  login=$(gh api user --jq .login </dev/null) \
    || die "gh is signed in but can't reach the GitHub API"
  info "Signed in to GitHub as $login"
  admin=$(gh api "repos/$REPO" --jq .permissions.admin </dev/null) \
    || die "Can't read $REPO; check the name and your access"
  if [[ $admin != true ]]; then
    die "$login isn't an admin of $REPO; repository secrets need admin"
  fi
  info "Admin access to $REPO: OK"
}

# Prints the secret's last-set time, or "never". Reads nothing from stdin, so
# it can't swallow a value piped to set_secret.
secret_updated_at() {
  local out
  if out=$(gh api "repos/$REPO/actions/secrets/$1" --jq .updated_at </dev/null 2>/dev/null); then
    print -r -- $out
  else
    print -r -- never
  fi
}

# set_secret NAME — value arrives on stdin and goes straight to gh's stdin.
# Fails unless GitHub's last-set time for the secret actually moves.
set_secret() {
  local name=$1 before after
  before=$(secret_updated_at $name)
  gh secret set "$name" --repo "$REPO" >/dev/null || die "gh secret set $name failed"
  after=$(secret_updated_at $name)
  if [[ $after == never || $after == "$before" ]]; then
    die "$name didn't change on GitHub (last set: $before)"
  fi
  info "$name set on $REPO (previously: $before, now: $after)"
  DONE_STEPS+=("Set $name on $REPO")
}

# ── Cloudflare ───────────────────────────────────────────────────────────────
read_token() {
  section "Cloudflare API token"
  if [[ -n $PASS_VAULT ]]; then
    info "Reading the token from Proton Pass: $PASS_VAULT / $PASS_ITEM / $PASS_FIELD"
    CF_TOKEN=$(pass-cli item view --vault-name "$PASS_VAULT" \
      --item-title "$PASS_ITEM" --field "$PASS_FIELD" 2>/dev/null) \
      || die "pass-cli couldn't read that field (is pass-cli signed in?)"
  else
    if [[ ! -t 0 ]]; then die "Run this in a terminal so the token can be typed hidden"; fi
    info "The token needs Account → Cloudflare Pages → Edit on the account that owns '$PROJECT'"
    read -rs 'CF_TOKEN?Paste the Cloudflare API token (input hidden): '
    print -u2 ''
  fi
  CF_TOKEN=${CF_TOKEN//[[:space:]]/}
  if [[ ! $CF_TOKEN =~ $TOKEN_PATTERN ]]; then
    die "That doesn't look like a Cloudflare API token (letters, digits, - and _ only)"
  fi
  info "Token read (${#CF_TOKEN} characters; value not shown)"
}

# cf_get API_PATH — prints Cloudflare's JSON reply. The Authorization header
# reaches curl as a config line on stdin, so the token is never in argv.
cf_get() {
  print -r -- "header = \"Authorization: Bearer ${CF_TOKEN}\"" \
    | curl --silent --show-error --max-time 20 --retry 2 --config - "${CF_API}$1"
}

# Reads a Cloudflare reply on stdin; prints its error codes and messages only.
cf_errors() {
  jq -r '[.errors[]? | "\(.code) \(.message)"] | join("; ") | if . == "" then "no detail" else . end'
}

candidate_accounts() {
  if [[ -n $ACCOUNT_ID ]]; then print -r -- $ACCOUNT_ID; return 0; fi
  local body
  body=$(cf_get '/accounts?per_page=50') || die "Couldn't reach the Cloudflare API"
  if ! jq -e '.success == true' <<<"$body" >/dev/null; then
    die "Cloudflare refused the account list ($(cf_errors <<<"$body")). Pass --account-id if this token is account-scoped."
  fi
  # Sorted so the result never depends on the API's list order.
  jq -r '.result[].id' <<<"$body" | LC_ALL=C sort
}

discover_account() {
  section "Finding the account that owns Pages project '$PROJECT'"
  local -a ids owners=()
  ids=(${(f)"$(candidate_accounts)"})
  local id
  for id in $ids; do
    if [[ ! $id =~ $ACCOUNT_PATTERN ]]; then continue; fi
    if cf_get "/accounts/$id/pages/projects/$PROJECT" | jq -e '.success == true' >/dev/null; then
      owners+=($id)
    fi
  done
  case $#owners in
    0) die "No account this token can see has a Pages project named '$PROJECT'. Check the token's account and its Pages permission." ;;
    1) ACCOUNT_ID=$owners[1] ;;
    *) die "Several accounts have a project named '$PROJECT' (${(j:, :)owners}); rerun with --account-id" ;;
  esac
  info "Account $ACCOUNT_ID owns '$PROJECT', and the token can read it"
}

verify_token() {
  section "Checking the token is active"
  local endpoint body state='' expires=''
  # Account-owned tokens only verify on the account route; user tokens on the user route.
  for endpoint in "/accounts/$ACCOUNT_ID/tokens/verify" '/user/tokens/verify'; do
    body=$(cf_get "$endpoint") || continue
    state=$(jq -r 'if .success == true then .result.status else "" end' <<<"$body")
    if [[ -n $state ]]; then
      expires=$(jq -r '.result.expires_on // "no expiry set"' <<<"$body")
      break
    fi
  done
  if [[ $state != active ]]; then
    die "The token isn't active (status: ${state:-unknown}). Create one with Account → Cloudflare Pages → Edit."
  fi
  info "Token is active; expires: $expires"
  info "Pages write access is proven only by a deploy; reading '$PROJECT' worked"
}

# ── Deploy ───────────────────────────────────────────────────────────────────
want_deploy() {
  case $DEPLOY in
    yes) return 0 ;;
    no)  return 1 ;;
  esac
  if [[ ! -t 0 ]]; then return 1; fi
  local reply=''
  read -r "reply?Deploy $DEPLOY_REF to the live site now with $DEPLOY_WORKFLOW? [y/N]: "
  [[ ${reply:l} == y || ${reply:l} == yes ]]
}

# Newest run id of the deploy workflow on main, or 0. Used as a fence so the
# run we start is told apart by id, with no dependence on clocks.
latest_deploy_run() {
  gh run list --repo "$REPO" --workflow "$DEPLOY_WORKFLOW" --branch "$DEPLOY_REF" \
    --limit 1 --json databaseId --jq '.[0].databaseId // 0' </dev/null
}

find_dispatched_run() {
  local fence=$1 run_id attempt
  for attempt in {1..12}; do
    sleep 5
    run_id=$(latest_deploy_run) || run_id=0
    if (( run_id > fence )); then print -r -- $run_id; return 0; fi
  done
  return 1
}

run_deploy() {
  section "Deploying $DEPLOY_REF with $DEPLOY_WORKFLOW"
  local fence run_id
  fence=$(latest_deploy_run) || die "Couldn't list $DEPLOY_WORKFLOW runs on $REPO"
  gh workflow run "$DEPLOY_WORKFLOW" --repo "$REPO" --ref "$DEPLOY_REF" </dev/null \
    || die "Couldn't start $DEPLOY_WORKFLOW on $REPO"
  run_id=$(find_dispatched_run "$fence") \
    || die "Started $DEPLOY_WORKFLOW but couldn't find its run; check the Actions tab"
  info "Run: https://github.com/$REPO/actions/runs/$run_id"
  if ! gh run watch "$run_id" --repo "$REPO" --exit-status </dev/null; then
    die "Deploy run $run_id failed. Read it with: gh run view $run_id --repo $REPO --log-failed"
  fi
  DONE_STEPS+=("Deployed $DEPLOY_REF (run $run_id)")
}

# ── Summary ──────────────────────────────────────────────────────────────────
print_summary() {
  section "Done"
  if [[ $MODE == check ]]; then
    DONE_STEPS+=("Checked GitHub admin on $REPO and the token against account $ACCOUNT_ID; set nothing")
    NEXT_STEPS+=("Rerun without --check to set the secrets")
  elif (( ! ${DONE_STEPS[(I)Deployed*]} )); then
    NEXT_STEPS+=("Deploy: gh workflow run $DEPLOY_WORKFLOW --repo $REPO --ref $DEPLOY_REF")
  fi
  printf '%sWhat was done:%s\n' "$tty_bold" "$tty_reset"
  local step
  for step in $DONE_STEPS; do printf '  ✓ %s\n' "$step"; done
  if (( $#NEXT_STEPS )); then
    printf '\n%sNext:%s\n' "$tty_bold" "$tty_reset"
    for step in $NEXT_STEPS; do printf '  → %s\n' "$step"; done
  fi
  print
}

# ── Main ─────────────────────────────────────────────────────────────────────
main() {
  parse_args "$@"
  check_dependencies
  ensure_github_auth
  read_token
  discover_account
  verify_token
  if [[ $MODE == check ]]; then cleanup; print_summary; return 0; fi
  section "Writing GitHub Actions secrets on $REPO"
  print -rn -- "$CF_TOKEN" | set_secret $TOKEN_SECRET
  cleanup   # the token isn't needed past this point
  print -rn -- "$ACCOUNT_ID" | set_secret $ACCOUNT_SECRET
  if want_deploy; then run_deploy; fi
  print_summary
}

trap cleanup EXIT
trap 'err "Interrupted."; exit 130' INT
main "$@"
