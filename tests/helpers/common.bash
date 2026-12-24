#!/usr/bin/env bash
# Shared setup/teardown helpers for all test suites.
# Source this from the setup() / teardown() functions in each .bats file.
# shellcheck disable=SC2034  # path vars are used by the .bats files that load this helper

REPO_ROOT_REAL="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# Radio-home isolation guard (#203). Every suite loads this helper, so this is
# the chokepoint that catches a file (or a bats invocation that never picked up
# tests/setup_suite.bash) about to drive the developer's live ~/.task-force.
# shellcheck source=tests/helpers/radio_home.bash
source "$REPO_ROOT_REAL/tests/helpers/radio_home.bash"
# bats sources every file once with BATS_TEST_NAME=source to gather test names,
# and that pass runs *before* setup_suite — so an unset $TASK_FORCE_HOME proves
# nothing there. A home that is set but points at the real one is wrong on any
# pass.
if [[ -n "${TASK_FORCE_HOME:-}" || "${BATS_TEST_NAME:-}" != source ]]; then
  require_isolated_task_force_home || exit 1
fi

# PATH isolation guard (#223). Same chokepoint, same reason: a file that reaches
# $PATH's task-board instead of the sibling copy is testing whichever checkout
# ~/.local/bin happens to point at.
# shellcheck source=tests/helpers/path_isolation.bash
source "$REPO_ROOT_REAL/tests/helpers/path_isolation.bash"
# Unlike $TASK_FORCE_HOME there is no "unset proves nothing" case — $PATH is
# always set — but the collection pass still runs before setup_suite has
# rewritten it, so only the real pass can be judged.
if [[ "${BATS_TEST_NAME:-}" != source ]]; then
  require_task_force_free_path || exit 1
fi

JIRA_TASK_INIT="$REPO_ROOT_REAL/claude-jira/bin/task-init"
TASK_INIT_DISPATCHER="$REPO_ROOT_REAL/task-init"
# task-work is a canonical single copy since #237 — one body composing one
# tracker module and one agent module, in place of seven per-loadout files whose
# seven *_TASK_WORK vars are retired with them. Pin a loadout with `AW_IMPL=` as
# for task-done. Same two-names-one-path split: TASK_WORK is what a behaviour
# test runs, TASK_WORK_DISPATCHER what a test about impl detection runs.
TASK_WORK="$REPO_ROOT_REAL/bin/task-work"
TASK_WORK_DISPATCHER="$REPO_ROOT_REAL/bin/task-work"
# task-board is a canonical single copy since #238: the render body moved into
# the root file that used to dispatch to two byte-identical per-loadout copies,
# so CLAUDE_LOCAL_TASK_BOARD / KIRO_LOCAL_TASK_BOARD are retired with them. Two
# names for one path, as with TASK_DONE below: TASK_BOARD is what a render test
# runs, TASK_BOARD_DISPATCHER what tests/task_board_dispatcher.bats runs when the
# question is loadout detection and the #215 refusal.
TASK_BOARD="$REPO_ROOT_REAL/bin/task-board"
TASK_BOARD_DISPATCHER="$REPO_ROOT_REAL/bin/task-board"
# task-done is a canonical single copy since #236 — one body composing one
# tracker module out of lib/trackers/, in place of seven near-identical files.
# Behaviour suites pin a loadout with `AW_IMPL=<impl>` on the `run`, exactly as
# the #170 canonical scripts above are driven. The six per-loadout
# *_TASK_DONE vars are retired with the files they pointed at.
#
# Two names for one path on purpose: TASK_DONE is what a behaviour test runs,
# TASK_DONE_DISPATCHER is what tests/task_done_dispatcher.bats runs when the
# thing under test is impl *detection* rather than cleanup. Same file, different
# question, and keeping the names apart keeps those suites readable.
TASK_DONE="$REPO_ROOT_REAL/bin/task-done"
TASK_DONE_DISPATCHER="$REPO_ROOT_REAL/bin/task-done"
JIRA_TEMPLATE="$REPO_ROOT_REAL/claude-jira/steering/jira-workflow.example.md"
CLAUDE_NOTION_TASK_INIT="$REPO_ROOT_REAL/claude-notion/bin/task-init"
CLAUDE_NOTION_TEMPLATE="$REPO_ROOT_REAL/claude-notion/steering/notion-workflow.example.md"
KIRO_TASK_INIT="$REPO_ROOT_REAL/kiro-notion/bin/task-init"
KIRO_TEMPLATE="$REPO_ROOT_REAL/kiro-notion/steering/notion-workflow.example.md"
CLAUDE_GH_TASK_INIT="$REPO_ROOT_REAL/claude-gh/bin/task-init"
CLAUDE_GH_TEMPLATE="$REPO_ROOT_REAL/claude-gh/steering/gh-workflow.example.md"
KIRO_GH_TASK_INIT="$REPO_ROOT_REAL/kiro-gh/bin/task-init"
KIRO_GH_TEMPLATE="$REPO_ROOT_REAL/kiro-gh/steering/gh-workflow.example.md"
CLAUDE_LOCAL_TASK_INIT="$REPO_ROOT_REAL/claude-local/bin/task-init"
CLAUDE_LOCAL_TEMPLATE="$REPO_ROOT_REAL/claude-local/steering/local-workflow.example.md"
KIRO_LOCAL_TASK_INIT="$REPO_ROOT_REAL/kiro-local/bin/task-init"
KIRO_LOCAL_TEMPLATE="$REPO_ROOT_REAL/kiro-local/steering/local-workflow.example.md"
# radio / task-pm / task-reviewer are canonical root binaries (#170, #146).
# Tests pin a loadout by prefixing `AW_IMPL=<impl>` on the `run` invocation.
RADIO="$REPO_ROOT_REAL/bin/radio"
TASK_CONFIG="$REPO_ROOT_REAL/bin/task-config"
TASK_REMOVE="$REPO_ROOT_REAL/bin/task-remove"
# Captured Claude Code SessionEnd hook payloads (#187). Tests feed these to
# `radio unregister` on stdin instead of hand-building JSON — see
# tests/fixtures/hook-payloads/README.md for provenance and counts.
HOOK_PAYLOADS="$REPO_ROOT_REAL/tests/fixtures/hook-payloads"
# kiro agent configs rewritten by a real `kiro-cli agent upgrade` into the
# "universal" format, whose `hooks` is an array (#267) — see
# tests/fixtures/kiro-universal/README.md for how they were made.
KIRO_UNIVERSAL="$REPO_ROOT_REAL/tests/fixtures/kiro-universal"

# Build a PATH directory holding everything radio needs *except* jq, so the
# jq-less fail-safe branches can be exercised (#172 for stop-hook, #192 for
# unregister). Prints the dir; the caller is responsible for removing it.
make_nojq_bin() {
  local d cmd
  d=$(mktemp -d)
  for cmd in bash cat mkdir mv rm awk grep cut head tr date dirname basename ls sed env; do
    ln -s "$(command -v "$cmd")" "$d/$cmd"
  done
  printf '%s' "$d"
}
# The fd `script` should inherit on stdin (#207).
#
# `script` allocates the pty for its *child*, but it first calls tcgetattr() on
# its own fd 0 to copy the invoking terminal's attributes onto it. What that fd
# is decides whether it survives the call:
#
#   tty              tcgetattr succeeds                     -> fine
#   pipe, /dev/null  ENOTTY, which `script` tolerates       -> fine
#   socket           ENOTSOCK/EOPNOTSUPP, which it does not -> aborts with
#                    "script: tcgetattr/ioctl: Operation not supported on socket"
#
# An agent harness (and anything else that wires a runner's stdin to a socket)
# hands the suite the third row, so the pty tests fail for a reason that has
# nothing to do with what they assert — and because the same harness hands out
# a character device on other invocations, they fail only sometimes, which is
# the worst version of it: it teaches whoever runs the suite to discount red.
# So don't inherit fd 0 at all. Prefer a real terminal where the host has one;
# fall back to /dev/null, which `script` tolerates and which still yields a
# genuine pty for the child — `[[ -t 0 ]]` inside the command is TRUE either
# way, so coverage of the #198 branch is not what is being traded here.
pty_stdin() {
  # stderr is silenced *before* the open is attempted: redirections apply
  # left to right, so `: < /dev/tty 2>/dev/null` still prints the failure.
  if : 2>/dev/null < /dev/tty; then printf '/dev/tty'; else printf '/dev/null'; fi
}

# Run `bash -c "$1"` with a real pty on stdin, so `[[ -t 0 ]]` inside the
# command under test is TRUE (#198: the unregister guard now uses that test to
# decide whether a skip is announced on stderr, and #187's tty bypass can only
# be regression-tested from a terminal). `script` is the portable-enough pty
# allocator, but its two flavors disagree on argument order, and CI runs both:
#   util-linux (ubuntu): script -qec "<cmd>" /dev/null
#   BSD       (macOS):   script -q /dev/null <cmd> <args...>
# Both propagate the child's exit status with these flags, so `run pty_run …`
# keeps working with assert_success / assert_failure. stdout and stderr are
# merged by the pty; redirect stderr inside "$1" when a test needs to prove
# which channel a line came out on. Prints the child's output verbatim except
# for the CR that a pty appends to every line, which is stripped so
# assert_output --partial matches behave as they do off-pty.
#
# Guard the pty-dependent tests with `require_pty` rather than calling this
# blind: on a host where no pty can be allocated at all, `script`'s own error
# is what `run` captures, and it reads as the command under test failing.
pty_run() {
  local cmd="$1" input="${2-}" out rc=0 stdin
  # With a second argument, that text is fed to the pty as the child's stdin — so
  # `[[ -t 0 ]]` inside the command stays TRUE *and* a `read` prompt gets an
  # answer. `script`'s own fd 0 is then a pipe, which yields the ENOTTY it
  # tolerates rather than the socket ENOTSUPP it does not.
  #
  # The trailing sleep is load-bearing, not a fudge. When the writer closes
  # immediately, BSD `script` notices EOF on its own stdin and sends ^D into the
  # pty *ahead of* the bytes it had buffered — verified: the child's `read`
  # returns failure with an empty answer while the pty echoes "^Dy". Holding the
  # pipe open past the write orders the data before the EOF, so the answer lands
  # whether or not the child has reached its prompt yet. It is a fixed cost per
  # call, not a race: the data is queued in the tty before the child is asked
  # for anything, and the sleep only delays the EOF that follows it.
  if [[ $# -ge 2 ]]; then
    if script --version 2>/dev/null | grep -qi util-linux; then
      out=$({ printf '%s' "$input"; sleep 1; } | script -qec "$cmd" /dev/null) || rc=$?
    else
      out=$({ printf '%s' "$input"; sleep 1; } | script -q /dev/null bash -c "$cmd") || rc=$?
    fi
    out=${out#$'^D\b\b'}
    printf '%s' "$out" | tr -d '\r'
    return "$rc"
  fi
  stdin=$(pty_stdin)
  if script --version 2>/dev/null | grep -qi util-linux; then
    out=$(script -qec "$cmd" /dev/null <"$stdin") || rc=$?
  else
    out=$(script -q /dev/null bash -c "$cmd" <"$stdin") || rc=$?
  fi
  # On the /dev/null arm `script` closes the pty's input immediately, and the
  # pty echoes that EOF back as a literal "^D" followed by the two backspaces
  # that would erase it on a screen. It is the terminal talking, not the child,
  # so drop it rather than let it prefix assert_output matches.
  out=${out#$'^D\b\b'}
  printf '%s' "$out" | tr -d '\r'
  return "$rc"
}

# `skip` with a stated reason when this host cannot give `script` a pty at all.
# Call it at the top of a test, before `run pty_run …` — bats' `skip` has no
# effect from inside `run`.
#
# The probe is the real thing, not a version check: it asks `script` for a pty
# and requires the child to confirm it saw one on stdin. Anything short of that
# skips, and the reason is printed — a silent skip would be worse than the
# flake it replaces, since "not run" and "passed" then look identical (#207).
# Both CI runners can allocate a pty, so the #198 tty branch stays genuinely
# exercised where it counts; if you see this skip in CI, that is the bug.
require_pty() {
  local out rc=0
  command -v script >/dev/null 2>&1 \
    || skip "no \`script\` on PATH: cannot allocate a pty for the #198 tty branch"
  out=$(pty_run '[ -t 0 ] && printf pty-ok' 2>&1) || rc=$?
  case "$out" in
    *pty-ok*) return 0 ;;
  esac
  skip "no pty available here (stdin=$(pty_stdin), script rc=$rc, said: ${out:-<nothing>}) -- the #198 tty branch is still exercised wherever one can be allocated, including both CI runners"
}

TASK_PM="$REPO_ROOT_REAL/bin/task-pm"
TASK_RECREATE_WORKER="$REPO_ROOT_REAL/bin/task-recreate-worker"
TASK_REVIEWER="$REPO_ROOT_REAL/bin/task-reviewer"

# Creates a temp directory with a git repo, sets up $MAIN_REPO,
# $REPO_NAME, and $WORKTREE_BASE.
setup_repo() {
  MAIN_REPO=$(mktemp -d)
  REPO_NAME=$(basename "$MAIN_REPO")
  WORKTREE_BASE="${MAIN_REPO}/../${REPO_NAME}-worktrees"

  git -C "$MAIN_REPO" init -q -b main
  git -C "$MAIN_REPO" config user.email "test@test.local"
  git -C "$MAIN_REPO" config user.name "Test"
  touch "$MAIN_REPO/README.md"
  git -C "$MAIN_REPO" add README.md
  git -C "$MAIN_REPO" commit -q -m "init"
}

# Seeds .kiro/agents/*.json, modelling a repo that has been task-init'd for a
# kiro loadout. The kiro launchers refuse to spawn when the agent they name does
# not resolve (#218): kiro-cli does not fail on an unresolvable --agent, it falls
# back to a hookless built-in, which is precisely how radio came to be dead on
# kiro. Call this from any test that runs a kiro task-work / task-reviewer.
#
# Opt-in rather than folded into setup_repo on purpose: several task-init tests
# assert that .kiro/agents does NOT exist for a given scope, and a shared fixture
# that pre-creates it makes those assertions vacuous.
# Usage: setup_kiro_agents [repo_dir]   (defaults to $MAIN_REPO)
setup_kiro_agents() {
  local dir="${1:-$MAIN_REPO}" a
  mkdir -p "$dir/.kiro/agents"
  for a in worker pm planner reviewer; do
    printf '{"name":"%s","description":"test fixture","prompt":"","tools":[],"allowedTools":[]}\n' \
      "$a" > "$dir/.kiro/agents/$a.json"
  done
}

# Seeds both assistants' radio hook carriers (#304) into <dir>: the
# `.claude/settings.json` and `.kiro/agents/<role>.json` an installed loadout
# leaves there, each with a `radio register` hook, and claude's role commands
# `.claude/commands/<role>.md`. The launchers refuse to start an agent without
# its role file or hooks (#304, #393), since it would start with no prompt or
# never register. kiro's in the universal shape kiro-cli's V3 engine keeps
# (#267), so no launch warns about object-shaped hooks (#370). Written
# untracked, so the fixture repo's history and loadout
# detection stay as each suite set them up. Seeded into the main checkout, the
# launchers copy them into each new worktree (#393).
# Usage: seed_hook_carriers <dir>
# shellcheck disable=SC2016  # the hook commands are literal: the agent expands them, not this
seed_hook_carriers() {
  local dir="$1" role
  mkdir -p "$dir/.claude/commands" "$dir/.kiro/agents"
  printf '%s\n' '{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"radio register --role $TASK_FORCE_ROLE --tab $ZELLIJ_TAB --agent claude"}]}]}}' \
    > "$dir/.claude/settings.json"
  for role in worker pm planner reviewer; do
    printf '# /%s (test fixture)\n' "$role" > "$dir/.claude/commands/$role.md"
    printf '{"name":"%s","hooks":[{"trigger":"agentSpawn","action":{"type":"command","command":"radio register --role $TASK_FORCE_ROLE --tab $ZELLIJ_TAB --agent kiro"}}]}\n' \
      "$role" > "$dir/.kiro/agents/$role.json"
  done
}

# Creates a git worktree + .info file, simulating what task-work would do.
# Usage: setup_worktree <slug> [base_branch]
setup_worktree() {
  local slug="$1"
  local base="${2:-main}"
  local branch="task/$slug"

  mkdir -p "$WORKTREE_BASE"
  git -C "$MAIN_REPO" worktree add -q "$WORKTREE_BASE/$slug" -b "$branch"

  printf 'BASE_BRANCH=%s\nSLUG=%s\nNOTION_URL=\n' "$base" "$slug" \
    > "$WORKTREE_BASE/.$slug.info"
}

# The radio role names task-work / task-pm build for this fixture: the main
# repo name sanitized to the role charset (mktemp's `tmp.XXXX` runs as
# `tmpxxxx`) plus the slug. Derived independently of bin/, so an assertion
# using them has teeth. task-done acts on the worktree's role only (#377), so a
# test that hands it a role must hand it this one.
expected_radio_repo_name() {
  printf '%s' "$REPO_NAME" | tr '[:upper:]' '[:lower:]' | tr ' ' '-' | sed 's/[^a-z0-9-]//g'
}
expected_worker_role() { printf 'worker-%s-%s' "$(expected_radio_repo_name)" "$1"; }
expected_pm_role() { printf 'pm-%s' "$(expected_radio_repo_name)"; }

# Drop the radio identity env a task-force agent tab exports into every child.
# The suite is routinely run from inside such a tab (`./run_tests.sh` from a
# worker or PM), so without this these leak in as ambient defaults and make
# assertions depend on who launched the run. Concretely: from a PM/worker tab
# whose $TASK_FORCE_PM_ROLE is set, the `--to pm` shim (#165) resolved to that
# repo's pm-<reponame> instead of the literal `pm` the radio / radio_lifecycle
# tests address, and from a `task-work --auto` worker the radio_auto_submit
# "omits AUTO_SUBMIT when the env var is unset" tests failed because the var
# was not, in fact, unset. A PM in a portfolio also exports its directors
# (#414), which would turn on the `[director]` register line, and a stream PM
# its stream (#415), which would file every queue write under it. Every test that
# needs one of these sets it explicitly per-invocation, after setup.
reset_radio_env() {
  unset TASK_FORCE_AUTO_SUBMIT TASK_FORCE_PM_ROLE TASK_FORCE_LOADOUT TASK_FORCE_DIRECTOR_ROLES \
        TASK_FORCE_PM_STREAM
}

# Creates a tempdir for $TASK_FORCE_HOME (radio mailbox root) and exports it.
# Pair with teardown_all() which cleans it up.
setup_task_force_home() {
  TASK_FORCE_HOME=$(mktemp -d)
  export TASK_FORCE_HOME
  # Flag ownership so teardown_all removes only a home this test created, and
  # never the run-scoped one tests/setup_suite.bash hands down (#203).
  TASK_FORCE_HOME_OWNED=1
  reset_radio_env
}

# Puts stub scripts first on PATH and sets STUB_CALLS_DIR for recording.
setup_stubs() {
  STUB_BIN=$(mktemp -d)
  STUB_CALLS_DIR=$(mktemp -d)
  export STUB_BIN STUB_CALLS_DIR

  for stub in zellij gh kiro-cli claude fzf gum acli; do
    cp "$REPO_ROOT_REAL/tests/helpers/stubs/$stub" "$STUB_BIN/$stub"
    chmod +x "$STUB_BIN/$stub"
  done

  export PATH="$STUB_BIN:$PATH"
  # A stubbed agent never registers, so task-recreate-worker's wait for the
  # register (#304) would run out its full default on every launch.
  export TASK_RECREATE_WORKER_REGISTER_WAIT=0
  # task-work and task-reviewer wait for it too (#393).
  export TASK_FORCE_REGISTER_WAIT=0
  # The snap-back's late focus look (#384) would add a second to every launch
  # that keeps the caller's focus. The tests of that look set it themselves.
  export AW_TAB_FOCUS_LATE=0

  reset_radio_env
}

teardown_all() {
  # Remove temp repos; git prune first to avoid "not a git worktree" errors
  if [[ -n "${MAIN_REPO:-}" && -d "$MAIN_REPO" ]]; then
    git -C "$MAIN_REPO" worktree prune 2>/dev/null || true
    rm -rf "$MAIN_REPO"
  fi
  [[ -z "${WORKTREE_BASE:-}"   ]] || rm -rf "$WORKTREE_BASE"
  [[ -z "${STUB_BIN:-}"        ]] || rm -rf "$STUB_BIN"
  [[ -z "${STUB_CALLS_DIR:-}"  ]] || rm -rf "$STUB_CALLS_DIR"
  if [[ -n "${TASK_FORCE_HOME_OWNED:-}" && -n "${TASK_FORCE_HOME:-}" ]]; then
    rm -rf "$TASK_FORCE_HOME"
  fi
}

# Seed the zellij stub with a JSON snapshot of tabs / panes for the radio
# helpers (`_zellij_tab_id_by_name`, `_zellij_pane_in_tab`) to consume.
# Usage: seed_zellij_tabs role1 [role2 ...]
# Each role gets tab_id 7,8,9,… and pane_id = tab_id*100, with three name
# entries per role (bare slug + ⏸️ / ▶️ prefixed) so any lookup against
# whatever's currently persisted in TAB= resolves to the same tab id.
seed_zellij_tabs() {
  local entries='' panes='' id=7
  for role in "$@"; do
    [[ -z "$entries" ]] || entries+=','
    entries+="
    {\"name\": \"$role\", \"tab_id\": $id},
    {\"name\": \"⏸️ $role\", \"tab_id\": $id},
    {\"name\": \"▶️ $role\", \"tab_id\": $id}"
    [[ -z "$panes" ]] || panes+=','
    panes+="
    {\"id\": $(( id * 100 )), \"is_plugin\": false, \"is_focused\": true, \"tab_id\": $id}"
    id=$(( id + 1 ))
  done
  export STUB_ZELLIJ_TABS_JSON="[${entries}
  ]"
  export STUB_ZELLIJ_PANES_JSON="[${panes}
  ]"
}

# Seed the zellij stub with a look-alike of <role>'s tab: the recorded tab id 7
# now names <other>, and a tab named <role> exists at id 9 (_live_tab_id's rc 3
# recovery by name). Both tabs get a terminal pane (700, 900), so a wake into
# either would land: a test that refutes the wake then fails on the rule under
# test, not for want of a writable pane (#381).
# Usage: seed_lookalike_tab worker-foo worker-bar
seed_lookalike_tab() {
  local role="$1" other="$2"
  export STUB_ZELLIJ_TABS_JSON="[
    {\"name\": \"$other\", \"tab_id\": 7},
    {\"name\": \"$role\", \"tab_id\": 9}
  ]"
  export STUB_ZELLIJ_PANES_JSON='[
    {"id": 700, "is_plugin": false, "is_focused": true, "tab_id": 7},
    {"id": 900, "is_plugin": false, "is_focused": true, "tab_id": 9}
  ]'
}

# Read the recorded calls for a stub command.
# Usage: stub_calls zellij
stub_calls() {
  local cmd="$1"
  cat "$STUB_CALLS_DIR/$cmd.calls" 2>/dev/null || true
}

# Assert a stub was called with args matching a substring.
# Usage: assert_stub_called zellij "new-tab"
assert_stub_called() {
  local cmd="$1"
  local pattern="$2"
  local calls
  calls=$(stub_calls "$cmd")
  if ! echo "$calls" | grep -qF -- "$pattern"; then
    echo "Expected $cmd to be called with '$pattern', but got:"
    echo "$calls"
    return 1
  fi
}

# The installed dogfood doc and the seven loadout templates (#397): every one
# carries the Shell Commands index.
WORKFLOW_DOCS=(
  "$REPO_ROOT_REAL/.claude/gh-workflow.md"
  "$REPO_ROOT_REAL/claude-gh/steering/gh-workflow.example.md"
  "$REPO_ROOT_REAL/claude-jira/steering/jira-workflow.example.md"
  "$REPO_ROOT_REAL/claude-local/steering/local-workflow.example.md"
  "$REPO_ROOT_REAL/claude-notion/steering/notion-workflow.example.md"
  "$REPO_ROOT_REAL/kiro-gh/steering/gh-workflow.example.md"
  "$REPO_ROOT_REAL/kiro-local/steering/local-workflow.example.md"
  "$REPO_ROOT_REAL/kiro-notion/steering/notion-workflow.example.md"
)
SHELL_COMMANDS_DOC="$REPO_ROOT_REAL/docs/shell-commands.md"

# shell_commands_section <doc>: the `### Shell Commands` section, heading
# included, up to the next heading of level 2 or 3.
shell_commands_section() {
  awk '/^### Shell Commands$/{p=1; print; next} p&&/^##+ /{exit} p{print}' "$1"
}

# assert_indexed_everywhere <command>: every workflow doc's Shell Commands
# section has an index line for <command>, and in the dogfood doc that line
# sits inside task-init's managed region, so an upgrade refreshes it (#212).
assert_indexed_everywhere() {
  local cmd="$1" doc line end
  for doc in "${WORKFLOW_DOCS[@]}"; do
    shell_commands_section "$doc" | grep -q "^- .*\`${cmd}[ \`]" \
      || { echo "no index line for $cmd in $doc"; return 1; }
  done
  doc="${WORKFLOW_DOCS[0]}"
  line=$(grep -n "^- .*\`${cmd}[ \`]" "$doc" | head -1 | cut -d: -f1)
  end=$(grep -n '^<!-- task-init:managed:end -->$' "$doc" | cut -d: -f1)
  [ -n "$line" ] && [ -n "$end" ] && [ "$line" -lt "$end" ] \
    || { echo "$cmd's index line is not inside the managed region of $doc"; return 1; }
}
