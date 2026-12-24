#!/usr/bin/env bats
# Tests for bin/task-reviewer: dispatch-style PR reviewer (#138).
#
# task-reviewer was redesigned from a long-lived listener-tab (rename-tab
# in-place, no args) into a per-PR dispatch worker — fresh worktree on the
# PR's head ref, new zellij tab, claude (or kiro) launched with the PR (and
# optional spec issue) as args. Tests mirror tests/task_work.bats's
# patterns: arg parsing, worktree creation, tab spawn, mode flags, errors.
#
# Every loadout's flow lives in the canonical root bin/task-reviewer — claude
# since #170, kiro-gh since #146; tests pin the loadout via AW_IMPL.
#
# `gh pr view` is stubbed via $GH_STUB_PR_URL (+ optional PR_BODY/HEAD/BASE
# overrides). With $GH_STUB_PR_URL unset, the stub exits 1 — modeling
# "PR not found".

bats_load_library bats-support
bats_load_library bats-assert

load helpers/common

setup() {
  setup_repo
  setup_kiro_agents   # the kiro reviewer preflights its agent (#218)
  seed_hook_carriers "$MAIN_REPO"   # role files + hooks the launch copies in (#393)
  setup_stubs
  cd "$MAIN_REPO"
  # Default: PR exists; tests that need "no PR" unset this.
  export GH_STUB_PR_URL="https://github.com/owner/repo/pull/42"
}

teardown() {
  teardown_all
}

# ---------------------------------------------------------------------------
# Arg parsing: PR by number / URL
# ---------------------------------------------------------------------------

@test "claude task-reviewer: PR by bare number" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  assert [ -d "$WORKTREE_BASE/review-pr42" ]
}

@test "claude task-reviewer: PR by URL" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" "https://github.com/owner/repo/pull/42"
  assert_success
  assert [ -d "$WORKTREE_BASE/review-pr42" ]
}

@test "claude task-reviewer: PR URL with trailing params" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" "https://github.com/owner/repo/pull/99?foo=bar"
  assert_success
  assert [ -d "$WORKTREE_BASE/review-pr99" ]
}

@test "claude task-reviewer: missing PR arg errors" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER"
  assert_failure
  assert_output --partial "PR url or number is required"
}

@test "claude task-reviewer: invalid PR input errors" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" "not-a-pr"
  assert_failure
  assert_output --partial "could not parse PR number"
}

@test "claude task-reviewer: PR not found (gh pr view fails) errors" {
  unset GH_STUB_PR_URL
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_failure
  assert_output --partial "PR #42 not found"
}

# ---------------------------------------------------------------------------
# Issue arg + auto-detection
# ---------------------------------------------------------------------------

@test "claude task-reviewer: explicit issue number passed to /reviewer" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42 38
  assert_success
  assert_stub_called zellij "/reviewer https://github.com/owner/repo/pull/42 https://github.com/owner/repo/issues/38"
}

@test "claude task-reviewer: explicit issue URL passed to /reviewer" {
  local issue="https://github.com/owner/repo/issues/38"
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42 "$issue"
  assert_success
  assert_stub_called zellij "/reviewer https://github.com/owner/repo/pull/42 $issue"
}

@test "claude task-reviewer: auto-detects issue from PR body 'Closes #N'" {
  export GH_STUB_PR_BODY="This PR adds X. Closes #38."
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "/reviewer https://github.com/owner/repo/pull/42 https://github.com/owner/repo/issues/38"
}

@test "claude task-reviewer: auto-detects from 'Fixes #N'" {
  export GH_STUB_PR_BODY="Fixes #38"
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "/reviewer https://github.com/owner/repo/pull/42 https://github.com/owner/repo/issues/38"
}

@test "claude task-reviewer: auto-detects from 'Resolves #N'" {
  export GH_STUB_PR_BODY="Resolves #99"
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "/reviewer https://github.com/owner/repo/pull/42 https://github.com/owner/repo/issues/99"
}

@test "claude task-reviewer: picks first Closes/Fixes when PR body has many" {
  export GH_STUB_PR_BODY=$'Closes #11.\nAlso fixes #22.\nResolves #33.'
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "/reviewer https://github.com/owner/repo/pull/42 https://github.com/owner/repo/issues/11"
}

@test "claude task-reviewer: warns + diff-only when no issue in body" {
  export GH_STUB_PR_BODY="Just some prose, no spec link."
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_output --partial "No spec issue associated"
  # /reviewer is invoked with only the PR URL (no second arg).
  run grep -F "/reviewer https://github.com/owner/repo/pull/42 https" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

@test "claude task-reviewer: invalid issue input errors" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42 "not-an-issue"
  assert_failure
  assert_output --partial "could not parse issue number"
}

# ---------------------------------------------------------------------------
# Worktree creation
# ---------------------------------------------------------------------------

@test "claude task-reviewer: creates worktree at <repo-parent>/<repo>-worktrees/review-pr<N>" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  assert [ -d "$WORKTREE_BASE/review-pr42" ]
}

@test "claude task-reviewer: creates a task/review-pr<N> branch" {
  # Branch is namespaced under `task/` so `task-done --remove-worktree`'s
  # `${BRANCH#task/}` slug-strip yields `review-pr<N>` and finds the right
  # info file. Without the prefix, task-done leaks the worktree (#139).
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  local branches
  branches=$(git -C "$MAIN_REPO" branch --list "task/review-pr42")
  assert [ -n "$branches" ]
}

@test "claude task-reviewer: branch + info file align so task-done --remove-worktree finds the info" {
  # Regression for #139: the branch must be `task/review-pr<N>` and the
  # info file at `.review-pr<N>.info` so task-done's
  # `INFO_FILE="${WORKTREE_BASE}/.${BRANCH#task/}.info"` resolves.
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  local branch_in_wt
  branch_in_wt=$(git -C "$WORKTREE_BASE/review-pr42" rev-parse --abbrev-ref HEAD)
  assert_equal "$branch_in_wt" "task/review-pr42"
  # Mirror task-done's slug derivation: ${BRANCH#task/} → review-pr42.
  local slug="${branch_in_wt#task/}"
  assert [ -f "$WORKTREE_BASE/.${slug}.info" ]
}

@test "claude task-reviewer: writes .info with PR_NUMBER and ISSUE_NUMBER" {
  export GH_STUB_PR_BODY="Closes #38"
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  local info="$WORKTREE_BASE/.review-pr42.info"
  assert [ -f "$info" ]
  run cat "$info"
  assert_output --partial "PR_NUMBER=42"
  assert_output --partial "ISSUE_NUMBER=38"
  assert_output --partial "SLUG=review-pr42"
}

@test "claude task-reviewer: refuses when review worktree already exists for this PR" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_failure
  assert_output --partial "already exists"
}

@test "claude task-reviewer: refuses when stale branch exists without the worktree dir (#139 round-4)" {
  # Concurrent guard must catch the case where the worktree dir got deleted
  # manually but the task/review-prN branch survived. Otherwise
  # aw_create_worktree silently reuses the stale branch and the reviewer
  # opens on old code with only a stderr warning that --auto dispatch can't
  # see. We model it by creating the branch directly with no worktree.
  git -C "$MAIN_REPO" branch task/review-pr42
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_failure
  assert_output --partial "already exists"
  assert_output --partial "task/review-pr42"
  assert_output --partial "git branch -D"
}

@test "claude task-reviewer: ERR trap cleans up partial worktree/branch/info on aw_launch_tab failure (#139 round-4)" {
  # When zellij new-tab fails (e.g. zellij isn't running, or the cmd errored
  # out), `set -e` aborts the script. Without the trap, the worktree dir,
  # the task/review-prN branch, and the .info file would all be left behind
  # — the concurrent guard would then permanently block re-invocation.
  export STUB_ZELLIJ_NEW_TAB_FAIL=1
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_failure

  # All three artifacts should be gone.
  assert [ ! -d "$WORKTREE_BASE/review-pr42" ]
  assert [ ! -f "$WORKTREE_BASE/.review-pr42.info" ]
  run git -C "$MAIN_REPO" branch --list "task/review-pr42"
  assert_output ""

  # The next invocation (with new-tab fixed) must succeed — proves the
  # concurrent guard isn't tripped by leftover state.
  unset STUB_ZELLIJ_NEW_TAB_FAIL
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  assert [ -d "$WORKTREE_BASE/review-pr42" ]
}

# ---------------------------------------------------------------------------
# Tab spawn
# ---------------------------------------------------------------------------

@test "claude task-reviewer: opens a new zellij tab named review-pr<N>" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "new-tab --name review-pr42"
}

@test "claude task-reviewer: does NOT rename the current tab in-place" {
  export ZELLIJ=fake-session
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  run stub_calls zellij
  refute_output --partial "rename-tab reviewer"
}

@test "claude task-reviewer: --no-launch opens tab but does not invoke claude" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42 --no-launch
  assert_success
  assert_output --partial "claude NOT launched"
  run grep -F "claude " "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

# ---------------------------------------------------------------------------
# Mode flags
# ---------------------------------------------------------------------------

@test "claude task-reviewer: launches claude /reviewer with PR url (auto by default)" {
  # --auto is the default per PR #139 review — the reviewer prompt's authority
  # boundaries rule out anything destructive, so hands-off dispatch is safe.
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "claude --permission-mode auto \"/reviewer https://github.com/owner/repo/pull/42\""
}

@test "claude task-reviewer: --no-auto drops back to interactive permission mode" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42 --no-auto
  assert_success
  # No permission-mode flag at all — runs in interactive default.
  run grep -F "permission-mode" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

@test "claude task-reviewer: explicit --auto stays auto (idempotent with new default)" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42 --auto
  assert_success
  assert_stub_called zellij "claude --permission-mode auto"
}

@test "claude task-reviewer: --auto propagates TASK_FORCE_AUTO_SUBMIT=1 by default" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "TASK_FORCE_AUTO_SUBMIT=1"
}

@test "claude task-reviewer: --no-auto drops permission mode but keeps auto-submit (#246)" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42 --no-auto
  assert_success
  assert_stub_called zellij "TASK_FORCE_AUTO_SUBMIT=1"
  run grep -F "permission-mode" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

@test "claude task-reviewer: --no-auto-submit keeps auto mode, injects TASK_FORCE_AUTO_SUBMIT=0 (#246)" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42 --no-auto-submit
  assert_success
  assert_stub_called zellij "claude --permission-mode auto"
  assert_stub_called zellij "TASK_FORCE_AUTO_SUBMIT=0"
  run grep -F "TASK_FORCE_AUTO_SUBMIT=1" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

@test "claude task-reviewer: --no-auto --no-auto-submit turns both off (#246)" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42 --no-auto --no-auto-submit
  assert_success
  assert_stub_called zellij "TASK_FORCE_AUTO_SUBMIT=0"
  run grep -F "permission-mode" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

# ---------------------------------------------------------------------------
# Env / model
# ---------------------------------------------------------------------------

@test "claude task-reviewer: defaults ANTHROPIC_MODEL to claude-sonnet-5-5 (#259)" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "ANTHROPIC_MODEL=claude-sonnet-5-5 "
}

@test "claude task-reviewer: honors pre-set ANTHROPIC_MODEL" {
  ANTHROPIC_MODEL=claude-opus-5-5 AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "ANTHROPIC_MODEL=claude-opus-5-5"
}

@test "claude task-reviewer: sets per-PR radio role reviewer-<repo>-pr<N>" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  # Role uses the sanitized main-repo name (#165 RC-2/6), not the raw basename
  # (mktemp -d names carry a dot, which is stripped).
  local rn
  rn=$(printf '%s' "$REPO_NAME" | tr '[:upper:]' '[:lower:]' | tr ' ' '-' | sed 's/[^a-z0-9-]//g')
  assert_stub_called zellij "TASK_FORCE_ROLE=reviewer-${rn}-pr42"
  assert_stub_called zellij "TASK_FORCE_PM_ROLE=pm-${rn}"
}

@test "claude task-reviewer: dispatched by a stream PM, the verdict goes to that PM (#415)" {
  local rn
  rn=$(printf '%s' "$REPO_NAME" | tr '[:upper:]' '[:lower:]' | tr ' ' '-' | sed 's/[^a-z0-9-]//g')
  TASK_FORCE_ROLE="pm-${rn}-api" TASK_FORCE_PM_STREAM=api AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "TASK_FORCE_PM_ROLE=pm-${rn}-api "
  run grep '^PM_ROLE=' "$WORKTREE_BASE/.review-pr42.info"
  assert_output "PM_ROLE=pm-${rn}-api"
}

# ---------------------------------------------------------------------------
# Errors
# ---------------------------------------------------------------------------

@test "claude task-reviewer: fails outside a git repo" {
  cd /tmp
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_failure
  assert_output --partial "not in a git repo"
}

@test "claude task-reviewer: --help prints usage and exits 0" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" --help
  assert_success
  assert_output --partial "Usage:"
  assert_output --partial "task-reviewer <pr-url-or-number>"
}

@test "claude task-reviewer: -h prints usage" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" -h
  assert_success
  assert_output --partial "Usage:"
}

@test "claude task-reviewer: unknown flag errors" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42 --bogus
  assert_failure
  assert_output --partial "unknown flag"
}

# ---------------------------------------------------------------------------
# Spec resolution and help come from the tracker module (#239)
# ---------------------------------------------------------------------------

# Before #239 every loadout's --help printed all four trackers' shapes. Each now
# prints only its own, so a row that names another tracker's shape is a wrong
# module, not stale text.
@test "--help names only this tracker's spec shape, on every claude loadout (#239)" {
  local t want
  for t in gh jira notion local; do
    case "$t" in
      gh)     want="auto-detected from the PR body's Closes/Fixes/Resolves" ;;
      jira)   want="a Jira issue key (e.g. PROJ-123) or browse URL" ;;
      notion) want="a Notion page URL" ;;
      local)  want="a local task slug or filename" ;;
    esac
    AW_IMPL="claude-$t" run "$TASK_REVIEWER" --help
    assert_success
    assert_output --partial "$want"
    refute_output --partial "claude-jira"
    [[ "$t" == jira ]]   || refute_output --partial "Jira issue key"
    [[ "$t" == notion ]] || refute_output --partial "Notion page URL"
    [[ "$t" == local ]]  || refute_output --partial "local task slug or filename"
  done
}

@test "--help outside a configured repo says the spec shape is the tracker's (#239)" {
  local outside="$BATS_TEST_TMPDIR/not-a-repo"
  mkdir -p "$outside"
  cd "$outside"
  run "$TASK_REVIEWER" --help
  assert_success
  assert_output --partial "<spec-identifier>"
  assert_output --partial "Run"
  assert_output --partial "--help inside a configured repo for its exact form."
}

# The .info file's ISSUE_NUMBER is the tracker's raw id: numeric on gh, the
# typed identifier elsewhere. task-done reads it, so pin it per tracker.
@test "writes the tracker's own spec id to .info as ISSUE_NUMBER, per tracker (#239)" {
  local t arg want
  for t in gh jira notion local; do
    case "$t" in
      gh)     arg="https://github.com/owner/repo/issues/38"; want="38" ;;
      jira)   arg="PROJ-123"; want="PROJ-123" ;;
      notion) arg="https://www.notion.so/Spec-1234abcd"; want="$arg" ;;
      local)  arg="042-add-login"; want="042-add-login" ;;
    esac
    AW_IMPL="claude-$t" run "$TASK_REVIEWER" 42 "$arg"
    assert_success
    run grep -x "ISSUE_NUMBER=$want" "$WORKTREE_BASE/.review-pr42.info"
    assert_success
    git -C "$MAIN_REPO" worktree remove --force "$WORKTREE_BASE/review-pr42"
    git -C "$MAIN_REPO" branch -q -D task/review-pr42
    rm -f "$WORKTREE_BASE/.review-pr42.info"
  done
}

# ===========================================================================
# Per-loadout parity: jira / notion / local (same canonical body, AW_IMPL-pinned)
# ===========================================================================

@test "claude-jira task-reviewer: PR by number opens review tab" {
  AW_IMPL=claude-jira run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "new-tab --name review-pr42"
  assert_stub_called zellij "/reviewer https://github.com/owner/repo/pull/42"
}

@test "claude-jira task-reviewer: --help" {
  AW_IMPL=claude-jira run "$TASK_REVIEWER" --help
  assert_success
  assert_output --partial "Usage:"
}

@test "claude-jira task-reviewer: defaults ANTHROPIC_MODEL to claude-sonnet-5-5 (#259)" {
  AW_IMPL=claude-jira run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "ANTHROPIC_MODEL=claude-sonnet-5-5 "
}

# #144: jira loadout must accept a Jira issue key as opaque 2nd-arg and pass
# it through to /reviewer verbatim (no GitHub URL synthesis).
@test "claude-jira task-reviewer: passes Jira issue key through to /reviewer (#144)" {
  AW_IMPL=claude-jira run "$TASK_REVIEWER" 42 PROJ-123
  assert_success
  assert_stub_called zellij "/reviewer https://github.com/owner/repo/pull/42 PROJ-123"
}

# #144 round-2 + round-3 + round-5: SPEC_IDENTIFIER containing shell
# metacharacters must reach /reviewer un-expanded. The defenses combine:
#   - `set +H;` (round-3) disables bash history expansion in the spawned
#     `bash -ic` subshell, blocking the `!foo` event-reference class.
#   - `printf %q` on SPEC_IDENTIFIER (round-5) shell-escapes the rest of
#     the metachar class: `$var`, `$(...)`, backticks, etc.
# Without printf %q, a child shell re-parse of the assembled string would
# expand `$var` inside the double-quoted `/reviewer ...` payload before
# /reviewer ever saw the arg.
#
# Round-3 follow-up: `set +H;` must appear BEFORE the RADIO_ENV_PREFIX
# assignments (TASK_FORCE_ROLE=, ANTHROPIC_MODEL=, etc.), not after.
# `VAR=val cmd1; cmd2` in bash scopes the assignments to `cmd1` only — if
# `set +H` sits between the env prefix and `claude`, the env vars attach
# to the `set` builtin and never reach `claude` (radio routing /
# model selection / AUTO_SUBMIT all dead).
@test "claude-jira task-reviewer: SPEC_IDENTIFIER with '!' lands escaped; cmd disables histexpand (#144 round-2 + round-5)" {
  AW_IMPL=claude-jira run "$TASK_REVIEWER" 42 'PROJ-123!v2'
  assert_success
  # printf %q on bash 3.2 (macOS default) renders `PROJ-123!v2` as
  # `PROJ-123\!v2`. The escape is what we want — the child shell sees
  # the backslash and forwards the literal `!` to /reviewer.
  assert_stub_called zellij 'PROJ-123\!v2'
  assert_stub_called zellij "set +H;"
}

# #144 round-5: SPEC_IDENTIFIER containing `$` must reach /reviewer un-expanded.
# Without printf %q, the child `bash -ic` shell would expand `$HOME` inside
# the double-quoted `/reviewer ...` payload before /reviewer saw the arg.
@test "claude-jira task-reviewer: SPEC_IDENTIFIER with '\$' lands escaped (#144 round-5)" {
  AW_IMPL=claude-jira run "$TASK_REVIEWER" 42 '$HOME-test'
  assert_success
  # printf %q renders `$HOME-test` as `\$HOME-test`. The escape stops the
  # child shell from expanding `$HOME`.
  assert_stub_called zellij '\$HOME-test'
}

# #144 round-5: SPEC_IDENTIFIER containing `$(...)` command-substitution
# syntax must reach /reviewer un-expanded.
@test "claude-jira task-reviewer: SPEC_IDENTIFIER with '\$(...)' lands escaped (#144 round-5)" {
  AW_IMPL=claude-jira run "$TASK_REVIEWER" 42 'PROJ-$(date)'
  assert_success
  # printf %q renders `PROJ-$(date)` as `PROJ-\$\(date\)`. The escapes
  # stop the child shell from executing `date`.
  assert_stub_called zellij 'PROJ-\$\(date\)'
}

@test "claude-gh task-reviewer: assembled command disables histexpand (#144 round-2)" {
  # Same defense applies on the claude-gh path even though SPEC_IDENTIFIER
  # there is a GitHub issues URL (no `!`) — the body is shared across the
  # claude loadouts, and `set +H` is cheap and harmless on gh.
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "set +H;"
}

# #144 round-3: `set +H;` must precede the RADIO_ENV_PREFIX assignments.
# Regression check: the round-2 placement put `set +H;` BETWEEN the env
# prefix and `claude`, which silently neutered env passthrough because
# bash scoped `VAR=val set +H;` to the builtin only. This test pins the
# correct ordering — `set +H` first, then env, then claude.
@test "claude task-reviewer: 'set +H' precedes RADIO_ENV_PREFIX so env vars reach claude (#144 round-3)" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  # Extract the assembled command string from the most recent zellij
  # new-tab call. It's the last token after `--` on the line.
  local cmd_line
  cmd_line=$(grep -m1 -F "new-tab --name review-pr42" "$STUB_CALLS_DIR/zellij.calls")
  # Harden against the edge case noted in round-3 review: a missing
  # TASK_FORCE_ROLE= would make `${cmd_line%%TASK_FORCE_ROLE=*}` equal to
  # cmd_line itself, and the prefix-length comparison below would false-pass
  # if `set +H;` is present but TASK_FORCE_ROLE= is gone. Pin presence first.
  [[ "$cmd_line" == *"set +H;"* ]] || {
    echo "missing 'set +H;' in cmd: $cmd_line" >&2; return 1; }
  [[ "$cmd_line" == *"TASK_FORCE_ROLE="* ]] || {
    echo "missing 'TASK_FORCE_ROLE=' in cmd: $cmd_line" >&2; return 1; }
  # `set +H;` must appear before `TASK_FORCE_ROLE=` in the same line.
  local set_pos="${cmd_line%%set +H;*}"
  local role_pos="${cmd_line%%TASK_FORCE_ROLE=*}"
  # If `set +H;` comes first, the prefix-substring-stripped result is
  # shorter than for `TASK_FORCE_ROLE=`. Compare lengths.
  [[ ${#set_pos} -lt ${#role_pos} ]] || {
    echo "ordering wrong: 'set +H;' must come before 'TASK_FORCE_ROLE='" >&2
    echo "cmd: $cmd_line" >&2
    return 1
  }
}

# #144: jira loadout must NOT scan PR body for `Closes #N` — that's a
# GitHub-only convention. With no 2nd arg, behavior is diff-only regardless
# of what's in the body.
@test "claude-jira task-reviewer: ignores GitHub Closes/Fixes in PR body — diff-only without 2nd arg (#144)" {
  export GH_STUB_PR_BODY="Closes #38"
  AW_IMPL=claude-jira run "$TASK_REVIEWER" 42
  assert_success
  # /reviewer must receive only the PR URL, not a synthesized GitHub issues URL.
  run grep -F "/reviewer https://github.com/owner/repo/pull/42 https" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

@test "claude-jira task-reviewer: emits 'GitHub-only' advisory when no 2nd arg (#144)" {
  AW_IMPL=claude-jira run "$TASK_REVIEWER" 42
  assert_success
  assert_output --partial "No spec identifier passed"
  assert_output --partial "auto-detect is GitHub-only"
  assert_output --partial "diff-only review"
}

@test "claude-notion task-reviewer: PR by number opens review tab" {
  AW_IMPL=claude-notion run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "new-tab --name review-pr42"
  assert_stub_called zellij "/reviewer https://github.com/owner/repo/pull/42"
}

@test "claude-notion task-reviewer: --help" {
  AW_IMPL=claude-notion run "$TASK_REVIEWER" --help
  assert_success
  assert_output --partial "Usage:"
}

@test "claude-notion task-reviewer: defaults ANTHROPIC_MODEL to claude-sonnet-5-5 (#259)" {
  AW_IMPL=claude-notion run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "ANTHROPIC_MODEL=claude-sonnet-5-5 "
}

# #144: notion loadout must accept a Notion page URL as opaque 2nd-arg.
@test "claude-notion task-reviewer: passes Notion page URL through to /reviewer (#144)" {
  local notion_url="https://www.notion.so/myws/Spec-Page-1234abcd"
  AW_IMPL=claude-notion run "$TASK_REVIEWER" 42 "$notion_url"
  assert_success
  assert_stub_called zellij "/reviewer https://github.com/owner/repo/pull/42 $notion_url"
}

@test "claude-notion task-reviewer: ignores GitHub Closes/Fixes in PR body — diff-only without 2nd arg (#144)" {
  export GH_STUB_PR_BODY="Fixes #38"
  AW_IMPL=claude-notion run "$TASK_REVIEWER" 42
  assert_success
  run grep -F "/reviewer https://github.com/owner/repo/pull/42 https" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

@test "claude-notion task-reviewer: emits 'GitHub-only' advisory when no 2nd arg (#144)" {
  AW_IMPL=claude-notion run "$TASK_REVIEWER" 42
  assert_success
  assert_output --partial "No spec identifier passed"
  assert_output --partial "auto-detect is GitHub-only"
  # Mirror claude-jira / claude-local: pin the "diff-only review" trailer so
  # a future regression that accidentally drops it for notion-only would be
  # visible to CI (#144 round-2 review).
  assert_output --partial "diff-only review"
}

@test "claude-local task-reviewer: PR by number opens review tab" {
  AW_IMPL=claude-local run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "new-tab --name review-pr42"
  assert_stub_called zellij "/reviewer https://github.com/owner/repo/pull/42"
}

@test "claude-local task-reviewer: --help" {
  AW_IMPL=claude-local run "$TASK_REVIEWER" --help
  assert_success
  assert_output --partial "Usage:"
}

@test "claude-local task-reviewer: defaults ANTHROPIC_MODEL to claude-sonnet-5-5 (#259)" {
  AW_IMPL=claude-local run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "ANTHROPIC_MODEL=claude-sonnet-5-5 "
}

# #144: local loadout must accept a local task slug as opaque 2nd-arg.
@test "claude-local task-reviewer: passes local task slug through to /reviewer (#144)" {
  AW_IMPL=claude-local run "$TASK_REVIEWER" 42 042-add-login
  assert_success
  assert_stub_called zellij "/reviewer https://github.com/owner/repo/pull/42 042-add-login"
}

@test "claude-local task-reviewer: ignores GitHub Closes/Fixes in PR body — diff-only without 2nd arg (#144)" {
  export GH_STUB_PR_BODY="Resolves #38"
  AW_IMPL=claude-local run "$TASK_REVIEWER" 42
  assert_success
  run grep -F "/reviewer https://github.com/owner/repo/pull/42 https" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

@test "claude-local task-reviewer: emits 'GitHub-only' advisory when no 2nd arg (#144)" {
  AW_IMPL=claude-local run "$TASK_REVIEWER" 42
  assert_success
  assert_output --partial "No spec identifier passed"
  assert_output --partial "auto-detect is GitHub-only"
  # Mirror claude-jira / claude-notion: pin the "diff-only review" trailer
  # so a future regression that drops it for local-only would be visible
  # to CI (#144 round-3 review — missed in round-1 when the assertion was
  # added to claude-jira / claude-notion).
  assert_output --partial "diff-only review"
}

# #144: claude-gh path stays green — the advisory copy is GitHub-flavored, not
# the non-gh "auto-detect is GitHub-only" one (regression for the gh branch).
@test "claude-gh task-reviewer: 'no spec issue' advisory keeps the original GitHub-flavored copy (#144 regression)" {
  export GH_STUB_PR_BODY="Just some prose, no spec link."
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_output --partial "No spec issue associated"
  assert_output --partial "no Closes/Fixes in body"
  # Must not regress to the non-gh advisory.
  refute_output --partial "auto-detect is GitHub-only"
}

# ---------------------------------------------------------------------------
# kiro variant
# ---------------------------------------------------------------------------

@test "kiro task-reviewer: PR by number opens review tab + kiro chat" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "new-tab --name review-pr42"
  assert_stub_called zellij "kiro-cli chat --agent reviewer"
  assert_stub_called zellij "Review PR https://github.com/owner/repo/pull/42"
}

# The reviewer's own task-done closes its tab, which leaves kiro's backend
# running unless something reaps it (#388).
@test "kiro task-reviewer: runs the reviewer under agent-supervise (#388)" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "/bin/agent-supervise kiro-cli chat --agent reviewer"
}

@test "kiro task-reviewer: defaults to Sonnet 5.5, in kiro's dotted spelling (#259)" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "kiro-cli chat --agent reviewer --model claude-sonnet-5.5 "
}

@test "kiro task-reviewer: --model overrides default" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42 --model claude-opus-4.6
  assert_success
  assert_stub_called zellij "--model claude-opus-4.6"
  run grep -F -- "claude-sonnet-5.5" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

@test "kiro task-reviewer: --trust-all-tools is the default (idempotent with explicit --trust-all)" {
  # Like claude's --auto-by-default (#139), kiro defaults to trust-all-tools.
  # Reviewer's authority boundaries rule out anything destructive.
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "--trust-all-tools"
}

@test "kiro task-reviewer: explicit --trust-all stays trust-all" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42 --trust-all
  assert_success
  assert_stub_called zellij "--trust-all-tools"
}

@test "kiro task-reviewer: auto-submit is on by default (TASK_FORCE_AUTO_SUBMIT=1)" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "TASK_FORCE_AUTO_SUBMIT=1"
}

# kiro-gh's own copy coupled auto-submit to trust-all, so the supervised review
# was the one whose PM pings stalled on an Enter (#146, the #246 shape).
@test "kiro task-reviewer: --no-trust-all keeps auto-submit on (#146)" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42 --no-trust-all
  assert_success
  assert_stub_called zellij "TASK_FORCE_AUTO_SUBMIT=1"
  run grep -F "TASK_FORCE_AUTO_SUBMIT=0" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

@test "kiro task-reviewer: --no-auto-submit injects TASK_FORCE_AUTO_SUBMIT=0 and keeps trust-all (#146)" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42 --no-auto-submit
  assert_success
  assert_stub_called zellij "TASK_FORCE_AUTO_SUBMIT=0"
  assert_stub_called zellij "--trust-all-tools"
  run grep -F "TASK_FORCE_AUTO_SUBMIT=1" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

@test "kiro task-reviewer: TASK_WORK_TRUST_ALL=0 opts out of trust-all" {
  TASK_WORK_TRUST_ALL=0 AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42
  assert_success
  run grep -F "trust-all-tools" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

@test "kiro task-reviewer: --no-trust-all drops back to interactive trust" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42 --no-trust-all
  assert_success
  run grep -F "trust-all-tools" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

# A reviewer is trust-all by default, so it is the launch kiro-cli's startup
# gates hit first: the trust-all confirmation and the classic UI's dialog both
# hold the positional "Review PR …" turn in a tab nobody types in (#157).
@test "kiro task-reviewer: pins --tui ahead of the prompt when kiro-cli accepts it (#157)" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "--trust-all-tools --tui \"Review PR https://github.com/owner/repo/pull/42"
  : > "$STUB_CALLS_DIR/zellij.calls"
  STUB_KIRO_NO_TUI=1 AW_IMPL=kiro-gh run "$TASK_REVIEWER" 43
  assert_success
  assert_stub_called zellij "kiro-cli chat --agent reviewer"
  run grep -F -- "--tui" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

# A review worktree is as new to kiro's V3 engine as a worker's (#378).
@test "kiro task-reviewer: passes --trust-workspace when kiro-cli lists it, unless opted out (#378)" {
  STUB_KIRO_TRUST_WORKSPACE=1 AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "--trust-all-tools --tui --trust-workspace \"Review PR https://github.com/owner/repo/pull/42"
  : > "$STUB_CALLS_DIR/zellij.calls"
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 43
  assert_success
  assert_stub_called zellij "kiro-cli chat --agent reviewer"
  run grep -F -- "--trust-workspace" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
  : > "$STUB_CALLS_DIR/zellij.calls"
  STUB_KIRO_TRUST_WORKSPACE=1 TASK_WORK_NO_TRUST_WORKSPACE=1 AW_IMPL=kiro-gh run "$TASK_REVIEWER" 44
  assert_success
  assert_stub_called zellij "kiro-cli chat --agent reviewer"
  run grep -F -- "--trust-workspace" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

@test "claude task-reviewer: no --trust-workspace, whatever kiro-cli lists (#378)" {
  STUB_KIRO_TRUST_WORKSPACE=1 AW_IMPL=claude-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "/reviewer"
  run grep -F -- "--trust-workspace" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

@test "kiro task-reviewer: warns about kiro's trust-all confirmation unless disabled (#157)" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_output --partial "the reviewer will stop at that confirmation"
  STUB_KIRO_TRUST_CONFIRM_DISABLED=true AW_IMPL=kiro-gh run "$TASK_REVIEWER" 43
  assert_success
  refute_output --partial "trust-all confirmation"
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 44 --no-trust-all
  assert_success
  refute_output --partial "trust-all confirmation"
}

# The V3 upgrade dialog holds the "Review PR …" turn too (#257), trust-all or not.
@test "kiro task-reviewer: warns about the V3 upgrade dialog on V3 with the setting unset (#257)" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42
  assert_success
  refute_output --partial "chat.enableAutoAgentUpgrade"
  STUB_KIRO_ENGINE=v3 AW_IMPL=kiro-gh run "$TASK_REVIEWER" 43 --no-trust-all
  assert_success
  assert_output --partial "the reviewer on its V3 engine and chat.enableAutoAgentUpgrade is"
  STUB_KIRO_ENGINE=v3 STUB_KIRO_AUTO_UPGRADE=false AW_IMPL=kiro-gh run "$TASK_REVIEWER" 44
  assert_success
  refute_output --partial "chat.enableAutoAgentUpgrade"
}

@test "kiro task-reviewer: warns on V3 when the reviewer config's hooks are object-shaped (#370)" {
  printf '%s\n' '{"name":"reviewer","hooks":{"agentSpawn":[{"command":"radio register --role x"}]}}' \
    > "$MAIN_REPO/.kiro/agents/reviewer.json"
  STUB_KIRO_ENGINE=v3 STUB_KIRO_AUTO_UPGRADE=true AW_IMPL=kiro-gh run "$TASK_REVIEWER" 45
  assert_success
  assert_output --partial "reviewer.json still has task-init's object-shaped"
  assert_output --partial "while the reviewer runs"
  STUB_KIRO_ENGINE=v2 STUB_KIRO_AUTO_UPGRADE=true AW_IMPL=kiro-gh run "$TASK_REVIEWER" 46
  assert_success
  refute_output --partial "object-shaped"
}

# The model and the PR URL are spliced into the `bash -ic` payload, so both are
# %q'd as task-work does (#157). Pinned by re-parsing the captured payload the
# way the spawned shell does and reading back the argv kiro-cli would receive:
# a space must not split the model and a `$` must not expand in either value.
@test "kiro task-reviewer: --model and the PR URL survive the bash -ic re-parse (#157)" {
  local model='claude opus $HOME' url='https://github.com/owner/repo/pull/42?x=$HOME&y=`id`"z\\'
  local line payload argv_bin
  GH_STUB_PR_URL="$url" AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42 -m "$model"
  assert_success
  line=$(grep -m1 -F "new-tab --name" "$STUB_CALLS_DIR/zellij.calls")
  payload="${line#*-- bash -ic }"
  argv_bin=$(mktemp -d)
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" > "%s/argv"\n' "$argv_bin" > "$argv_bin/kiro-cli"
  chmod +x "$argv_bin/kiro-cli"
  PATH="$argv_bin:$PATH" bash -c "$payload"
  run cat "$argv_bin/argv"
  rm -rf "$argv_bin"
  assert_line --index 3 -- "--model"
  assert_line --index 4 "$model"
  assert_line "Review PR $url"
}

# --no-launch starts no kiro-cli, so there is no first turn for the gate to
# hold, and you are the one typing in that tab.
@test "kiro task-reviewer: --no-launch does not warn about the trust-all gate (#157)" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42 --no-launch
  assert_success
  assert_output --partial "kiro NOT launched"
  refute_output --partial "trust-all confirmation"
  [[ ! -e "$STUB_CALLS_DIR/kiro-cli.settings-cwd" ]]
}

@test "kiro task-reviewer: --no-launch opens tab without kiro-cli" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42 --no-launch
  assert_success
  assert_output --partial "kiro NOT launched"
  run grep -F "kiro-cli " "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

@test "kiro task-reviewer: PR not found errors" {
  unset GH_STUB_PR_URL
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42
  assert_failure
  assert_output --partial "PR #42 not found"
}

@test "kiro task-reviewer: --help" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" --help
  assert_success
  assert_output --partial "Usage:"
}

@test "kiro task-reviewer: explicit issue passes through to kiro prompt" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42 38
  assert_success
  assert_stub_called zellij "against spec issue https://github.com/owner/repo/issues/38"
}

@test "kiro task-reviewer: an explicit issue URL reaches the prompt verbatim" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42 "https://github.com/owner/repo/issues/77"
  assert_success
  assert_stub_called zellij "against spec issue https://github.com/owner/repo/issues/77"
}

@test "kiro task-reviewer: spec auto-detected from the PR body's Closes #N" {
  export GH_STUB_PR_BODY="Closes #55"
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "against spec issue https://github.com/owner/repo/issues/55"
  assert_output --partial "issue: 55"
}

@test "kiro task-reviewer: no spec anywhere is a diff-only review" {
  export GH_STUB_PR_BODY="Just some prose."
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_output --partial "No spec issue associated"
  run grep -F "against spec" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

# gh's spec resolution is gh.sh's, shared with claude-gh (#239): a non-GitHub
# identifier is refused on kiro-gh exactly as on claude-gh.
@test "kiro task-reviewer: a non-GitHub spec id is refused, as on claude-gh" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42 PROJ-123
  assert_failure
  assert_output --partial "could not parse issue number from 'PROJ-123'"
  assert [ ! -d "$WORKTREE_BASE/review-pr42" ]
}

# kiro-notion and kiro-local ship a reviewer agent since #320; before it they
# refused. The spec is the tracker's own identifier, passed as the second arg:
# no Closes #N auto-detect off GitHub.
@test "kiro-notion task-reviewer: launches the kiro reviewer with the Notion page URL (#320)" {
  local notion_url="https://www.notion.so/myws/Spec-Page-1234abcd"
  AW_IMPL=kiro-notion run "$TASK_REVIEWER" 42 "$notion_url"
  assert_success
  assert [ -d "$WORKTREE_BASE/review-pr42" ]
  assert_stub_called zellij "kiro-cli chat --agent reviewer --model claude-sonnet-5.5 "
  assert_stub_called zellij "Review PR https://github.com/owner/repo/pull/42 against spec $notion_url"
}

@test "kiro-local task-reviewer: launches the kiro reviewer with the task slug (#320)" {
  AW_IMPL=kiro-local run "$TASK_REVIEWER" 42 042-add-login
  assert_success
  assert [ -d "$WORKTREE_BASE/review-pr42" ]
  assert_stub_called zellij "kiro-cli chat --agent reviewer --model claude-sonnet-5.5 "
  assert_stub_called zellij "Review PR https://github.com/owner/repo/pull/42 against spec 042-add-login"
}

@test "kiro-notion task-reviewer: a GitHub Closes #N is not its spec — diff-only (#320)" {
  export GH_STUB_PR_BODY="Closes #38"
  AW_IMPL=kiro-notion run "$TASK_REVIEWER" 42
  assert_success
  assert_output --partial "auto-detect is GitHub-only"
  assert_stub_called zellij "kiro-cli chat --agent reviewer"
  run grep -F "against spec" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

@test "kiro-local task-reviewer: a GitHub Closes #N is not its spec — diff-only (#320)" {
  export GH_STUB_PR_BODY="Closes #38"
  AW_IMPL=kiro-local run "$TASK_REVIEWER" 42
  assert_success
  assert_output --partial "auto-detect is GitHub-only"
  assert_stub_called zellij "kiro-cli chat --agent reviewer"
  run grep -F "against spec" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

# The guard is keyed on the shipped file, not an impl list, so a kiro loadout
# without one still refuses. No shipped loadout lacks one now: prove it on a
# copy of the tree with the agent taken out.
@test "kiro task-reviewer: a loadout that ships no reviewer.json is refused (#320)" {
  local root="$BATS_TEST_TMPDIR/aw-root"
  mkdir -p "$root"
  cp -R "$REPO_ROOT_REAL/bin" "$REPO_ROOT_REAL/lib" "$REPO_ROOT_REAL/kiro-local" "$root/"
  rm "$root/kiro-local/agents/reviewer.json"
  AW_IMPL=kiro-local run "$root/bin/task-reviewer" 42 042-add-login
  assert_failure
  assert_output --partial "task-reviewer is not available for impl 'kiro-local'"
  assert_output --partial "kiro-local/agents/reviewer.json"
  assert [ ! -d "$WORKTREE_BASE/review-pr42" ]
}

@test "kiro task-reviewer: claude-only --no-auto is an unknown flag" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42 --no-auto
  assert_failure
  assert_output --partial "unknown flag '--no-auto'"
}

@test "claude task-reviewer: kiro-only --no-trust-all is an unknown flag" {
  AW_IMPL=claude-gh run "$TASK_REVIEWER" 42 --no-trust-all
  assert_failure
  assert_output --partial "unknown flag '--no-trust-all'"
}

# Folded onto the canonical body (#146), kiro now gets what claude had: the
# worktree-proof role name (#165 RC-2), the repo-scoped PM address, and no
# ANTHROPIC_MODEL, which kiro-cli would ignore.
@test "kiro task-reviewer: radio env carries the PM address and no ANTHROPIC_MODEL" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "TASK_FORCE_ROLE=reviewer-"
  assert_stub_called zellij "TASK_FORCE_PM_ROLE=pm-"
  run grep -F "ANTHROPIC_MODEL" "$STUB_CALLS_DIR/zellij.calls"
  assert_failure
}

@test "kiro task-reviewer: --help names the kiro flags, not claude's" {
  AW_IMPL=kiro-gh run "$TASK_REVIEWER" --help
  assert_success
  assert_output --partial "--no-trust-all"
  assert_output --partial "--no-auto-submit"
  refute_output --partial "(claude)"
  refute_output --partial "ANTHROPIC_MODEL"
}

# ===========================================================================
# Impl routing via workflow-doc auto-detection (no AW_IMPL pin)
# ===========================================================================

@test "top-level task-reviewer: dispatches to claude-gh variant" {
  mkdir -p "$MAIN_REPO/.claude"
  touch "$MAIN_REPO/.claude/gh-workflow.md"
  run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "/reviewer https://github.com/owner/repo/pull/42"
}

@test "top-level task-reviewer: dispatches to kiro-gh variant" {
  mkdir -p "$MAIN_REPO/.kiro/steering"
  touch "$MAIN_REPO/.kiro/steering/gh-workflow.md"
  run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "kiro-cli chat --agent reviewer"
}

@test "top-level task-reviewer: dispatches to claude-jira variant" {
  mkdir -p "$MAIN_REPO/.claude"
  touch "$MAIN_REPO/.claude/jira-workflow.md"
  run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "/reviewer https://github.com/owner/repo/pull/42"
}

@test "top-level task-reviewer: dispatches to claude-notion variant" {
  mkdir -p "$MAIN_REPO/.claude"
  touch "$MAIN_REPO/.claude/notion-workflow.md"
  run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "/reviewer https://github.com/owner/repo/pull/42"
}

@test "top-level task-reviewer: dispatches to claude-local variant" {
  mkdir -p "$MAIN_REPO/.claude"
  touch "$MAIN_REPO/.claude/local-workflow.md"
  run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "/reviewer https://github.com/owner/repo/pull/42"
}

@test "top-level task-reviewer: errors cleanly without a workflow doc" {
  run "$TASK_REVIEWER" 42
  assert_failure
  assert_output --partial "no agentic-workflow impl configured"
}

@test "top-level task-reviewer: dispatches to kiro-notion variant (#320)" {
  mkdir -p "$MAIN_REPO/.kiro/steering"
  touch "$MAIN_REPO/.kiro/steering/notion-workflow.md"
  run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "kiro-cli chat --agent reviewer"
}

@test "top-level task-reviewer: dispatches to kiro-local variant (#320)" {
  mkdir -p "$MAIN_REPO/.kiro/steering"
  touch "$MAIN_REPO/.kiro/steering/local-workflow.md"
  run "$TASK_REVIEWER" 42
  assert_success
  assert_stub_called zellij "kiro-cli chat --agent reviewer"
}

@test "top-level task-reviewer: forwards positional + flags through to loadout" {
  mkdir -p "$MAIN_REPO/.claude"
  touch "$MAIN_REPO/.claude/gh-workflow.md"
  run "$TASK_REVIEWER" 42 38 --auto
  assert_success
  assert_stub_called zellij "/reviewer https://github.com/owner/repo/pull/42 https://github.com/owner/repo/issues/38"
  assert_stub_called zellij "claude --permission-mode auto"
}
