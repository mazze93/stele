#!/usr/bin/env zsh
# =============================================================================
# provision-cloudflare-secrets.zsh — mint a Cloudflare Pages deploy token for
#   any GitHub repository, put it in Actions secrets, optionally run a deploy
# =============================================================================
# Reusable across projects: the target repository and Pages project come from
# --repo/--project, or are asked for, suggesting this clone's GitHub remote.
#
# Default flow (mint):
#   1. Asks for the target, signs in to GitHub with gh if needed, and checks
#      admin on the repository.
#   2. Takes a Cloudflare *bootstrap* token (hidden prompt, or Proton Pass).
#      Create it once in the Cloudflare dashboard: My Profile → API Tokens →
#      Create Token → template "Create Additional Tokens". It can only manage
#      tokens; it never leaves this machine and is never stored by this script.
#   3. Creates, or if it already exists updates and rolls, one deploy token
#      named for the repository and project, allowed only "Pages Write" on one
#      Cloudflare account, with an expiry.
#   4. Waits until the new token is active and can read the Pages project.
#   5. Sets CLOUDFLARE_API_TOKEN and CLOUDFLARE_ACCOUNT_ID (names overridable)
#      on the repository, and offers to run a deploy workflow you pick.
#
# Deterministic: the token's name, permission, account and expiry day come
#   only from the flags; the permission group is looked up by exact name.
# Idempotent: there is only ever one deploy token per name. A rerun updates
#   that token to the same policy and rolls its value instead of adding a
#   second token, then rewrites the secrets. --check changes nothing.
# Secrets never reach argv, an environment variable, a file or the output.
#   Tokens live in shell variables. curl gets the Authorization header as a
#   config line on stdin; JSON replies reach jq through pipes (zsh here-strings
#   would use a temp file); gh secret set gets the value on stdin.
#
# Usage:    zsh scripts/provision-cloudflare-secrets.zsh [options]   (--help)
# Requires: zsh 5.8+, gh, curl, jq, git; pass-cli only with --pass-vault/--pass-item
# Platform: macOS ARM (M-series) + Linux
# =============================================================================

emulate -R zsh
setopt err_exit no_unset pipe_fail
unsetopt xtrace verbose   # tracing would echo tokens
IFS=$'\n\t'
zmodload zsh/datetime     # EPOCHSECONDS, same on macOS and Linux

# ── Constants ────────────────────────────────────────────────────────────────
readonly CF_API='https://api.cloudflare.com/client/v4'
readonly PAGES_PERMISSION='Pages Write'
readonly TOKEN_PATTERN='^[A-Za-z0-9_-]{20,}$'
readonly ACCOUNT_PATTERN='^[0-9a-f]{32}$'
readonly ACTIVE_TRIES=10   # a new token can take a few seconds to go live

# ── Settings (flags override) ────────────────────────────────────────────────
typeset -g REPO='' PROJECT='' ACCOUNT_ID='' TOKEN_NAME=''
typeset -g TOKEN_SECRET='CLOUDFLARE_API_TOKEN' ACCOUNT_SECRET='CLOUDFLARE_ACCOUNT_ID'
typeset -g DEPLOY_WORKFLOW='' DEPLOY_REF=''
typeset -g PASS_VAULT='' PASS_ITEM='' PASS_FIELD='password'
typeset -g MODE='set' SOURCE='mint' DEPLOY='ask' EXPIRES_DAYS=365
typeset -g CF_AUTH='' CF_TOKEN='' TOKEN_ID='' PERM_ID=''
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
# Nothing is written to disk; the only things to clear are the token variables.
clear_auth()  { CF_AUTH=''; }
clear_token() { CF_TOKEN=''; }
cleanup()     { clear_auth; clear_token; }

usage() {
  cat <<'EOF'
Usage: zsh scripts/provision-cloudflare-secrets.zsh [options]

  --repo OWNER/NAME     repository that receives the secrets  [asked; suggests this clone]
  --project NAME        Cloudflare Pages project              [asked; suggests repo name]
  --account-id ID       Cloudflare account id (asked for if left out)
  --token-name NAME     deploy token name  [github-actions:<repo>:pages:<project>]
  --expires-days N      deploy token lifetime in days, 0 for none [365]
  --existing-token      skip minting; paste an existing Pages deploy token
  --pass-vault VAULT    read the pasted token from Proton Pass (with --pass-item):
                        the bootstrap token, or the deploy token with --existing-token
  --pass-item TITLE     Proton Pass item title
  --pass-field FIELD    Proton Pass field                         [password]
  --token-secret NAME   GitHub secret for the token           [CLOUDFLARE_API_TOKEN]
  --account-secret NAME GitHub secret for the account id      [CLOUDFLARE_ACCOUNT_ID]
  --workflow FILE       deploy workflow to run after          [asked; blank skips]
  --ref BRANCH          branch to deploy                      [repo default branch]
  --check               verify everything; create, roll and set nothing
  --deploy              after setting the secrets, run the workflow and watch it
  --no-deploy           set the secrets and stop, without asking
  -h, --help            show this help
EOF
}

# ── Arguments ────────────────────────────────────────────────────────────────
parse_args() {
  while (( $# )); do
    case $1 in
      --repo)           REPO=${2:?--repo needs OWNER/NAME}; shift 2 ;;
      --project)        PROJECT=${2:?--project needs a name}; shift 2 ;;
      --account-id)     ACCOUNT_ID=${2:?--account-id needs an id}; shift 2 ;;
      --token-name)     TOKEN_NAME=${2:?--token-name needs a name}; shift 2 ;;
      --expires-days)   EXPIRES_DAYS=${2:?--expires-days needs a number}; shift 2 ;;
      --existing-token) SOURCE='existing'; shift ;;
      --token-secret)   TOKEN_SECRET=${2:?--token-secret needs a name}; shift 2 ;;
      --account-secret) ACCOUNT_SECRET=${2:?--account-secret needs a name}; shift 2 ;;
      --workflow)       DEPLOY_WORKFLOW=${2:?--workflow needs a file name}; shift 2 ;;
      --ref)            DEPLOY_REF=${2:?--ref needs a branch}; shift 2 ;;
      --pass-vault)     PASS_VAULT=${2:?--pass-vault needs a vault}; shift 2 ;;
      --pass-item)      PASS_ITEM=${2:?--pass-item needs a title}; shift 2 ;;
      --pass-field)     PASS_FIELD=${2:?--pass-field needs a field}; shift 2 ;;
      --check)          MODE='check'; shift ;;
      --deploy)         DEPLOY='yes'; shift ;;
      --no-deploy)      DEPLOY='no'; shift ;;
      -h|--help)        usage; exit 0 ;;
      *)                die "Unknown option: $1 (see --help)" ;;
    esac
  done
  validate_args
}

validate_args() {
  local name
  for name in $TOKEN_SECRET $ACCOUNT_SECRET; do
    if [[ ! $name =~ '^[A-Z_][A-Z0-9_]*$' ]]; then die "Secret names must be UPPER_SNAKE_CASE: $name"; fi
  done
  if [[ $TOKEN_SECRET == "$ACCOUNT_SECRET" ]]; then die "The two secret names must differ"; fi
  if [[ -n $ACCOUNT_ID && ! $ACCOUNT_ID =~ $ACCOUNT_PATTERN ]]; then
    die "--account-id must be 32 lowercase hex characters"
  fi
  if [[ ! $EXPIRES_DAYS =~ '^[0-9]+$' ]] || (( EXPIRES_DAYS > 3650 )); then
    die "--expires-days must be a whole number from 0 to 3650"
  fi
  if [[ -n $PASS_VAULT && -z $PASS_ITEM ]] || [[ -z $PASS_VAULT && -n $PASS_ITEM ]]; then
    die "--pass-vault and --pass-item go together"
  fi
  if [[ $MODE == check && $DEPLOY == yes ]]; then
    die "--check sets nothing, so it can't be combined with --deploy"
  fi
}

# ── Target ───────────────────────────────────────────────────────────────────
# OWNER/NAME of this clone's GitHub origin, or '' outside a GitHub clone.
remote_repo_guess() {
  local url
  url=$(git config --get remote.origin.url 2>/dev/null) || return 0
  if [[ $url =~ 'github\.com[:/]([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)$' ]]; then
    print -r -- ${match[1]%.git}
  fi
}

# ask_into VAR LABEL SUGGESTION — keeps a value already set by a flag.
ask_into() {
  local var=$1 label=$2 suggestion=$3 answer=''
  if [[ -n ${(P)var} ]]; then return 0; fi
  if [[ ! -t 0 ]]; then die "Pass --${label:l:gs/ /-/} (no terminal to ask in)"; fi
  read -r "answer?$label${suggestion:+ [$suggestion]}: "
  typeset -g "$var=${${answer:-$suggestion}//[[:space:]]/}"
}

resolve_target() {
  section "Target"
  local guess
  guess=$(remote_repo_guess)
  ask_into REPO 'Repo' "$guess"
  if [[ ! $REPO =~ '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' ]]; then
    die "The repository must look like OWNER/NAME"
  fi
  guess=${${REPO#*/}:l}
  ask_into PROJECT 'Project' "${guess//[^a-z0-9-]/-}"
  if [[ ! $PROJECT =~ '^[a-z0-9-]+$' ]]; then
    die "The Pages project must be lowercase letters, digits and -"
  fi
  : ${TOKEN_NAME:=github-actions:$REPO:pages:$PROJECT}
  info "Repository $REPO, Pages project '$PROJECT', token '$TOKEN_NAME'"
}

# ── Pre-flight ───────────────────────────────────────────────────────────────
check_dependencies() {
  section "Checking tools"
  autoload -Uz is-at-least
  if ! is-at-least 5.8; then die "zsh 5.8 or newer is required (this is $ZSH_VERSION)"; fi
  local -a need=(gh curl jq git) missing=()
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
  local login admin branch
  login=$(gh api user --jq .login </dev/null) \
    || die "gh is signed in but can't reach the GitHub API"
  info "Signed in to GitHub as $login"
  # Tab-separated: IFS is newline and tab only, so a space wouldn't split.
  IFS=$'\t' read -r admin branch < <(gh api "repos/$REPO" --jq '"\(.permissions.admin)\t\(.default_branch)"' </dev/null) \
    || die "Can't read $REPO; check the name and your access"
  : ${DEPLOY_REF:=$branch}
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

# ── Cloudflare plumbing ──────────────────────────────────────────────────────
# cf_call TOKEN_VAR METHOD API_PATH [JSON_BODY] — prints Cloudflare's reply.
# TOKEN_VAR names the variable holding the token, so the value is expanded
# only inside the builtin print and reaches curl on stdin, never in argv.
# Bodies carry names, ids and policies only, never a secret.
cf_call() {
  local var=$1 method=$2 api_path=$3 body=${4-}
  local -a args=(--silent --show-error --max-time 20 --retry 2 --config -
                 --request "$method")
  if [[ -n $body ]]; then
    args+=(--header 'Content-Type: application/json' --data-raw "$body")
  fi
  print -r -- "header = \"Authorization: Bearer ${(P)var}\"" \
    | curl $args "${CF_API}${api_path}"
}

# jget JSON [jq args...] — jq over a pipe, so secrets in JSON never touch a
# temp file.
jget() { print -r -- "$1" | jq "${@:2}"; }

# Prints a Cloudflare reply's error codes and messages only.
cf_errors() {
  jget "$1" -r '[.errors[]? | "\(.code) \(.message)"] | join("; ") | if . == "" then "no detail" else . end'
}

# cf_ok JSON — succeeds when Cloudflare reports success.
cf_ok() { jget "$1" -e '.success == true' >/dev/null; }

# read_secret_into VAR LABEL — hidden prompt, or Proton Pass with --pass-*.
read_secret_into() {
  local var=$1 label=$2 value=''
  if [[ -n $PASS_VAULT ]]; then
    info "Reading the $label from Proton Pass: $PASS_VAULT / $PASS_ITEM / $PASS_FIELD"
    value=$(pass-cli item view --vault-name "$PASS_VAULT" \
      --item-title "$PASS_ITEM" --field "$PASS_FIELD" 2>/dev/null) \
      || die "pass-cli couldn't read that field (is pass-cli signed in?)"
  else
    if [[ ! -t 0 ]]; then die "Run this in a terminal so the $label can be typed hidden"; fi
    read -rs "value?Paste the $label (input hidden): "
    print -u2 ''
  fi
  value=${value//[[:space:]]/}
  if [[ ! $value =~ $TOKEN_PATTERN ]]; then
    die "That doesn't look like a Cloudflare API token (letters, digits, - and _ only)"
  fi
  typeset -g "$var=$value"
  value=''
  info "${(C)label} read (${#${(P)var}} characters; value not shown)"
}

# token_status TOKEN_VAR — prints the token's status from Cloudflare, or "".
# User tokens verify on the user route, account-owned ones on the account route.
token_status() {
  local var=$1 endpoint body
  for endpoint in '/user/tokens/verify' "/accounts/${ACCOUNT_ID:-none}/tokens/verify"; do
    body=$(cf_call $var GET "$endpoint") || continue
    if cf_ok "$body"; then
      jget "$body" -r '.result.status // ""'
      return 0
    fi
  done
  print -r -- ''
}

# ── Cloudflare: bootstrap and account ────────────────────────────────────────
read_bootstrap_token() {
  section "Cloudflare bootstrap token"
  info "Needs one token that can create tokens. If you don't have one: Cloudflare dashboard"
  info "→ My Profile → API Tokens → Create Token → template \"Create Additional Tokens\"."
  read_secret_into CF_AUTH 'bootstrap token'
  local state
  state=$(token_status CF_AUTH)
  if [[ $state != active ]]; then
    die "The bootstrap token isn't active (status: ${state:-unknown})"
  fi
  info "Bootstrap token is active"
}

resolve_account_id() {
  section "Cloudflare account"
  if [[ -z $ACCOUNT_ID ]]; then
    if [[ ! -t 0 ]]; then die "Pass --account-id (no terminal to ask in)"; fi
    info "It's in the dashboard URL (dash.cloudflare.com/<account id>/...) and on the account overview."
    read -r 'ACCOUNT_ID?Cloudflare account id: '
    ACCOUNT_ID=${ACCOUNT_ID//[[:space:]]/}
  fi
  if [[ ! $ACCOUNT_ID =~ $ACCOUNT_PATTERN ]]; then
    die "The account id must be 32 lowercase hex characters"
  fi
  info "Using account $ACCOUNT_ID"
}

find_pages_permission() {
  local body ids
  body=$(cf_call CF_AUTH GET '/user/tokens/permission_groups?name=Pages%20Write') \
    || die "Couldn't reach the Cloudflare API"
  if ! cf_ok "$body"; then
    die "Cloudflare refused the permission list ($(cf_errors "$body")). The bootstrap token needs API Tokens Write."
  fi
  ids=$(jget "$body" -r --arg n "$PAGES_PERMISSION" '[.result[] | select(.name == $n) | .id] | sort | join(" ")')
  if [[ ! $ids =~ '^[0-9a-f]{32}$' ]]; then
    die "Expected exactly one '$PAGES_PERMISSION' permission group, found: ${ids:-none}"
  fi
  PERM_ID=$ids
  info "Permission group '$PAGES_PERMISSION': $PERM_ID"
}

# Sets TOKEN_ID to the one existing deploy token named TOKEN_NAME, or ''.
find_deploy_token() {
  local body ids
  body=$(cf_call CF_AUTH GET '/user/tokens?per_page=50') || die "Couldn't reach the Cloudflare API"
  if ! cf_ok "$body"; then die "Cloudflare refused the token list ($(cf_errors "$body"))"; fi
  if (( $(jget "$body" -r '.result_info.total_pages // 1') > 1 )); then
    die "More than 50 user tokens; this script reads one page. Delete unused tokens, then rerun."
  fi
  ids=$(jget "$body" -r --arg n "$TOKEN_NAME" '[.result[] | select(.name == $n) | .id] | sort | join(" ")')
  local -a found=(${(s: :)ids})
  case $#found in
    0) TOKEN_ID=''; info "No token named '$TOKEN_NAME' yet; one will be created" ;;
    1) TOKEN_ID=$found[1]; info "Token '$TOKEN_NAME' exists ($TOKEN_ID); it will be updated and rolled" ;;
    *) die "Several tokens are named '$TOKEN_NAME' ($ids). Delete the extras in the dashboard, then rerun." ;;
  esac
}

# ── Cloudflare: mint ─────────────────────────────────────────────────────────
# token_body [STATUS] — the policy comes only from the flags; the expiry is
# rounded down to a UTC day so reruns on one day send the same body.
token_body() {
  local expires=null
  if (( EXPIRES_DAYS > 0 )); then
    expires=$(jq -n --argjson t $(( EPOCHSECONDS + EXPIRES_DAYS * 86400 )) \
      '(($t / 86400 | floor) * 86400) | todate')
  fi
  jq -cn --arg name "$TOKEN_NAME" --arg perm "$PERM_ID" --arg acct "$ACCOUNT_ID" \
    --arg status "${1-}" --argjson expires "$expires" '
    {name: $name,
     policies: [{effect: "allow", permission_groups: [{id: $perm}],
                 resources: {("com.cloudflare.api.account." + $acct): "*"}}]}
    + (if $expires == null then {} else {expires_on: $expires} end)
    + (if $status == "" then {} else {status: $status} end)'
}

create_deploy_token() {
  local body
  body=$(cf_call CF_AUTH POST '/user/tokens' "$(token_body)") || die "Couldn't reach the Cloudflare API"
  if ! cf_ok "$body"; then die "Cloudflare refused to create the token ($(cf_errors "$body"))"; fi
  TOKEN_ID=$(jget "$body" -r '.result.id')
  CF_TOKEN=$(jget "$body" -r '.result.value')
  body=''
  info "Created token '$TOKEN_NAME' ($TOKEN_ID)"
  DONE_STEPS+=("Created Cloudflare token '$TOKEN_NAME'")
}

update_and_roll_deploy_token() {
  local body
  body=$(cf_call CF_AUTH PUT "/user/tokens/$TOKEN_ID" "$(token_body active)") \
    || die "Couldn't reach the Cloudflare API"
  if ! cf_ok "$body"; then die "Cloudflare refused to update the token ($(cf_errors "$body"))"; fi
  info "Updated token '$TOKEN_NAME' to the expected policy"
  body=$(cf_call CF_AUTH PUT "/user/tokens/$TOKEN_ID/value" '{}') || die "Couldn't reach the Cloudflare API"
  if ! cf_ok "$body"; then die "Cloudflare refused to roll the token ($(cf_errors "$body"))"; fi
  CF_TOKEN=$(jget "$body" -r '.result')
  body=''
  info "Rolled token '$TOKEN_NAME'; its previous value no longer works"
  DONE_STEPS+=("Updated and rolled Cloudflare token '$TOKEN_NAME'")
}

wait_until_active() {
  local attempt state=''
  for attempt in {1..$ACTIVE_TRIES}; do
    state=$(token_status CF_TOKEN)
    if [[ $state == active ]]; then info "Deploy token is active"; return 0; fi
    sleep 2
  done
  die "The new deploy token didn't become active (status: ${state:-unknown})"
}

check_project_access() {
  local body
  body=$(cf_call CF_TOKEN GET "/accounts/$ACCOUNT_ID/pages/projects/$PROJECT") \
    || die "Couldn't reach the Cloudflare API"
  if ! cf_ok "$body"; then
    die "The deploy token can't read Pages project '$PROJECT' on account $ACCOUNT_ID ($(cf_errors "$body")). Check the account id."
  fi
  info "Deploy token can read Pages project '$PROJECT'"
}

mint_deploy_token() {
  read_bootstrap_token
  resolve_account_id
  section "Deploy token '$TOKEN_NAME'"
  find_pages_permission
  find_deploy_token
  if [[ $MODE == check ]]; then clear_auth; return 0; fi
  if [[ -z $TOKEN_ID ]]; then create_deploy_token; else update_and_roll_deploy_token; fi
  clear_auth   # the bootstrap token isn't needed past this point
  if [[ ! $CF_TOKEN =~ $TOKEN_PATTERN ]]; then die "Cloudflare returned no usable token value"; fi
  wait_until_active
  check_project_access
}

# ── Cloudflare: existing token (--existing-token) ────────────────────────────
use_existing_token() {
  section "Cloudflare deploy token"
  info "The token needs Account → Cloudflare Pages → Edit on the account that owns '$PROJECT'"
  read_secret_into CF_TOKEN 'deploy token'
  resolve_account_id
  local state
  state=$(token_status CF_TOKEN)
  if [[ $state != active ]]; then die "The token isn't active (status: ${state:-unknown})"; fi
  info "Token is active"
  check_project_access
}

# ── Deploy ───────────────────────────────────────────────────────────────────
# Picks the workflow to run after the secrets are set, from the repository's list.
choose_workflow() {
  if [[ -n $DEPLOY_WORKFLOW ]]; then return 0; fi
  if [[ ! -t 0 ]]; then
    if [[ $DEPLOY == yes ]]; then die "--deploy needs --workflow (no terminal to ask in)"; fi
    return 0
  fi
  local -a files
  files=(${(f)"$(gh api "repos/$REPO/actions/workflows" --jq '.workflows[].path | sub(".*/"; "")' </dev/null | LC_ALL=C sort)"})
  if (( ! $#files )); then info "$REPO has no workflows to run"; return 0; fi
  info "Workflows in $REPO: ${(j:, :)files}"
  read -r "DEPLOY_WORKFLOW?Workflow to run once the secrets are set (blank to skip): "
  DEPLOY_WORKFLOW=${DEPLOY_WORKFLOW//[[:space:]]/}
  if [[ -n $DEPLOY_WORKFLOW && ${files[(Ie)$DEPLOY_WORKFLOW]} -eq 0 ]]; then
    die "$DEPLOY_WORKFLOW isn't one of $REPO's workflows"
  fi
}

want_deploy() {
  if [[ $DEPLOY == no || -z $DEPLOY_WORKFLOW ]]; then return 1; fi
  if [[ $DEPLOY == yes ]]; then return 0; fi
  local reply=''
  read -r "reply?Run $DEPLOY_WORKFLOW on $DEPLOY_REF now (it may deploy to production)? [y/N]: "
  [[ ${reply:l} == y || ${reply:l} == yes ]]
}

# Newest run id of the deploy workflow on the ref, or 0. Used as a fence so the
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
    DONE_STEPS+=("Checked GitHub admin on $REPO and Cloudflare access; changed nothing")
    NEXT_STEPS+=("Rerun without --check to create or roll the token and set the secrets")
  elif (( ! ${DONE_STEPS[(I)Deployed*]} )); then
    NEXT_STEPS+=("Deploy: gh workflow run ${DEPLOY_WORKFLOW:-<workflow>} --repo $REPO --ref $DEPLOY_REF")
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
  resolve_target
  ensure_github_auth
  # Ask every question up front, so the rest runs without waiting on you.
  if [[ $MODE != check && $DEPLOY != no ]]; then choose_workflow; fi
  if [[ $SOURCE == mint ]]; then mint_deploy_token; else use_existing_token; fi
  if [[ $MODE == check ]]; then cleanup; print_summary; return 0; fi
  section "Writing GitHub Actions secrets on $REPO"
  print -rn -- "$CF_TOKEN" | set_secret $TOKEN_SECRET
  clear_token   # the deploy token isn't needed past this point
  print -rn -- "$ACCOUNT_ID" | set_secret $ACCOUNT_SECRET
  if want_deploy; then run_deploy; fi
  print_summary
}

trap cleanup EXIT
trap 'err "Interrupted."; exit 130' INT
main "$@"
