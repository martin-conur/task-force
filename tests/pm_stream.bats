#!/usr/bin/env bats
# Stream PMs (#415): `task-pm --stream <name>` runs pm-<repo>-<stream>, a
# second independent PM on one repo, beside the default pm-<repo>.
#
# Asserts:
#   - the stream PM's role, tab, and the TASK_FORCE_PM_STREAM it exports
#   - two streams and the default live on one repo; the live guard per stream
#   - a bad stream name, and one that is another repo's PM address, refused
#   - a worker a stream PM dispatches reports to it, and recreate keeps that
#   - each stream's own queue and handoff note; the default's paths unchanged
#   - the start digest filtered to the stream's own work
#   - the snapshot's streams, the workers' pm_role and the portfolio digest

bats_load_library bats-support
bats_load_library bats-assert

load helpers/common

QUEUE_CMD="$REPO_ROOT_REAL/bin/task-monitor-queue"
SNAP="$REPO_ROOT_REAL/bin/task-monitor-snapshot"
TASK_PM="$REPO_ROOT_REAL/bin/task-pm"

setup() {
  setup_repo
  setup_kiro_agents
  seed_hook_carriers "$MAIN_REPO"
  setup_stubs
  setup_task_force_home
  cd "$MAIN_REPO"
  unset TASK_FORCE_ROLE TASK_FORCE_NO_PM_DIGEST ZELLIJ_TAB
  export AW_IMPL=claude-gh
  NAME=$(expected_radio_repo_name)
  PM="pm-$NAME"
  SESS="$TASK_FORCE_HOME/radio/sessions"
  mkdir -p "$SESS" "$WORKTREE_BASE"
  # A gh loadout, as the board digest tests use.
  mkdir -p "$MAIN_REPO/.claude"
  cat > "$MAIN_REPO/.claude/gh-workflow.md" <<'DOC'
- **Owner**: `acme`
- **Repo**: `widgets`
- **Project number**: `7`
- **Status when starting work**: `In Progress`
- **Status when in review**: `In Review`
- **Status when done**: `Done`
DOC
  # task-pm's own pane (42) is in tab 4; focus is elsewhere (#358).
  export ZELLIJ=fake ZELLIJ_SESSION_NAME=zs ZELLIJ_PANE_ID=42
  export STUB_ZELLIJ_PANES_JSON='[
    {"id": 42, "is_plugin": false, "is_focused": false, "tab_id": 4},
    {"id": 7,  "is_plugin": false, "is_focused": true,  "tab_id": 9}
  ]'
}

teardown() {
  rm -rf "${CLASH_REPO:-}"
  teardown_all
}

# ISO time <secs> seconds ago.
ago() { jq -rn --argjson s "$1" 'now - $s | floor | todate'; }

# live_pm <role> <tab_id>: a PM session a minute old, in tab <tab_id>.
live_pm() {
  printf 'ROLE=%s\nTAB=%s\nTAB_ID=%s\nZELLIJ_SESSION=zs\nREPO=%s\nREPO_NAME=%s\nSTATE=idle\nLAST_HEARTBEAT=%s\nAGENT=claude\nLOADOUT=claude-gh\n' \
    "$1" "$1" "$2" "$MAIN_REPO" "$NAME" "$(ago 60)" > "$SESS/$1.info"
  printf 'claude\n' > "$SESS/$1.agent"
}

# worker <slug> [PM_ROLE]: a live worktree and its sidecar, as task-work
# writes them; with a PM role, a stream PM's worker.
worker() {
  git -C "$MAIN_REPO" worktree add -q "$WORKTREE_BASE/$1" -b "task/$1"
  { printf 'BASE_BRANCH=main\nSLUG=%s\nGH_URL=https://github.com/acme/widgets/issues/%s\nAGENT=claude\n' "$1" "${1##*-}"
    if [[ -n "${2:-}" ]]; then printf 'PM_ROLE=%s\n' "$2"; fi; } > "$WORKTREE_BASE/.$1.info"
}

register() {
  "$RADIO" register --role "$1" --tab "$1" --repo "$MAIN_REPO" --agent claude --loadout claude-gh
}

# ----- task-pm --stream --------------------------------------------------------

@test "task-pm --stream launches pm-<repo>-<stream>, renames its tab and exports the stream (#415)" {
  run "$TASK_PM" --stream api
  assert_success
  assert_output --partial "Stream: api ($PM-api)"
  assert_stub_called zellij "action rename-tab-by-id 4 $PM-api"
  run cat "$STUB_CALLS_DIR/claude.env"
  assert_output --partial "TASK_FORCE_ROLE=$PM-api ZELLIJ_TAB=$PM-api"
  run cat "$STUB_CALLS_DIR/claude.stream-env"
  assert_output "TASK_FORCE_PM_STREAM=api"
}

@test "task-pm without --stream is the default PM, and drops an inherited stream (#415)" {
  TASK_FORCE_PM_STREAM=api run "$TASK_PM"
  assert_success
  assert_stub_called zellij "action rename-tab-by-id 4 $PM"
  run cat "$STUB_CALLS_DIR/claude.stream-env"
  assert_output "TASK_FORCE_PM_STREAM=<unset>"
}

@test "task-pm refuses a stream name that is not [a-z0-9], a hyphen included (#415)" {
  local bad
  for bad in Api -api api- a.b web-v2; do
    run "$TASK_PM" --stream "$bad"
    assert_failure
    assert_output --partial "stream name '$bad' must be [a-z0-9] only, with no '-'"
  done
  run "$TASK_PM" --stream
  assert_failure
  run stub_calls claude
  assert_output ""
}

@test "task-pm refuses a stream that would be another repo's PM address, naming the clash (#415)" {
  # A second clone beside this one, named <repo>-api: its PM is pm-<repo>-api.
  CLASH_REPO="$MAIN_REPO-api"
  git init -q "$CLASH_REPO"
  run "$TASK_PM" --stream api
  assert_failure
  assert_output --partial "would make this PM $PM-api, but repo "
  assert_output --partial "$(basename "$CLASH_REPO") sits beside this one, and its PM is $PM-api"
  rm -rf "$CLASH_REPO"
  # A radio session of that role registered from another repo.
  printf 'ROLE=%s\nREPO=/elsewhere/x\nREPO_NAME=%s-api\n' "$PM-api" "$NAME" > "$SESS/$PM-api.info"
  run "$TASK_PM" --stream api
  assert_failure
  assert_output --partial "$PM-api is already the PM of repo '$NAME-api'"
  rm -f "$SESS/$PM-api.info"
  # The board's cache for a repo of that name.
  mkdir -p "$TASK_FORCE_HOME/monitor/$NAME-api"
  run "$TASK_PM" --stream api
  assert_failure
  assert_output --partial "repo '$NAME-api' is on the board"
  run stub_calls claude
  assert_output ""
}

# The case the hyphen ban closes: repo api's stream web-v2 and repo api-web's
# stream v2 would both be pm-api-web-v2. web-v2 is refused above; here the
# other direction: the default PM of a repo named <repo>-<s> while repo <repo>
# has a stream <s>.
@test "a default PM whose role is another repo's stream PM is refused, --force overrides (#415)" {
  "$QUEUE_CMD" set 7 --stream web >/dev/null
  CLASH_REPO="$MAIN_REPO-web"
  git init -q "$CLASH_REPO"
  cd "$CLASH_REPO"
  run "$TASK_PM"
  assert_failure
  assert_output --partial "this repo's PM would be $PM-web, but repo '$NAME' has a stream 'web'"
  run stub_calls claude
  assert_output ""
  run "$TASK_PM" --force
  assert_success
  # And the stream side, once that repo exists beside this one: refused.
  cd "$MAIN_REPO"
  run "$TASK_PM" --stream web
  assert_failure
  assert_output --partial "sits beside this one, and its PM is $PM-web"
}

@test "two streams and the default PM are live on one repo at once (#415)" {
  live_pm "$PM" 3
  live_pm "$PM-a" 5
  run "$TASK_PM" --stream b
  assert_success
  # Neither live PM was retired: each keeps its own session.
  [[ -f "$SESS/$PM.info" && -f "$SESS/$PM-a.info" ]]
  run cat "$STUB_CALLS_DIR/claude.env"
  assert_output --partial "TASK_FORCE_ROLE=$PM-b"
}

@test "one live PM per stream: a second PM on a live stream is refused, --force goes through (#415)" {
  live_pm "$PM-a" 5
  run "$TASK_PM" --stream a
  assert_failure
  assert_output --partial "$PM-a is already live on claude — refusing to start a second PM for stream 'a' of this repo"
  assert_output --partial "task-pm --stream a --force"
  run "$TASK_PM" --stream a --force
  assert_success
  # Retired for a fresh start, as the default PM's is (#301).
  [[ ! -e "$SESS/$PM-a.info" ]]
}

# ----- routing -----------------------------------------------------------------

@test "a worker a stream PM dispatches reports to it, and its sidecar says so (#415)" {
  TASK_FORCE_ROLE="$PM-api" TASK_FORCE_PM_STREAM=api run "$TASK_WORK" --no-task fix-login
  assert_success
  assert_stub_called zellij "TASK_FORCE_PM_ROLE=$PM-api "
  run grep '^PM_ROLE=' "$WORKTREE_BASE/.fix-login.info"
  assert_output "PM_ROLE=$PM-api"
  # Its `--to pm` lands in the stream PM's inbox, not the default PM's.
  register "$PM" >/dev/null
  register "$PM-api" >/dev/null
  run env TASK_FORCE_ROLE="worker-$NAME-fix-login" TASK_FORCE_PM_ROLE="$PM-api" \
    "$RADIO" send --to pm --intent review-requested --pr 7 --body "PR up"
  assert_success
  assert_output --partial "--to pm → $PM-api"
  [[ -n "$(ls "$TASK_FORCE_HOME/radio/mailbox/$PM-api/inbox/")" ]]
  [[ -z "$(ls "$TASK_FORCE_HOME/radio/mailbox/$PM/inbox/" 2>/dev/null)" ]]
}

@test "a worker the default PM dispatches reports to pm-<repo>, with no PM_ROLE line (#415)" {
  TASK_FORCE_ROLE="$PM" run "$TASK_WORK" --no-task fix-login
  assert_success
  assert_stub_called zellij "TASK_FORCE_PM_ROLE=$PM "
  run grep -c '^PM_ROLE=' "$WORKTREE_BASE/.fix-login.info"
  assert_output 0
}

@test "a stream is trusted only from its own PM's role, so an --also repo reports to its own PM (#415)" {
  # A stream PM of another repo dispatching here (task-pm --also): this
  # repo's address is an alias of that PM, so the worker gets pm-<repo>.
  TASK_FORCE_ROLE=pm-otherrepo-api TASK_FORCE_PM_STREAM=api run "$TASK_WORK" --no-task fix-login
  assert_success
  assert_stub_called zellij "TASK_FORCE_PM_ROLE=$PM "
}

# A resumed worker has lost its launch env (TASK_FORCE_PM_ROLE). Its sidecar
# still names its PM.
@test "--to pm without the launch env: a stream PM's worker reaches it by its sidecar (#415)" {
  worker issue-6 "$PM-api"
  register "$PM" >/dev/null
  register "$PM-api" >/dev/null
  "$RADIO" register --role "worker-$NAME-issue-6" --tab issue-6 --repo "$WORKTREE_BASE/issue-6" \
    --agent claude >/dev/null 2>&1
  run env TASK_FORCE_ROLE="worker-$NAME-issue-6" "$RADIO" send --to pm --intent review-requested --pr 6 --body x
  assert_success
  assert_output --partial "--to pm → $PM-api (via sidecar PM_ROLE=$PM-api)"
  # The default PM's worker, beside it, still reaches the default PM.
  worker issue-5
  "$RADIO" register --role "worker-$NAME-issue-5" --tab issue-5 --repo "$WORKTREE_BASE/issue-5" \
    --agent claude >/dev/null 2>&1
  run env TASK_FORCE_ROLE="worker-$NAME-issue-5" "$RADIO" send --to pm --intent review-requested --pr 5 --body x
  assert_output --partial "--to pm → $PM ("
}

# The slug split (#165 RC-3) takes the longest registered pm-<name> that
# prefixes the sender's slug. pm-api-web, stream web of repo api, must never
# win for worker-api-web-fix, a default-PM worker of repo api.
@test "--to pm's slug-split fallback never picks a stream PM (#415)" {
  printf 'ROLE=pm-api\nREPO=/src/api\nREPO_NAME=api\nLAST_HEARTBEAT=%s\n' "$(ago 60)" > "$SESS/pm-api.info"
  printf 'ROLE=pm-api-web\nREPO=/src/api\nREPO_NAME=api\nLAST_HEARTBEAT=%s\n' "$(ago 60)" > "$SESS/pm-api-web.info"
  # No session for the sender, no env: only the slug split can answer.
  run env TASK_FORCE_ROLE=worker-api-web-fix "$RADIO" send --to pm --intent review-requested --pr 1 --body x
  assert_success
  assert_output --partial "--to pm → pm-api (via sender-role split (longest) → pm-api)"
  # A real repo named api-web, beside it, still wins its own workers.
  printf 'ROLE=pm-api-web\nREPO=/src/api-web\nREPO_NAME=api-web\nLAST_HEARTBEAT=%s\n' "$(ago 60)" > "$SESS/pm-api-web.info"
  run env TASK_FORCE_ROLE=worker-api-web-fix "$RADIO" send --to pm --intent review-requested --pr 1 --body x
  assert_output --partial "--to pm → pm-api-web (via sender-role split (longest) → pm-api-web)"
}

@test "task-recreate-worker restores the stream PM from the sidecar, never recomputing pm-<repo> (#415)" {
  worker issue-42 "$PM-api"
  seed_hook_carriers "$WORKTREE_BASE/issue-42"
  run "$TASK_RECREATE_WORKER" issue-42
  assert_success
  assert_output --partial "reports:   $PM-api"
  run grep -m1 -F "new-tab --name issue-42" "$STUB_CALLS_DIR/zellij.calls"
  assert_output --partial "TASK_FORCE_PM_ROLE=$PM-api"
  # The sidecar rewrite keeps it, for the next recovery.
  run grep '^PM_ROLE=' "$WORKTREE_BASE/.issue-42.info"
  assert_output "PM_ROLE=$PM-api"
}

@test "radio recovers a stream PM's role from its tab name, never the default PM's (#415)" {
  # Both roles have registered before: the corroboration the PM arm needs.
  printf 'claude-gh' > "$SESS/$PM-api.loadout"
  printf 'claude-gh' > "$SESS/$PM.loadout"
  run env -u TASK_FORCE_ROLE ZELLIJ_TAB="$PM-api" "$RADIO" check
  assert_success
  assert_output --partial "Recovered role=$PM-api"
}

# ----- queue and handoff per stream --------------------------------------------

@test "each stream has its own queue; the default PM's stays where it was (#415)" {
  "$QUEUE_CMD" set 1 2 >/dev/null
  TASK_FORCE_ROLE="$PM-api" TASK_FORCE_PM_STREAM=api run "$QUEUE_CMD" set 7 8
  assert_success
  assert_output "queue (stream api): 7 8"
  run "$QUEUE_CMD" add 9 --stream web
  assert_output "queue (stream web): 9"
  run cat "$TASK_FORCE_HOME/monitor/$NAME/queue"
  assert_output $'1\n2'
  run cat "$TASK_FORCE_HOME/monitor/$NAME/streams/api/queue"
  assert_output $'7\n8'
  run cat "$TASK_FORCE_HOME/monitor/$NAME/streams/web/queue"
  assert_output 9
  # A stream PM's task-work takes the dispatched ref off its own queue.
  TASK_FORCE_ROLE="$PM-api" TASK_FORCE_PM_STREAM=api run "$TASK_WORK" https://github.com/acme/widgets/issues/7
  run cat "$TASK_FORCE_HOME/monitor/$NAME/streams/api/queue"
  assert_output 8
  run cat "$TASK_FORCE_HOME/monitor/$NAME/queue"
  assert_output $'1\n2'
  run "$QUEUE_CMD" show --stream Bad
  assert_failure 2
}

@test "each stream has its own handoff note, written as its role (#415)" {
  echo "Default note." | "$QUEUE_CMD" handoff write >/dev/null
  TASK_FORCE_ROLE="$PM-api" TASK_FORCE_PM_STREAM=api run "$QUEUE_CMD" handoff write <<<"Api note."
  assert_success
  assert_output "handoff: 1 line(s) saved; the next stream 'api' PM start prints them"
  run "$QUEUE_CMD" handoff show --stream api
  assert_line "role: $PM-api"
  assert_line "Api note."
  run "$QUEUE_CMD" handoff show
  assert_line "role: $PM"
  assert_line "Default note."
}

# ----- the start digest and the board ------------------------------------------

@test "a stream PM's start digest shows only its own work, queue and note (#415)" {
  worker issue-5
  worker issue-6 "$PM-api"
  "$QUEUE_CMD" set 41 >/dev/null
  "$QUEUE_CMD" set 51 --stream api >/dev/null
  echo "Api note." | "$QUEUE_CMD" handoff write --stream api >/dev/null
  echo "Default note." | "$QUEUE_CMD" handoff write >/dev/null
  run register "$PM-api"
  assert_success
  assert_line --partial "[board] $NAME stream api ($PM-api):"
  assert_line "Other PMs on this repo, whose work is not listed here: $PM (1 in flight)."
  assert_line "In flight (1):"
  assert_line --regexp '^  .*issues/6 issue-6: '
  refute_line --regexp '^  .*issues/5 '
  assert_line "Next (this stream's queue):"
  assert_line --regexp '^  1\. 51 '
  refute_line --regexp '^  1\. 41 '
  assert_line "  Api note."
  refute_output --partial "Default note."
  # The default PM's digest is its own too, now that the repo has a stream.
  run register "$PM"
  assert_line "Other PMs on this repo, whose work is not listed here: $PM-api (1 in flight)."
  assert_line --regexp '^  .*issues/5 issue-5: '
  refute_line --regexp '^  .*issues/6 '
  assert_line --regexp '^  1\. 41 '
  assert_line "  Default note."
}

@test "a stream with an empty queue says the tracker backlog is shared (#415)" {
  run register "$PM-api"
  assert_success
  assert_line "Next: nothing in this stream's queue. The tracker backlog is shared by every PM on this repo."
}

@test "a repo with no streams prints the digest it always did (#415)" {
  worker issue-5
  "$QUEUE_CMD" set 41 >/dev/null
  run register "$PM"
  assert_line --partial "[board] $NAME:"
  assert_line "Next (PM queue):"
  refute_output --partial "Other PMs"
}

@test "the snapshot lists each stream with its session, queue and note; workers carry pm_role (#415)" {
  worker issue-5
  worker issue-6 "$PM-api"
  live_pm "$PM-api" 5
  "$QUEUE_CMD" set 51 --stream api >/dev/null
  "$QUEUE_CMD" set 61 --stream web >/dev/null
  mkdir -p "$TASK_FORCE_HOME/radio/mailbox/$PM-api/inbox"
  printf -- '---\nid: m1\nfrom: worker-%s-issue-6\nto: %s\nintent: review-requested\ncreated_at: 2026-10-20T10:00:00Z\n---\nbody\n' \
    "$NAME" "$PM-api" > "$TASK_FORCE_HOME/radio/mailbox/$PM-api/inbox/m1.md"
  # A repo named <repo>-x has its own PM; it is not this repo's stream x.
  printf 'ROLE=%s\nREPO=/elsewhere\nREPO_NAME=%s-x\nLAST_HEARTBEAT=%s\n' "$PM-x" "$NAME" "$(ago 60)" > "$SESS/$PM-x.info"
  run /bin/bash "$SNAP" --local --json
  assert_success
  local doc="$output"
  q() { jq -r ".repos[0] | $1" <<<"$doc"; }
  assert_equal "$(q '[.streams[].name] | join(" ")')" "api web"
  assert_equal "$(q '.streams[0].role')" "$PM-api"
  assert_equal "$(q '.streams[0].live')" true
  assert_equal "$(q '.streams[0].in_flight')" 1
  assert_equal "$(q '.streams[0].pm.unread')" 1
  assert_equal "$(q '[.streams[0].next.items[].ref] | join(" ")')" 51
  assert_equal "$(q '.streams[1].pm.state')" null
  assert_equal "$(q '[.in_flight[] | "\(.slug)=\(.pm_role)"] | join(" ")')" "issue-5=$PM issue-6=$PM-api"
  assert_equal "$(q '[.attention.signals[] | select(.kind == "stream-unread-inbox") | .text] | join(",")')" "✉ 1 unread (api)"
  # The default PM's own unread count is untouched by the stream's mail.
  assert_equal "$(q '.pm.unread')" 0
}

@test "a stream with nothing left is dropped from the board and the digests (#415)" {
  # Tried once: a stale session, an emptied queue, no note, no worker, no mail.
  printf 'ROLE=%s\nREPO=%s\nREPO_NAME=%s\nSTATE=idle\nLAST_HEARTBEAT=%s\n' \
    "$PM-old" "$MAIN_REPO" "$NAME" "$(ago 7200)" > "$SESS/$PM-old.info"
  "$QUEUE_CMD" set 1 --stream old >/dev/null
  "$QUEUE_CMD" clear --stream old >/dev/null
  run /bin/bash "$SNAP" --local --json
  assert_success
  assert_equal "$(jq -c '.repos[0].streams' <<<"$output")" "[]"
  run register "$PM"
  refute_output --partial "Other PMs"
  # Any one thing left keeps it: a queued item here.
  "$QUEUE_CMD" set 1 --stream old >/dev/null
  run /bin/bash "$SNAP" --local --json
  assert_equal "$(jq -r '[.repos[0].streams[].name] | join(" ")' <<<"$output")" old
}

@test "--pm-role is one repo's view, and refuses --all and --portfolio (#415)" {
  run /bin/bash "$SNAP" --local --all --pm-role "$PM"
  assert_failure 2
  run /bin/bash "$SNAP" --local --pm-role nope
  assert_failure 2
}

@test "the portfolio digest lists each stream PM as a unit of its own (#415)" {
  live_pm "$PM-api" 5
  "$QUEUE_CMD" set 51 52 --stream api >/dev/null
  run "$REPO_ROOT_REAL/bin/task-portfolio" add work "$MAIN_REPO"
  assert_success
  run /bin/bash "$SNAP" --portfolio work --local --brief
  assert_success
  assert_line "Stream api: $PM-api live · 0 in flight · 2 queued"
}
