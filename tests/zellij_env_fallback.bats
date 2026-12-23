#!/usr/bin/env bats
# $ZELLIJ unset, $ZELLIJ_SESSION_NAME set (#419). zellij exports ZELLIJ,
# ZELLIJ_SESSION_NAME and ZELLIJ_PANE_ID together, but a Claude Code session
# restarted inside its tab came back with only the last two, and every check
# keyed on $ZELLIJ alone then treated it as outside zellij: radio's wake was
# skipped (`wake failed (sender is not in a zellij session)`) and an idle
# recipient never woke. aw_in_zellij now also counts a ZELLIJ_SESSION_NAME that
# `zellij list-sessions` reports as live.
#
# Three cases per caller, against the stubbed zellij:
#   live   ZELLIJ unset, ZELLIJ_SESSION_NAME listed      -> acts as inside zellij
#   dead   ZELLIJ unset, ZELLIJ_SESSION_NAME EXITED/absent -> unchanged: outside
#   unset  both unset                                     -> unchanged: outside

bats_load_library bats-support
bats_load_library bats-assert

load helpers/common

LIVE='live-server [Created 1h ago] (current)'
DEAD='live-server [Created 1h ago] (EXITED - attach to resurrect)'
OTHER='other-server [Created 2h ago]'

setup() {
  setup_task_force_home
  setup_stubs
}

teardown() {
  teardown_all
}

# The three sender environments. `live` lists the session, `dead` lists it as
# EXITED, `absent` lists only another one, `unset` has neither variable.
_zellij_env() {
  unset ZELLIJ ZELLIJ_SESSION_NAME STUB_ZELLIJ_SESSIONS
  case "$1" in
    live)   export ZELLIJ_SESSION_NAME=live-server STUB_ZELLIJ_SESSIONS="$LIVE" ;;
    dead)   export ZELLIJ_SESSION_NAME=live-server STUB_ZELLIJ_SESSIONS="$DEAD" ;;
    absent) export ZELLIJ_SESSION_NAME=live-server STUB_ZELLIJ_SESSIONS="$OTHER" ;;
    unset)  ;;
  esac
}

# ----- radio send -----------------------------------------------------------

# pm registers from inside zellij (tab 7, pane 700, session live-server); the
# sender then runs in the environment under test.
_radio_setup() {
  export TASK_FORCE_ROLE=test-runner
  unset ZELLIJ_TAB
  seed_zellij_tabs pm worker-foo
  ZELLIJ=fake ZELLIJ_SESSION_NAME=live-server "$RADIO" register --role pm --tab pm --agent claude
  : > "$STUB_CALLS_DIR/zellij.calls"
}

@test "radio send: ZELLIJ unset, ZELLIJ_SESSION_NAME live -> wakes and delivers (#419)" {
  _radio_setup
  _zellij_env live
  TASK_FORCE_ROLE=worker-foo run "$RADIO" send --to pm --intent changes-requested --body "x"
  assert_success
  assert_output --partial "radio: delivered — woke pm (tab_id=7)"
  assert_stub_called zellij "action write-chars --pane-id 700 radio check"
  # The fallback is logged, once for the whole run.
  run grep -c 'zellij-env: ZELLIJ unset, using ZELLIJ_SESSION_NAME=live-server' "$TASK_FORCE_HOME/radio/log"
  assert_output 1
  run grep -c '^zellij list-sessions' "$STUB_CALLS_DIR/zellij.calls"
  assert_output 1
  # The per-run cache file goes with the run.
  run bash -c "ls -A '$TASK_FORCE_HOME/radio' | grep -c '^\.zellij-env\.'"
  assert_output 0
}

@test "radio send: ZELLIJ unset, ZELLIJ_SESSION_NAME dead or absent -> queued, no wake (#419)" {
  _radio_setup
  local env
  for env in dead absent; do
    _zellij_env "$env"
    : > "$STUB_CALLS_DIR/zellij.calls"
    TASK_FORCE_ROLE=worker-foo run "$RADIO" send --to pm --intent changes-requested --body "$env"
    assert_success
    assert_output --partial "radio: queued — pm is idle but wake failed (sender is not in a zellij session)"
    run stub_calls zellij
    refute_output --partial "write-chars"
  done
  run grep -c 'zellij-env:' "$TASK_FORCE_HOME/radio/log"
  assert_output 0
  run grep -c 'ZELLIJ_SESSION_NAME=live-server is not a live session — skipping zellij wake' "$TASK_FORCE_HOME/radio/log"
  assert_output 2
}

@test "radio send: ZELLIJ and ZELLIJ_SESSION_NAME both unset -> queued, no zellij call (#419)" {
  _radio_setup
  _zellij_env unset
  TASK_FORCE_ROLE=worker-foo run "$RADIO" send --to pm --intent changes-requested --body "x"
  assert_success
  assert_output --partial "radio: queued — pm is idle but wake failed (sender is not in a zellij session)"
  run stub_calls zellij
  assert_output ""
}

@test "radio send: a set ZELLIJ still decides alone, with no list-sessions (#419)" {
  _radio_setup
  _zellij_env unset
  TASK_FORCE_ROLE=worker-foo ZELLIJ=fake ZELLIJ_SESSION_NAME=live-server \
    run "$RADIO" send --to pm --intent changes-requested --body "x"
  assert_success
  assert_output --partial "radio: delivered — woke pm (tab_id=7)"
  run grep -c 'list-sessions' "$STUB_CALLS_DIR/zellij.calls"
  assert_output 0
  run grep -c 'zellij-env:' "$TASK_FORCE_HOME/radio/log"
  assert_output 0
}

# ----- task-done's tab close ----------------------------------------------

_task_done_setup() {
  SLUG=my-feature
  setup_repo
  setup_worktree "$SLUG"
  cd "$WORKTREE_BASE/$SLUG"
  ROLE=$(expected_worker_role "$SLUG")
  export TASK_FORCE_ROLE="$ROLE"
  cp "$RADIO" "$STUB_BIN/radio"
  chmod +x "$STUB_BIN/radio"
  printf 'TAB_ID=7\n' >> "$WORKTREE_BASE/.$SLUG.info"
  export STUB_ZELLIJ_TABS_JSON="[{\"name\": \"$SLUG\", \"tab_id\": 7}]"
}

@test "task-done: ZELLIJ unset, ZELLIJ_SESSION_NAME live -> closes its tab by id (#419)" {
  _task_done_setup
  _zellij_env live
  run env AW_IMPL=claude-gh "$TASK_DONE" --remove-worktree --force
  assert_success
  assert_stub_called zellij "action close-tab-by-id 7"
  run grep -c 'zellij-env: ZELLIJ unset, using ZELLIJ_SESSION_NAME=live-server' "$TASK_FORCE_HOME/radio/log"
  assert_success
}

# The close is skipped, and the skip line says why, exactly as before #419.
_task_done_skips_close() {
  _task_done_setup
  _zellij_env "$1"
  run env AW_IMPL=claude-gh "$TASK_DONE" --remove-worktree --force
  assert_success
  assert_output --partial "Skipping zellij close-tab"
  assert_output --partial "task-done is not running inside zellij"
  run stub_calls zellij
  refute_output --partial "close-tab"
}

@test "task-done: ZELLIJ unset, ZELLIJ_SESSION_NAME dead -> skips the close (#419)" {
  _task_done_skips_close dead
}

@test "task-done: ZELLIJ unset, ZELLIJ_SESSION_NAME absent -> skips the close (#419)" {
  _task_done_skips_close absent
}

@test "task-done: ZELLIJ and ZELLIJ_SESSION_NAME both unset -> skips the close (#419)" {
  _task_done_skips_close unset
}

# ----- task-pm's tab rename -----------------------------------------------

# Pane 42 sits in tab 4, as in tests/task_pm.bats.
_task_pm_setup() {
  setup_repo
  cd "$MAIN_REPO"
  export ZELLIJ_PANE_ID=42
  export STUB_ZELLIJ_PANES_JSON='[{"id": 42, "is_plugin": false, "is_focused": true, "tab_id": 4}]'
  PM_REPO_NAME=$(printf '%s' "$REPO_NAME" | tr '[:upper:]' '[:lower:]' | tr ' ' '-' | sed 's/[^a-z0-9-]//g')
}

@test "task-pm: ZELLIJ unset, ZELLIJ_SESSION_NAME live -> renames its own tab (#419)" {
  _task_pm_setup
  _zellij_env live
  AW_IMPL=claude-gh run "$TASK_PM"
  assert_success
  assert_stub_called zellij "action rename-tab-by-id 4 pm-${PM_REPO_NAME}"
  run grep -c 'zellij-env: ZELLIJ unset, using ZELLIJ_SESSION_NAME=live-server' "$TASK_FORCE_HOME/radio/log"
  assert_output 1
}

@test "task-pm: ZELLIJ unset with a dead/absent session, or both unset -> no rename (#419)" {
  _task_pm_setup
  local env
  for env in dead absent unset; do
    _zellij_env "$env"
    : > "$STUB_CALLS_DIR/zellij.calls"
    AW_IMPL=claude-gh run "$TASK_PM"
    assert_success
    run stub_calls zellij
    refute_output --partial "rename-tab"
    run stub_calls claude
    assert_output --partial "/pm"
  done
}

# ----- the helper itself ----------------------------------------------------

@test "aw_in_zellij: one list-sessions per run however often it is asked (#419)" {
  _zellij_env live
  run bash -c 'source "$1"; aw_in_zellij && aw_in_zellij && aw_zellij_reachable && echo yes' \
    _ "$REPO_ROOT_REAL/lib/zellij-tab.sh"
  assert_output yes
  run grep -c '^zellij list-sessions' "$STUB_CALLS_DIR/zellij.calls"
  assert_output 1
}
