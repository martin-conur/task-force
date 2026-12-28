#!/usr/bin/env bats
# bin/task-portfolio and lib/portfolio.sh (#411, epic #410 phase 1): named sets
# of repos, stored under $TASK_FORCE_HOME/portfolios, resolved at read time.
# Every test runs under /bin/bash, which is 3.2 on macOS: task-monitor-snapshot
# sources the resolver there.

bats_load_library bats-support
bats_load_library bats-assert

load helpers/common

TP="$REPO_ROOT_REAL/bin/task-portfolio"

setup() {
  setup_task_force_home
  # Physical, so paths compare with what the resolver prints (/private/var on
  # macOS).
  T=$(cd -P "$(mktemp -d)" && pwd -P)
  mkdir -p "$T/gits"
}

teardown() {
  rm -rf "$T"
  teardown_all
}

# mkrepo <dir>: a git repo with one commit.
mkrepo() {
  mkdir -p "$1"
  git -C "$1" init -q -b main
  git -C "$1" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
}

tp() { run /bin/bash "$TP" "$@"; }

# The resolver's repos for portfolio <name>, under bash 3.2 and set -euo pipefail.
repos_of() {
  run /bin/bash -c 'set -euo pipefail; source "$1"; aw_portfolio_repos "$2"' _ "$REPO_ROOT_REAL/lib/portfolio.sh" "$1"
}

@test "--help exits 0 and names the subcommands and the file" {
  tp --help
  assert_success
  assert_output --partial "task-portfolio add <name>"
  assert_output --partial "task-portfolio rm <name>"
  assert_output --partial "portfolios/<name>.toml"
}

@test "no subcommand or an unknown one exits 2 with the usage" {
  tp
  assert_equal "$status" 2
  tp frob
  assert_equal "$status" 2
  assert_output --partial "unknown subcommand: frob"
}

@test "add writes \$TASK_FORCE_HOME/portfolios/<name>.toml, and list counts it" {
  mkrepo "$T/gits/a"
  tp add work "$T/gits/a"
  assert_success
  assert_output "work: added $T/gits/a -> $T/gits/a"
  assert [ -f "$TASK_FORCE_HOME/portfolios/work.toml" ]
  run grep -c "\"$T/gits/a\"," "$TASK_FORCE_HOME/portfolios/work.toml"
  assert_output 1
  tp list
  assert_success
  assert_output --regexp '^work +1 repo, 1 entry$'
}

@test "list with no portfolios says how to make one" {
  tp list
  assert_success
  assert_output --partial "no portfolios"
}

@test "add makes a relative path absolute, drops a trailing slash, and skips an entry already there" {
  mkrepo "$T/gits/a"
  run /bin/bash -c 'cd "$1" && /bin/bash "$2" add work a/' _ "$T/gits" "$TP"
  assert_success
  tp add work "$T/gits/a"
  assert_success
  assert_output "work: already has $T/gits/a"
  repos_of work
  assert_output "$T/gits/a"
}

@test "add refuses a bad name and a missing entry" {
  tp add 'Work Stuff' "$T"
  assert_failure
  assert_output --partial "not a portfolio name"
  tp add work
  assert_failure
  assert_output --partial "at least one"
  assert [ ! -e "$TASK_FORCE_HOME/portfolios/work.toml" ]
}

@test "show lists each entry, its repos and their loadout, and flags missing and non-repo paths" {
  mkrepo "$T/gits/a"
  mkrepo "$T/gits/b"
  mkdir -p "$T/gits/a/.claude" "$T/plain"
  touch "$T/gits/a/.claude/local-workflow.md"
  tp add work "$T/gits/a" "$T/gits/b" "$T/gone" "$T/plain"
  assert_success
  assert_line "work: added $T/gone (missing for now)"
  assert_line "work: added $T/plain (not a git repo)"
  tp show work
  assert_success
  assert_line "    $T/gits/a  claude-local"
  assert_line "    $T/gits/b  not initialized"
  assert_line "    $T/gone  missing"
  assert_line "    $T/plain  not a git repo"
  repos_of work
  assert_output "$T/gits/a
$T/gits/b"
}

@test "show refuses a portfolio that does not exist" {
  tp show nope
  assert_failure
  assert_output --partial "no portfolio 'nope'"
}

@test "rm with entries removes them; with none removes the portfolio" {
  mkrepo "$T/gits/a"
  mkrepo "$T/gits/b"
  tp add work "$T/gits/a" "$T/gits/b"
  tp rm work "$T/gits/a"
  assert_success
  assert_output "work: removed $T/gits/a"
  repos_of work
  assert_output "$T/gits/b"
  tp rm work "$T/gits/zzz"
  assert_failure
  assert_output --partial "has no entry"
  tp rm work
  assert_success
  assert_output "removed portfolio work"
  assert [ ! -e "$TASK_FORCE_HOME/portfolios/work.toml" ]
  tp rm work
  assert_failure
}

@test "a glob resolves to the repos it matches, skipping plain directories and subdirectories silently" {
  mkrepo "$T/gits/a"
  mkrepo "$T/gits/b"
  mkdir -p "$T/gits/notes" "$T/gits/a/src"
  tp add personal "$T/gits/*" "$T/gits/a/*"
  assert_success
  repos_of personal
  assert_output "$T/gits/a
$T/gits/b"
  tp show personal
  refute_output --partial "notes"
  refute_output --partial "$T/gits/a/src"
  # A glob that matches no repo shows as missing.
  assert_line "    $T/gits/a/*  missing"
}

@test "a glob picks up a repo cloned after it was added" {
  mkrepo "$T/gits/a"
  tp add personal "$T/gits/*"
  mkrepo "$T/gits/c"
  repos_of personal
  assert_output "$T/gits/a
$T/gits/c"
}

@test "~ in an entry is the home directory" {
  mkrepo "$T/gits/a"
  run env HOME="$T" /bin/bash "$TP" add personal '~/gits/*'
  assert_success
  run grep -F '"~/gits/*",' "$TASK_FORCE_HOME/portfolios/personal.toml"
  assert_success
  run env HOME="$T" /bin/bash -c 'set -euo pipefail; source "$1"; aw_portfolio_repos personal' _ "$REPO_ROOT_REAL/lib/portfolio.sh"
  assert_output "$T/gits/a"
}

@test "a worktree path resolves to its repo's main checkout, and the repo is listed once" {
  mkrepo "$T/gits/a"
  git -C "$T/gits/a" worktree add -q "$T/gits/a-worktrees/x" -b task/x
  tp add work "$T/gits/a-worktrees/x" "$T/gits/a"
  assert_success
  assert_line "work: added $T/gits/a-worktrees/x -> $T/gits/a"
  repos_of work
  assert_output "$T/gits/a"
}

@test "a glob skips a linked worktree: its repo is listed once in show and add (#426)" {
  mkrepo "$T/gits/work/app"
  git -C "$T/gits/work/app" worktree add -q "$T/gits/work/app-skill" -b skill
  tp add work "$T/gits/work/*"
  assert_success
  assert_output "work: added $T/gits/work/* -> $T/gits/work/app"
  tp show work
  assert_success
  run grep -c "^    $T/gits/work/app  " <<<"$output"
  assert_output "1"
  repos_of work
  assert_output "$T/gits/work/app"
}

@test "a glob matching only a linked worktree resolves to nothing; its explicit path still names the repo (#426)" {
  mkrepo "$T/gits/a"
  git -C "$T/gits/a" worktree add -q "$T/gits/a-worktrees/x" -b task/x
  tp add wt "$T/gits/a-worktrees/*"
  assert_success
  assert_output "wt: added $T/gits/a-worktrees/* (missing for now)"
  repos_of wt
  assert_output ""
  tp add path "$T/gits/a-worktrees/x"
  assert_output "path: added $T/gits/a-worktrees/x -> $T/gits/a"
}

@test "a glob lists a repo once when two matches resolve to it (#426)" {
  mkrepo "$T/gits/a"
  ln -s "$T/gits/a" "$T/gits/a-link"
  tp add work "$T/gits/*"
  assert_success
  assert_output "work: added $T/gits/* -> $T/gits/a"
}

@test "a repo may be in two portfolios" {
  mkrepo "$T/gits/a"
  mkrepo "$T/gits/b"
  tp add work "$T/gits/a" "$T/gits/b"
  tp add all "$T/gits/*"
  repos_of work
  assert_output "$T/gits/a
$T/gits/b"
  repos_of all
  assert_output "$T/gits/a
$T/gits/b"
  tp rm work "$T/gits/b"
  repos_of all
  assert_output "$T/gits/a
$T/gits/b"
  tp list
  assert_line --regexp '^all +2 repos, 1 entry$'
  assert_line --regexp '^work +1 repo, 1 entry$'
}

@test "a hand-edited file: one-line array, literal strings, comments, escapes" {
  mkrepo "$T/gits/a b"
  mkrepo "$T/gits/c"
  mkdir -p "$TASK_FORCE_HOME/portfolios"
  cat > "$TASK_FORCE_HOME/portfolios/hand.toml" <<EOF
# mine
repos = ['$T/gits/a b', "$T/gits/c"]   # two
EOF
  repos_of hand
  assert_output "$T/gits/a b
$T/gits/c"
  # A path holding a quote survives a write and a read.
  mkrepo "$T/gits/q\"x"
  tp add hand "$T/gits/q\"x"
  assert_success
  repos_of hand
  assert_line "$T/gits/q\"x"
  assert_line "$T/gits/c"
}

@test "an unreadable file is an error naming the file and line" {
  mkdir -p "$TASK_FORCE_HOME/portfolios"
  printf 'repos = [\n  /no/quotes,\n]\n' > "$TASK_FORCE_HOME/portfolios/bad.toml"
  repos_of bad
  assert_failure
  assert_output --partial "bad.toml:2"
  tp list
  assert_output --regexp '^bad +unreadable'
}

# ----- [signals] thresholds (#412) ----------------------------------------------

thresholds_of() {
  run /bin/bash -c 'set -euo pipefail; source "$1"; aw_portfolio_thresholds "$2"' _ "$REPO_ROOT_REAL/lib/portfolio.sh" "$1"
}

@test "thresholds: the defaults with no [signals] table; a set key overrides only itself" {
  mkrepo "$T/gits/a"
  tp add work "$T/gits/a"
  thresholds_of work
  assert_success
  assert_output "$(printf 'review_days\t3\tdefault\nidle_hours\t24\tdefault\ndrought_days\t7\tdefault\nqueue_days\t7\tdefault')"
  printf '\n[signals]\n# fast-moving\nqueue_days = 2   # two days\n' >> "$TASK_FORCE_HOME/portfolios/work.toml"
  thresholds_of work
  assert_success
  assert_line --index 3 "$(printf 'queue_days\t2\tset')"
  assert_line --index 0 "$(printf 'review_days\t3\tdefault')"
  repos_of work
  assert_success
  assert_output "$T/gits/a"
}

@test "thresholds: an unknown key, a value that is not a whole number, a table before repos or another table are refused" {
  mkdir -p "$TASK_FORCE_HOME/portfolios"
  local f="$TASK_FORCE_HOME/portfolios/w.toml"
  printf 'repos = []\n[signals]\nsoon = 1\n' > "$f"
  thresholds_of w
  assert_failure
  assert_output --partial "unknown threshold soon"
  printf 'repos = []\n[signals]\nqueue_days = 1.5\n' > "$f"
  thresholds_of w
  assert_failure
  assert_output --partial "queue_days must be a whole number"
  printf '[signals]\nqueue_days = 1\nrepos = []\n' > "$f"
  repos_of w
  assert_failure
  assert_output --partial "[signals] goes after the repos array"
  printf 'repos = []\n[owner]\nname = "x"\n' > "$f"
  repos_of w
  assert_failure
  assert_output --partial "unknown table"
}

@test "add and rm keep a hand-written [signals] table; show prints the thresholds" {
  mkrepo "$T/gits/a"
  mkrepo "$T/gits/b"
  tp add work "$T/gits/a"
  printf '\n[signals]\nreview_days = 5  # slow reviews\n' >> "$TASK_FORCE_HOME/portfolios/work.toml"
  tp add work "$T/gits/b"
  assert_success
  tp rm work "$T/gits/a"
  assert_success
  run grep -c 'review_days = 5  # slow reviews' "$TASK_FORCE_HOME/portfolios/work.toml"
  assert_output 1
  repos_of work
  assert_output "$T/gits/b"
  tp show work
  assert_success
  assert_line "  signals: review_days=5 (set) idle_hours=24 drought_days=7 queue_days=7"
}
