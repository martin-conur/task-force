#!/usr/bin/env bats
# Director ↔ PM radio (#414, phase 4 of the director epic #410):
#   - discovery: lib/portfolio.sh finds the portfolios holding a repo, and
#     task-pm exports their directors as TASK_FORCE_DIRECTOR_ROLES, or unsets it;
#   - the PM's register names its directors only when that variable is set;
#   - the PM prompt's director section is conditional, the director prompt says
#     when to send and how to take an escalation;
#   - directive / status-request go down, status-report / escalation come up,
#     and `radio send --to director` fans out to every director.

bats_load_library bats-support
bats_load_library bats-assert

load helpers/common

TP="$REPO_ROOT_REAL/bin/task-portfolio"
LIB="$REPO_ROOT_REAL/lib/portfolio.sh"

setup() {
  setup_repo
  setup_stubs
  setup_task_force_home
  # Physical, so paths compare with what the resolver prints (/private/var on
  # macOS).
  T=$(cd -P "$(mktemp -d)" && pwd -P)
  PM_ROLE=$(expected_pm_role)
  export TASK_FORCE_NO_PM_DIGEST=1
  # task-pm runs in the fixture repo, outside zellij: no tab to rename.
  unset ZELLIJ ZELLIJ_PANE_ID
  cd "$MAIN_REPO"
}

teardown() {
  cd /
  rm -rf "$T"
  teardown_all
}

# mkrepo <dir>: a git repo with one commit.
mkrepo() {
  mkdir -p "$1"
  git -C "$1" init -q -b main
  git -C "$1" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
}

# The directors above <repo>..., under bash 3.2 and set -euo pipefail, as
# task-pm sources the library.
roles_of() {
  run /bin/bash -c 'set -euo pipefail; source "$1"; shift; aw_portfolio_director_roles "$@"' _ "$LIB" "$@"
}

# The one message in <role>'s inbox, whole.
inbox_msg() {
  local f
  f=$(find "$TASK_FORCE_HOME/radio/mailbox/$1/inbox" -name '*.md' | head -1)
  [[ -n "$f" ]] || fail "no message in $1's inbox"
  cat "$f"
}

inbox_count() {
  find "$TASK_FORCE_HOME/radio/mailbox/$1/inbox" -name '*.md' 2>/dev/null | wc -l | tr -d ' '
}

# ----- discovery --------------------------------------------------------------

@test "discovery: a repo in no portfolio has no director" {
  roles_of "$MAIN_REPO"
  assert_success
  assert_output ""
  # A portfolio that holds another repo only.
  mkrepo "$T/other"
  run "$TP" add work "$T/other"
  assert_success
  roles_of "$MAIN_REPO"
  assert_success
  assert_output ""
}

@test "discovery: a repo in one portfolio has its director" {
  run "$TP" add work "$MAIN_REPO"
  assert_success
  roles_of "$MAIN_REPO"
  assert_success
  assert_output "director-work"
}

@test "discovery: a repo in two portfolios has both directors, sorted, space-separated" {
  mkrepo "$T/gits/a"
  run "$TP" add work "$MAIN_REPO"
  assert_success
  # The second matches by glob, as a portfolio of a whole directory would.
  run "$TP" add personal "$T/gits/*"
  assert_success
  roles_of "$T/gits/a"
  assert_output "director-personal"
  run "$TP" add personal "$MAIN_REPO"
  assert_success
  roles_of "$MAIN_REPO"
  assert_success
  assert_output "director-personal director-work"
}

@test "discovery: a worktree or subdirectory path names its repo" {
  run "$TP" add work "$MAIN_REPO"
  assert_success
  git -C "$MAIN_REPO" worktree add -q "$T/wt" -b wt
  mkdir -p "$MAIN_REPO/sub"
  roles_of "$T/wt"
  assert_output "director-work"
  roles_of "$MAIN_REPO/sub"
  assert_output "director-work"
}

@test "discovery: several repos give the union of their portfolios, each once" {
  mkrepo "$T/other"
  run "$TP" add work "$MAIN_REPO" "$T/other"
  assert_success
  run "$TP" add personal "$T/other"
  assert_success
  roles_of "$MAIN_REPO" "$T/other" "$T/no-such-dir"
  assert_success
  assert_output "director-personal director-work"
}

@test "discovery: an unreadable portfolio is skipped with a warning, the rest still found" {
  run "$TP" add work "$MAIN_REPO"
  assert_success
  mkdir -p "$TASK_FORCE_HOME/portfolios"
  printf 'repos = [\n' > "$TASK_FORCE_HOME/portfolios/broken.toml"
  # A name no radio role could carry has no director.
  printf 'repos = ["%s"]\n' "$MAIN_REPO" > "$TASK_FORCE_HOME/portfolios/Bad_Name.toml"
  roles_of "$MAIN_REPO"
  assert_success
  assert_output --partial "skipping portfolio 'broken'"
  assert_line "director-work"
  refute_output --partial "Bad_Name"
}

# ----- task-pm injects the env -----------------------------------------------

@test "task-pm in no portfolio leaves TASK_FORCE_DIRECTOR_ROLES unset, an inherited value included" {
  TASK_FORCE_DIRECTOR_ROLES=director-stale AW_IMPL=claude-gh run "$TASK_PM"
  assert_success
  refute_output --partial "Directors:"
  run cat "$STUB_CALLS_DIR/claude.director-env"
  assert_output "TASK_FORCE_DIRECTOR_ROLES=<unset>"
}

@test "task-pm in one portfolio exports its director" {
  run "$TP" add work "$MAIN_REPO"
  assert_success
  AW_IMPL=claude-gh run "$TASK_PM"
  assert_success
  assert_output --partial "Directors: director-work"
  run cat "$STUB_CALLS_DIR/claude.director-env"
  assert_output "TASK_FORCE_DIRECTOR_ROLES=director-work"
}

@test "task-pm in two portfolios exports both directors" {
  run "$TP" add work "$MAIN_REPO"
  assert_success
  run "$TP" add personal "$MAIN_REPO"
  assert_success
  AW_IMPL=claude-gh run "$TASK_PM"
  assert_success
  run cat "$STUB_CALLS_DIR/claude.director-env"
  assert_output "TASK_FORCE_DIRECTOR_ROLES=director-personal director-work"
}

@test "task-pm --also adds the --also repo's directors" {
  mkrepo "$T/otherrepo"
  run "$TP" add side "$T/otherrepo"
  assert_success
  AW_IMPL=claude-gh run "$TASK_PM" --also "$T/otherrepo"
  assert_success
  run cat "$STUB_CALLS_DIR/claude.director-env"
  assert_output "TASK_FORCE_DIRECTOR_ROLES=director-side"
}

@test "task-pm --help says how the PM learns its directors" {
  run "$TASK_PM" --help
  assert_success
  assert_output --partial "TASK_FORCE_DIRECTOR_ROLES"
}

# ----- the PM's register and prompt ------------------------------------------

@test "a PM's register names its directors when the variable is set, on every register" {
  TASK_FORCE_DIRECTOR_ROLES="director-personal director-work" TASK_FORCE_ROLE="$PM_ROLE" \
    run "$RADIO" register --role "$PM_ROLE" --tab "$PM_ROLE" --repo "$MAIN_REPO" --agent claude
  assert_success
  assert_line --partial "[director] This repo is in a portfolio. Your director(s): director-personal director-work."
  assert_output --partial 'radio send --to director --intent escalation'
  # A /compact re-register starts the PM on a context that lost the line.
  TASK_FORCE_DIRECTOR_ROLES="director-work" TASK_FORCE_ROLE="$PM_ROLE" \
    run "$RADIO" register --role "$PM_ROLE" --tab "$PM_ROLE" --repo "$MAIN_REPO" --agent claude
  assert_success
  assert_output --partial "[director]"
}

@test "a PM's register says nothing about directors when the variable is unset or empty" {
  TASK_FORCE_ROLE="$PM_ROLE" run "$RADIO" register --role "$PM_ROLE" --tab "$PM_ROLE" --repo "$MAIN_REPO" --agent claude
  assert_success
  refute_output --partial "director"
  TASK_FORCE_DIRECTOR_ROLES="" TASK_FORCE_ROLE="$PM_ROLE" \
    run "$RADIO" register --role "$PM_ROLE" --tab "$PM_ROLE" --repo "$MAIN_REPO" --agent claude
  assert_success
  refute_output --partial "director"
}

@test "only a PM's register names directors, not a worker's" {
  local role
  role=$(expected_worker_role issue-1)
  TASK_FORCE_DIRECTOR_ROLES=director-work TASK_FORCE_ROLE="$role" \
    run "$RADIO" register --role "$role" --tab issue-1 --repo "$MAIN_REPO" --agent claude
  assert_success
  refute_output --partial "[director]"
}

@test "every PM prompt carries the director section, conditional on the [director] line" {
  local f
  for f in "$REPO_ROOT_REAL"/.claude/commands/pm.md "$REPO_ROOT_REAL"/claude-*/commands/pm.md; do
    grep -qxF '<!-- region:pm-director -->' "$f" || fail "$f has no pm-director region"
    grep -qF 'This applies only when your start printed a `[director]` line' "$f" || fail "$f: not conditional"
    grep -qF -- '--intent status-report' "$f" || fail "$f: no status-report"
    grep -qF -- 'radio send --to director --intent escalation' "$f" || fail "$f: no escalation"
  done
  for f in "$REPO_ROOT_REAL"/kiro-*/agents/pm.json; do
    jq -r .prompt "$f" | grep -qF 'This applies only when your start printed a `[director]` line' || fail "$f: not conditional"
  done
}

@test "every director prompt says when to send and how to take an escalation" {
  local f p
  for f in "$REPO_ROOT_REAL"/.claude/commands/director.md "$REPO_ROOT_REAL"/claude-*/commands/director.md \
           "$REPO_ROOT_REAL"/kiro-*/agents/director.json; do
    case "$f" in *.json) p=$(jq -r .prompt "$f") ;; *) p=$(cat "$f") ;; esac
    grep -qF -- '--intent directive' <<<"$p" || fail "$f: no directive"
    grep -qF '**`status-request`**' <<<"$p" || fail "$f: no status-request"
    grep -qF 'do not decide it on the user'"'"'s behalf' <<<"$p" || fail "$f: escalation not surfaced"
  done
}

# ----- the intents, both ways --------------------------------------------------

@test "director → PM: directive and status-request land in the PM's inbox, body from stdin" {
  TASK_FORCE_ROLE=director-work run "$RADIO" send --to "$PM_ROLE" --intent directive <<'BODY'
prioritize #12 over #9; `task-work` the former first
BODY
  assert_success
  run inbox_msg "$PM_ROLE"
  assert_line "from: director-work"
  assert_line "intent: directive"
  assert_line 'prioritize #12 over #9; `task-work` the former first'
  rm -f "$TASK_FORCE_HOME/radio/mailbox/$PM_ROLE/inbox/"*.md

  TASK_FORCE_ROLE=director-work run "$RADIO" send --to "$PM_ROLE" --intent status-request <<'BODY'
was #12 delivered?
BODY
  assert_success
  run inbox_msg "$PM_ROLE"
  assert_line "intent: status-request"
  assert_line "was #12 delivered?"
}

@test "PM → director: status-report to the asking director, escalation through --to director" {
  TASK_FORCE_ROLE="$PM_ROLE" run "$RADIO" send --to director-work --intent status-report <<'BODY'
#12 merged in PR #30
BODY
  assert_success
  run inbox_msg director-work
  assert_line "from: $PM_ROLE"
  assert_line "intent: status-report"
  assert_line "#12 merged in PR #30"
  rm -f "$TASK_FORCE_HOME/radio/mailbox/director-work/inbox/"*.md

  TASK_FORCE_DIRECTOR_ROLES=director-work TASK_FORCE_ROLE="$PM_ROLE" \
    run "$RADIO" send --to director --intent escalation --issue 12 <<'BODY'
blocked: #12 needs the API change in another repo first
BODY
  assert_success
  run inbox_msg director-work
  assert_line "from: $PM_ROLE"
  assert_line "to: director-work"
  assert_line "intent: escalation"
  assert_line "issue: 12"
  assert_line "blocked: #12 needs the API change in another repo first"
}

@test "an escalation fans out to two directors, one message and one outcome line each" {
  TASK_FORCE_DIRECTOR_ROLES="director-personal director-work" TASK_FORCE_ROLE="$PM_ROLE" \
    run "$RADIO" send --to director --intent escalation <<'BODY'
need a call: ship #12 before or after the freeze?
BODY
  assert_success
  assert_line "radio: --to director → director-personal director-work"
  assert_output --partial "no session for director-personal"
  assert_output --partial "no session for director-work"
  assert_equal "$(inbox_count director-personal)" 1
  assert_equal "$(inbox_count director-work)" 1
  run inbox_msg director-personal
  assert_line "intent: escalation"
  assert_line "need a call: ship #12 before or after the freeze?"
  run inbox_msg director-work
  assert_line "need a call: ship #12 before or after the freeze?"
  # Nothing queued into a literal `director` mailbox.
  assert [ ! -d "$TASK_FORCE_HOME/radio/mailbox/director" ]
}

@test "--to director with no director set refuses, queueing nothing" {
  TASK_FORCE_ROLE="$PM_ROLE" run "$RADIO" send --to director --intent escalation --body x
  assert_equal "$status" 2
  assert_output --partial "this role has no director"
  assert [ ! -d "$TASK_FORCE_HOME/radio/mailbox/director" ]
}

@test "--to director refuses a variable holding something other than director roles" {
  TASK_FORCE_DIRECTOR_ROLES="director-work pm-other" TASK_FORCE_ROLE="$PM_ROLE" \
    run "$RADIO" send --to director --intent escalation --body x
  assert_equal "$status" 2
  assert_output --partial "not a director-<portfolio> role"
  assert_equal "$(inbox_count director-work)" 0
}
