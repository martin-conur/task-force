#!/usr/bin/env bats
# Same-named clones (#427): a repo's task-force identity is its main checkout's
# basename, so two clones in different parent folders are one `etl`: one
# pm-etl, one queue, one handoff note. The identity scheme stays; the clash is
# detected from the PM session file's REPO= and refused or reported.
#
# Asserts:
#   - task-pm refuses in the second clone while pm-<name>'s session names the
#     first, naming both paths; --force overrides; the first clone, a stale
#     path and a worktree of the same repo go through
#   - task-init warns once when another same-named checkout has radio state
#   - task-portfolio add / show and task-director warn about two members with
#     one name
#   - the portfolio digest attaches the PM, queue, handoff and workers only to
#     the clone the session names, and marks both `name clash`

bats_load_library bats-support
bats_load_library bats-assert

load helpers/common

TASK_PM="$REPO_ROOT_REAL/bin/task-pm"
TP="$REPO_ROOT_REAL/bin/task-portfolio"
QUEUE_CMD="$REPO_ROOT_REAL/bin/task-monitor-queue"
SNAP="$REPO_ROOT_REAL/bin/task-monitor-snapshot"
TASK_DIRECTOR="$REPO_ROOT_REAL/bin/task-director"

setup() {
  setup_task_force_home
  setup_stubs
  unset TASK_FORCE_ROLE TASK_FORCE_NO_PM_DIGEST ZELLIJ_TAB TASK_FORCE_PM_STREAM
  # Physical, so paths compare with what the resolvers print (/private/var).
  T=$(cd -P "$(mktemp -d)" && pwd -P)
  # LIVE has the install and the PM; IDLE is the unused clone beside it.
  LIVE="$T/var/work/etl"
  IDLE="$T/gits/work/etl"
  mkrepo "$LIVE"
  mkrepo "$IDLE"
  SESS="$TASK_FORCE_HOME/radio/sessions"
  mkdir -p "$SESS"
  export AW_IMPL=claude-gh
  export ZELLIJ=fake ZELLIJ_SESSION_NAME=zs ZELLIJ_PANE_ID=42
  export STUB_ZELLIJ_PANES_JSON='[{"id": 42, "is_plugin": false, "is_focused": true, "tab_id": 4}]'
}

teardown() {
  cd /
  rm -rf "$T"
  teardown_all
}

mkrepo() {
  mkdir -p "$1"
  git -C "$1" init -q -b main
  git -C "$1" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
}

# ISO time <secs> seconds ago.
ago() { jq -rn --argjson s "$1" 'now - $s | floor | todate'; }

# session <role> <repo-path> <age-secs> [state]: a radio session file.
session() {
  printf 'ROLE=%s\nTAB=%s\nTAB_ID=9\nZELLIJ_SESSION=zs\nREPO=%s\nREPO_NAME=etl\nSTATE=%s\nLAST_HEARTBEAT=%s\nAGENT=claude\nLOADOUT=claude-gh\n' \
    "$1" "$1" "$2" "${4:-idle}" "$(ago "$3")" > "$SESS/$1.info"
}

# ----- task-pm --------------------------------------------------------------

@test "task-pm refuses in the second clone while pm-<name>'s session names the first (#427)" {
  session pm-etl "$LIVE" 7200
  cd "$IDLE"
  run "$TASK_PM"
  assert_failure 1
  assert_output --partial "pm-etl belongs to another clone named 'etl'"
  assert_output --partial "$LIVE"
  assert_output --partial "$IDLE"
  assert_output --partial "Rename one of the two folders, or remove the stale clone"
  assert_output --partial "task-pm --force"
  # Refused before the tab or the agent were touched, and the session kept.
  run stub_calls claude
  refute_output --partial "/pm"
  run stub_calls zellij
  refute_output --partial "rename-tab"
  run grep "^REPO=" "$SESS/pm-etl.info"
  assert_output "REPO=$LIVE"
}

@test "task-pm --force takes the address over for the second clone (#427)" {
  session pm-etl "$LIVE" 7200
  cd "$IDLE"
  run "$TASK_PM" --force
  assert_success
  run stub_calls claude
  assert_output --partial "/pm"
}

@test "task-pm goes through in the clone its session names, from a worktree of it, and over a stale path (#427)" {
  session pm-etl "$LIVE" 7200
  cd "$LIVE"
  run "$TASK_PM"
  assert_success
  # A worktree of LIVE is LIVE.
  git -C "$LIVE" worktree add -q "$T/var/work/etl-worktrees/x" -b task/x
  session pm-etl "$T/var/work/etl-worktrees/x" 7200
  run "$TASK_PM"
  assert_success
  # A REPO= that no longer exists names no clone to clash with.
  session pm-etl "$T/gone/etl" 7200
  cd "$IDLE"
  run "$TASK_PM"
  assert_success
}

@test "task-pm --stream refuses in the second clone too (#427)" {
  printf 'ROLE=pm-etl-web\nREPO=%s\nREPO_NAME=etl\nSTATE=idle\nLAST_HEARTBEAT=%s\n' "$LIVE" "$(ago 7200)" > "$SESS/pm-etl-web.info"
  cd "$IDLE"
  run "$TASK_PM" --stream web
  assert_failure 1
  assert_output --partial "pm-etl-web belongs to another clone named 'etl'"
}

# ----- task-init ------------------------------------------------------------

@test "task-init warns once when another same-named checkout has radio state (#427)" {
  session pm-etl "$LIVE" 60
  git -C "$LIVE" worktree add -q "$T/var/work/etl-worktrees/a" -b task/a
  session worker-etl-a "$T/var/work/etl-worktrees/a" 60
  cd "$IDLE"
  run "$TASK_INIT_DISPATCHER" claude-notion
  assert_success
  assert_output --partial "Warning: another checkout named 'etl' already has task-force radio state:"
  assert_output --partial "$LIVE"
  assert_equal "$(grep -c "another checkout named" <<<"$output")" 1
  assert_equal "$(grep -c "^ *$LIVE\$" <<<"$output")" 1
  assert [ -f "$IDLE/.claude/notion-workflow.md" ]
}

@test "task-init says nothing in the clone the radio state belongs to (#427)" {
  session pm-etl "$LIVE" 60
  cd "$LIVE"
  run "$TASK_INIT_DISPATCHER" claude-notion
  assert_success
  refute_output --partial "another checkout named"
}

# ----- portfolios -----------------------------------------------------------

@test "task-portfolio add and show warn when two members share a repo name (#427)" {
  run /bin/bash "$TP" add work "$LIVE"
  assert_success
  refute_output --partial "Warning"
  run /bin/bash "$TP" add work "$IDLE"
  assert_success
  assert_output --partial "Warning: work holds more than one repo named 'etl':"
  assert_output --partial "           $LIVE"
  assert_output --partial "           $IDLE"
  run /bin/bash "$TP" show work
  assert_success
  assert_output --partial "Warning: work holds more than one repo named 'etl':"
  assert_output --partial "Rename one of the folders, or remove the stale clone"
}

@test "aw_portfolio_name_clashes lists each shared name with its paths, under bash 3.2 (#427)" {
  mkrepo "$T/gits/work/api"
  /bin/bash "$TP" add work "$T/gits/work/*" "$LIVE" >/dev/null 2>&1
  run /bin/bash -c 'set -euo pipefail; source "$1"; aw_portfolio_name_clashes work' _ "$REPO_ROOT_REAL/lib/portfolio.sh"
  assert_success
  assert_output "$(printf 'etl\t%s\t%s' "$IDLE" "$LIVE")"
}

@test "task-director warns about members that share a name, and a PM registered from another clone (#427)" {
  /bin/bash "$TP" add work "$LIVE" "$IDLE" >/dev/null 2>&1
  /bin/bash "$TP" add solo "$IDLE" >/dev/null 2>&1
  session pm-etl "$LIVE" 7200
  cd "$TASK_FORCE_HOME"
  run "$TASK_DIRECTOR" work --agent claude
  assert_success
  assert_output --partial "Warning: portfolio work holds more than one repo named 'etl' ($LIVE, $IDLE)"
  run "$TASK_DIRECTOR" solo --agent claude
  assert_success
  assert_output --partial "Warning: pm-etl, the PM of $IDLE in portfolio solo, is registered from another"
  assert_output --partial "clone, $LIVE"
}

# ----- the portfolio digest -------------------------------------------------

# Both clones in portfolio `work`; LIVE has a PM, a queue, a note and an
# awaiting worker with a worktree.
seed_live() {
  /bin/bash "$TP" add work "$LIVE" "$IDLE" >/dev/null 2>&1
  session pm-etl "$LIVE" 60
  (cd "$LIVE" && "$QUEUE_CMD" set 11 12 >/dev/null)
  printf -- '---\nwritten_at: %s\nrole: pm-etl\nagent: claude\n---\nCarry on with 11.\n' "$(ago 600)" \
    > "$TASK_FORCE_HOME/monitor/etl/handoff.md"
  git -C "$LIVE" worktree add -q "$T/var/work/etl-worktrees/w" -b task/w
  printf 'BASE_BRANCH=main\nSLUG=w\nGH_URL=https://github.com/acme/etl/issues/11\nAGENT=claude\n' \
    > "$T/var/work/etl-worktrees/.w.info"
  session worker-etl-w "$T/var/work/etl-worktrees/w" 60 awaiting
}

@test "the snapshot attaches pm-<name>'s state only to the clone its session names (#427)" {
  seed_live
  run /bin/bash "$SNAP" --portfolio work --local --json
  assert_success
  local doc="$output"
  live() { jq -c --arg r "$LIVE" ".repos[] | select(.root == \$r) | $1" <<<"$doc"; }
  idle() { jq -c --arg r "$IDLE" ".repos[] | select(.root == \$r) | $1" <<<"$doc"; }
  assert_equal "$(jq '.repos | length' <<<"$doc")" 2
  # The owner keeps everything.
  assert_equal "$(live '.pm.state')" '"idle"'
  assert_equal "$(live '.next.source')" '"queue"'
  assert_equal "$(live '.handoff.text')" '"Carry on with 11."'
  assert_equal "$(live '[.in_flight[].slug]')" '["w"]'
  assert_equal "$(live '[.attention.signals[].kind]')" '["worker-awaiting"]'
  assert_equal "$(live '.name_clash')" "$(jq -cn --arg a "$LIVE" --arg b "$IDLE" '{paths: [$a, $b], path: $a, owner: $a, is_owner: true}')"
  assert_equal "$(idle '.name_clash.is_owner')" false
  # The other clone: none of it.
  assert_equal "$(idle '.pm.state')" 'null'
  assert_equal "$(idle '.next.source')" '"none"'
  assert_equal "$(idle '.handoff')" 'null'
  assert_equal "$(idle '.in_flight')" '[]'
  assert_equal "$(idle '.attention.signals')" '[]'
  assert_equal "$(idle '.delivery.pm_live')" 'false'
  assert_equal "$(idle '.name_clash.owner')" "\"$LIVE\""
  # Both carry the signal.
  assert_equal "$(live '[.delivery.signals[] | select(.kind == "name-clash")] | length')" 1
  assert_equal "$(idle '[.delivery.signals[] | select(.kind == "name-clash")] | length')" 1
}

@test "the portfolio digest shows the clash and keeps the note and queue on the owner (#427)" {
  seed_live
  run /bin/bash "$SNAP" --portfolio work --local --brief
  assert_success
  assert_line --partial "⚠ name clash: $LIVE, $IDLE (pm-etl, its queue and note are this one's)"
  assert_line --partial "⚠ name clash: $LIVE, $IDLE (pm-etl, its queue and note are $LIVE's)"
  assert_line "PM: none of its own: pm-etl is $LIVE's"
  assert_line "== etl (claude-gh) at $LIVE =="
  assert_line "== etl (not initialized) at $IDLE =="
  # One handoff note, under the owner: its hint names the owner's path only.
  assert_equal "$(grep -c "Carry on with 11." <<<"$output")" 1
  refute_output --partial "handoff show --repo $IDLE"
}

@test "with no PM session naming either clone, neither shows the name's queue or note (#427)" {
  /bin/bash "$TP" add work "$LIVE" "$IDLE" >/dev/null 2>&1
  (cd "$LIVE" && "$QUEUE_CMD" set 11 >/dev/null)
  run /bin/bash "$SNAP" --portfolio work --local --json
  assert_success
  assert_equal "$(jq -c '[.repos[] | .next.source] | unique' <<<"$output")" '["none"]'
  assert_equal "$(jq -c '[.repos[] | .name_clash.owner] | unique' <<<"$output")" '[null]'
  run /bin/bash "$SNAP" --portfolio work --local --brief
  assert_line --partial "(no PM session names any of them: pm-etl, its queue and note are shown on none)"
  assert_line "PM: none: no pm-etl session names a clone of this name"
}

@test "a portfolio without a shared name carries no name_clash (#427)" {
  /bin/bash "$TP" add work "$LIVE" >/dev/null 2>&1
  session pm-etl "$LIVE" 60
  run /bin/bash "$SNAP" --portfolio work --local --json
  assert_success
  assert_equal "$(jq -c '.repos[0] | has("name_clash")' <<<"$output")" false
  assert_equal "$(jq -c '[.repos[0].delivery.signals[] | select(.kind == "name-clash")]' <<<"$output")" '[]'
}

@test "a portfolio entry through a symlink still finds its owner: the digest goes by is_owner (#427)" {
  ln -s "$T/var" "$T/link"
  /bin/bash "$TP" add work "$T/link/work/etl" "$IDLE" >/dev/null 2>&1
  session pm-etl "$T/link/work/etl" 60
  (cd "$LIVE" && "$QUEUE_CMD" set 11 >/dev/null)
  run /bin/bash "$SNAP" --portfolio work --local --json
  assert_success
  assert_equal "$(jq -c --arg p "$LIVE" '[.repos[] | select(.name_clash.path == $p) | .name_clash.is_owner, .next.source]' <<<"$output")" '[true,"queue"]'
  run /bin/bash "$SNAP" --portfolio work --local --brief
  assert_success
  assert_line "== etl (claude-gh) at $LIVE =="
  assert_line --partial "its queue and note are this one's)"
  assert_equal "$(grep -c "^PM: none" <<<"$output")" 1
  assert_line "PM: none of its own: pm-etl is $LIVE's"
}

@test "--all: a clone named through a symlink is told apart by path and is_owner, not root (#427)" {
  ln -s "$T/var" "$T/link"
  session pm-etl "$T/link/work/etl" 60
  run /bin/bash "$SNAP" --repo "$IDLE" --all --local --json
  assert_success
  # The owner's root is spelled through the link; its path is the real one.
  assert_equal "$(jq -c '[.repos[] | select(.name_clash.is_owner) | .root, .name_clash.path]' <<<"$output")" \
    "$(jq -cn --arg r "$T/link/work/etl" --arg p "$LIVE" '[$r, $p]')"
  assert_equal "$(jq -c --arg p "$IDLE" '[.repos[] | select(.root == $p) | .name_clash.is_owner, .pm.state]' <<<"$output")" '[false,null]'
}

@test "--all: one checkout named twice, through a symlink and directly, is no clash with itself (#427)" {
  ln -s "$T/var" "$T/link"
  session pm-etl "$LIVE" 60
  run /bin/bash "$SNAP" --repo "$T/link/work/etl" --all --local --json
  assert_success
  assert_equal "$(jq -c '[.repos[] | has("name_clash")] | unique' <<<"$output")" '[false]'
}
