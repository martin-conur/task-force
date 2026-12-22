#!/usr/bin/env bats
# Tests for bin/task-director, the director role (#413, epic #410):
#   - refuses a missing or unknown portfolio before touching the tab;
#   - renames its own tab, by id, to director-<portfolio> and launches the
#     agent from the portfolio's workspace with TASK_FORCE_ROLE set;
#   - provisions the workspace: the prompt and the radio hooks refreshed every
#     launch, CLAUDE.md written once and never overwritten;
#   - one live director per portfolio: refuses, and --force takes over;
#   - a fresh director-<portfolio> register prints the portfolio digest and the
#     previous director's handoff note (task-monitor-queue handoff --portfolio);
#   - the snapshot lists directors, and a portfolio run carries its note.

bats_load_library bats-support
bats_load_library bats-assert

load helpers/common

TASK_DIRECTOR="$REPO_ROOT_REAL/bin/task-director"
TASK_PORTFOLIO="$REPO_ROOT_REAL/bin/task-portfolio"
QUEUE_CMD="$REPO_ROOT_REAL/bin/task-monitor-queue"
SNAPSHOT="$REPO_ROOT_REAL/bin/task-monitor-snapshot"

setup() {
  setup_repo
  setup_task_force_home
  setup_stubs
  unset TASK_FORCE_ROLE TASK_FORCE_NO_PM_DIGEST AW_IMPL
  "$TASK_PORTFOLIO" add work "$MAIN_REPO" >/dev/null
  WS="$TASK_FORCE_HOME/portfolios/work"
  SESS="$TASK_FORCE_HOME/radio/sessions"
  # Not inside a repo: a director has none.
  cd "$TASK_FORCE_HOME"
  export ZELLIJ=fake-session
  # Our pane, 42, sits in tab 4; the focused pane is in tab 9 (#358).
  export ZELLIJ_PANE_ID=42 ZELLIJ_SESSION_NAME=zs
  pane_in_tab 4
}

teardown() {
  teardown_all
}

pane_in_tab() {
  export STUB_ZELLIJ_PANES_JSON="[
    {\"id\": 42, \"is_plugin\": false, \"is_focused\": false, \"tab_id\": $1},
    {\"id\": 7, \"is_plugin\": false, \"is_focused\": true, \"tab_id\": 9}
  ]"
}

# ISO time <secs> seconds ago.
ago() { jq -rn --argjson s "$1" 'now - $s | floor | todate'; }

# director_session <agent> <heartbeat-secs-ago> <tab_id>
director_session() {
  mkdir -p "$SESS"
  printf 'ROLE=director-work\nTAB=director-work\nTAB_ID=%s\nZELLIJ_SESSION=zs\nSTATE=idle\nLAST_HEARTBEAT=%s\nAGENT=%s\nLOADOUT=director\n' \
    "$3" "$(ago "$2")" "$1" > "$SESS/director-work.info"
  printf '%s\n' "$1" > "$SESS/director-work.agent"
}

register_director() {
  "$RADIO" register --role director-work --tab director-work --agent claude --loadout director
}

# ----- arguments ---------------------------------------------------------------

@test "task-director refuses a missing, malformed or unknown portfolio before touching the tab (#413)" {
  run "$TASK_DIRECTOR" --agent claude
  assert_failure
  assert_output --partial "a portfolio name is required"
  run "$TASK_DIRECTOR" Work --agent claude
  assert_failure
  assert_output --partial "not a portfolio name"
  run "$TASK_DIRECTOR" nope --agent claude
  assert_failure
  assert_output --partial "no portfolio 'nope'"
  run "$TASK_DIRECTOR" work --agent claude --bogus
  assert_failure
  assert_output --partial "unknown argument"
  run stub_calls claude
  assert_output ""
  run stub_calls zellij
  refute_output --partial "rename-tab"
}

@test "task-director --help documents the launcher" {
  run "$TASK_DIRECTOR" --help
  assert_success
  assert_output --partial "Usage: task-director <portfolio>"
  assert_output --partial "--force"
  assert_output --partial "CLAUDE.md is written once"
}

# ----- the launch --------------------------------------------------------------

@test "task-director renames its own tab by id and launches claude as director-<portfolio> (#413)" {
  run "$TASK_DIRECTOR" work --agent claude
  assert_success
  assert_stub_called zellij "action rename-tab-by-id 4 director-work"
  run stub_calls zellij
  refute_output --partial "action rename-tab director"
  run cat "$STUB_CALLS_DIR/claude.env"
  assert_output "TASK_FORCE_ROLE=director-work ZELLIJ_TAB=director-work TASK_FORCE_PM_ROLE= TASK_FORCE_AUTO_SUBMIT=0"
  # No /director argument: CLAUDE.md imports the prompt already.
  run stub_calls claude
  assert_output "claude "
}

@test "task-director --auto-submit records the opt-in, and outside a findable tab it skips the rename (#413)" {
  run "$TASK_DIRECTOR" work --agent claude --auto-submit
  assert_success
  run cat "$STUB_CALLS_DIR/claude.env"
  assert_output --partial "TASK_FORCE_AUTO_SUBMIT=1"
  rm -f "$STUB_CALLS_DIR/zellij.calls"
  export ZELLIJ_PANE_ID=99
  run "$TASK_DIRECTOR" work --agent claude
  assert_success
  assert_output --partial "Not renaming this tab to director-work"
  run grep -c "tab-rename: task-director skipped role=director-work" "$TASK_FORCE_HOME/radio/log"
  assert_output 1
}

@test "task-director on kiro launches the director agent, its hooks written into the config (#413)" {
  run "$TASK_DIRECTOR" work --agent kiro
  assert_success
  run stub_calls kiro-cli
  assert_output --partial "chat --agent director --model"
  local cfg="$WS/.kiro/agents/director.json"
  run jq -r '.hooks.agentSpawn[0].command' "$cfg"
  assert_output 'radio register --role $TASK_FORCE_ROLE --tab $ZELLIJ_TAB --agent kiro --loadout director'
  run jq -r '.name, (.prompt | test("of one portfolio"))' "$cfg"
  assert_output $'director\ntrue'
  [[ ! -e "$WS/CLAUDE.md" ]]
}

# ----- the workspace -----------------------------------------------------------

@test "task-director provisions the workspace: prompt, hooks, and a CLAUDE.md that imports it (#413)" {
  run "$TASK_DIRECTOR" work --agent claude
  assert_success
  cmp "$WS/.claude/commands/director.md" "$REPO_ROOT_REAL/claude-gh/commands/director.md"
  run grep -x '@.claude/commands/director.md' "$WS/CLAUDE.md"
  assert_success
  # The register has no --repo: here it would expand to nothing and swallow
  # the next flag (#229).
  run jq -r '.hooks.SessionStart[0].hooks[0].command' "$WS/.claude/settings.json"
  assert_output 'radio register --role $TASK_FORCE_ROLE --tab $ZELLIJ_TAB --agent claude --loadout director'
  run jq -r '[.hooks.Stop[0].hooks[0].command, .hooks.UserPromptSubmit[0].hooks[0].command,
              .hooks.SessionEnd[0].hooks[0].command] | join(",")' "$WS/.claude/settings.json"
  assert_output "radio stop-hook,radio prompt-hook,radio unregister"
  run jq -r '.permissions.allow | index("Bash(task-monitor-snapshot *)") != null' "$WS/.claude/settings.json"
  assert_output true
  # Reads only: no radio send, and no repo's handoff note.
  run jq -r '.permissions.allow[]' "$WS/.claude/settings.json"
  refute_line "Bash(radio *)"
  refute_line "Bash(task-monitor-queue handoff *)"
  assert_line "Bash(radio read *)"
  assert_line "Bash(task-monitor-queue handoff * --portfolio *)"
}

@test "a settings.json task-director cannot parse is left untouched, and the launch stops (#413)" {
  mkdir -p "$WS/.claude"
  printf '{"permissions": {"allow": ["Read",]}}\n' > "$WS/.claude/settings.json"
  local before
  before=$(cat "$WS/.claude/settings.json")
  run "$TASK_DIRECTOR" work --agent claude
  assert_failure
  assert_output --partial "could not merge the radio hooks into $WS/.claude/settings.json"
  assert_output --partial "It is left as it was"
  assert_equal "$(cat "$WS/.claude/settings.json")" "$before"
  run ls "$WS/.claude"
  refute_output --partial ".tmp."
  # Stopped before the tab or the agent.
  run stub_calls claude
  assert_output ""
  run stub_calls zellij
  refute_output --partial "rename-tab"
}

@test "an empty settings.json is taken as {} and gets the hooks (#413)" {
  mkdir -p "$WS/.claude"
  : > "$WS/.claude/settings.json"
  run "$TASK_DIRECTOR" work --agent claude
  assert_success
  run jq -r '.hooks.SessionStart[0].hooks[0].command' "$WS/.claude/settings.json"
  assert_output --partial "radio register --role"
}

@test "the workspace CLAUDE.md is written once and not overwritten; the prompt and hooks are refreshed (#413)" {
  "$TASK_DIRECTOR" work --agent claude >/dev/null 2>&1
  printf '\nMy note: work means the day job.\n' >> "$WS/CLAUDE.md"
  local before
  before=$(cat "$WS/CLAUDE.md")
  echo "stale prompt" > "$WS/.claude/commands/director.md"
  # A hook of the user's own, beside radio's.
  jq '.hooks.Stop += [{hooks: [{type: "command", command: "./notify.sh"}]}]' \
    "$WS/.claude/settings.json" > "$WS/s.tmp" && mv "$WS/s.tmp" "$WS/.claude/settings.json"
  rm -f "$SESS/director-work.info"
  run "$TASK_DIRECTOR" work --agent claude
  assert_success
  assert_equal "$(cat "$WS/CLAUDE.md")" "$before"
  cmp "$WS/.claude/commands/director.md" "$REPO_ROOT_REAL/claude-gh/commands/director.md"
  run jq -r '[.hooks.Stop[].hooks[].command] | join(",")' "$WS/.claude/settings.json"
  assert_output "radio stop-hook,./notify.sh"
  run jq -r '.hooks.SessionStart | length' "$WS/.claude/settings.json"
  assert_output 1
}

# ----- one live director per portfolio -------------------------------------------

@test "task-director refuses while the portfolio's director is live in another tab (#413)" {
  director_session kiro 60 3
  pane_in_tab 5
  run "$TASK_DIRECTOR" work --agent claude
  assert_failure
  assert_output --partial "director-work is already live on kiro"
  assert_output --partial "refusing to start a second director for portfolio work"
  assert_output --partial "task-director work --force"
  run stub_calls claude
  assert_output ""
  run stub_calls zellij
  refute_output --partial "rename-tab"
  [[ -e "$SESS/director-work.info" ]]
}

@test "task-director --force takes over a live director and retires its session (#413)" {
  director_session kiro 60 3
  pane_in_tab 5
  run "$TASK_DIRECTOR" work --agent claude --force
  assert_success
  run stub_calls claude
  assert_output "claude "
  [[ ! -e "$SESS/director-work.info" ]]
}

@test "task-director accepts a director live only in this tab, or stale (#413)" {
  director_session kiro 60 3
  pane_in_tab 3
  run "$TASK_DIRECTOR" work --agent claude
  assert_success
  [[ ! -e "$SESS/director-work.info" ]]
  director_session claude 7200 3
  pane_in_tab 5
  run "$TASK_DIRECTOR" work --agent claude
  assert_success
}

# ----- the start: digest and handoff note -----------------------------------------

@test "a fresh director register prints the portfolio digest and the handoff note; a re-register does not (#413)" {
  run "$QUEUE_CMD" handoff write --portfolio work <<'NOTE'
Told the user the API repo is slipping: two PRs in review for a week.
NOTE
  assert_success
  assert_output "handoff: 1 line(s) saved; the next director start prints them"
  sed -i.bak "s/^written_at: .*/written_at: $(ago 7200)/" "$WS/handoff.md"
  rm -f "$STUB_CALLS_DIR/gh.calls"
  run register_director
  assert_success
  assert_line --regexp '^\[portfolio\] work: 1 repo, read from disk with no forge call'
  assert_line --regexp '^\[handoff\] Note from the previous director \(director-work.*\), written 2h ago \('
  assert_line "  Told the user the API repo is slipping: two PRs in review for a week."
  # The digest is --local: no forge call.
  run stub_calls gh
  assert_output ""
  run register_director
  assert_success
  refute_output --partial "[portfolio]"
  refute_output --partial "[handoff]"
}

@test "the portfolio digest is for directors only, and TASK_FORCE_NO_PM_DIGEST=1 turns it off (#413)" {
  TASK_FORCE_NO_PM_DIGEST=1 run register_director
  assert_success
  refute_output --partial "[portfolio]"
  run "$RADIO" register --role worker-work-x --tab x --agent claude
  assert_success
  refute_output --partial "[portfolio]"
}

@test "handoff --portfolio needs a known portfolio, no --repo, and show / clear work on it (#413)" {
  run "$QUEUE_CMD" handoff write --portfolio nope <<<"x"
  assert_failure
  assert_output --partial "no portfolio 'nope'"
  run "$QUEUE_CMD" handoff show --portfolio work --repo "$MAIN_REPO"
  assert_failure 2
  run "$QUEUE_CMD" show --portfolio work
  assert_failure 2
  assert_output --partial "--portfolio goes with handoff"
  echo "One line." | "$QUEUE_CMD" handoff write --portfolio work >/dev/null
  run "$QUEUE_CMD" handoff show --portfolio work
  assert_line "role: director-work"
  assert_line "One line."
  # The repo's own PM note is a different file.
  run "$QUEUE_CMD" handoff show --repo "$MAIN_REPO"
  assert_output "handoff: (none)"
  run "$QUEUE_CMD" handoff clear --portfolio work
  assert_output "handoff: (none)"
  [[ ! -e "$WS/handoff.md" ]]
}

# ----- the snapshot ----------------------------------------------------------------

@test "the snapshot lists directors, and a portfolio run carries its director's note (#413)" {
  director_session claude 60 6
  "$TASK_PORTFOLIO" add home "$MAIN_REPO" >/dev/null
  echo "Watching nothing." | "$QUEUE_CMD" handoff write --portfolio work >/dev/null
  run "$SNAPSHOT" --portfolio work --local
  assert_success
  run jq -r '.directors[0] | [.role, .portfolio, .state, .tab_id, .agent, .stale] | join(" ")' <<<"$output"
  assert_output "director-work work idle 6 claude false"
  run "$SNAPSHOT" --portfolio work --local
  run jq -r '.portfolio.handoff | [.role, .text] | join(": ")' <<<"$output"
  assert_output "director-work: Watching nothing."
  # Another portfolio's run lists only its own director: none here.
  run "$SNAPSHOT" --portfolio home --local
  run jq -r '.directors | length' <<<"$output"
  assert_output 0
  run "$SNAPSHOT" --repo "$MAIN_REPO" --local
  run jq -r '.directors | length' <<<"$output"
  assert_output 1
  # No heartbeat within the hour: stale, as `radio orphans` would judge it.
  director_session kiro 7200 6
  run "$SNAPSHOT" --portfolio work --local
  run jq -r '.directors[0].stale' <<<"$output"
  assert_output true
}

@test "a director note the digest cannot render is reported, not dropped (#413)" {
  local doc='{"generated_at":"2026-12-22T00:00:00Z","mode":"local","repos":[],
    "portfolio":{"name":"work","thresholds":{},"handoff":{"text":5}}}'
  run /bin/bash -c 'source "$1"; printf "%s\n" "$2" | tm_portfolio_digest' _ "$REPO_ROOT_REAL/lib/monitor-text.sh" "$doc"
  assert_success
  assert_line --partial "[portfolio] work:"
  assert_line "[handoff] The previous director left a note that could not be read: task-monitor-queue handoff show --portfolio work"
}
