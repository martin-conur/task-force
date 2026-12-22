#!/usr/bin/env bats
# Per-loadout install.sh symlink coverage. Asserts that running each loadout's
# install.sh creates the expected symlinks under ~/.local/bin (with $HOME
# pointed at a tempdir so the real ~/.local/bin is not touched).

bats_load_library bats-support
bats_load_library bats-assert

load helpers/common

setup() {
  FAKE_HOME=$(mktemp -d)
  export HOME="$FAKE_HOME"
  # Every installer builds task-monitor when cargo is on PATH (#277). A stub
  # stands in for it so no test here runs a real release build; see
  # stub_cargo for what it reports.
  STUB_BIN="$FAKE_HOME/stub-bin"
  mkdir -p "$STUB_BIN"
  stub_cargo "$REPO_ROOT_REAL/bin/radio"
  export PATH="$STUB_BIN:$PATH"
}

# Write a fake `cargo` that logs its argv to $FAKE_HOME/cargo.args and answers
# the way `cargo build --message-format=json-render-diagnostics` does: one
# compiler-artifact line naming $1 as the built executable. The default points
# at an executable already in the checkout, so the build is never faked into
# the real monitor/target. With $1 = "fail" it prints nothing and exits 101.
stub_cargo() {
  local exe="$1"
  if [[ "$exe" == fail ]]; then
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" > "%s/cargo.args"\necho "error: could not compile" >&2\nexit 101\n' \
      "$FAKE_HOME" > "$STUB_BIN/cargo"
  else
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" > "%s/cargo.args"\necho '"'"'{"reason":"compiler-artifact","executable":"%s","fresh":true}'"'"'\necho '"'"'{"reason":"build-finished","success":true}'"'"'\n' \
      "$FAKE_HOME" "$exe" > "$STUB_BIN/cargo"
  fi
  chmod +x "$STUB_BIN/cargo"
}

# $PATH minus every directory holding a `cargo`, the stub's included.
path_without_cargo() {
  local dir out=""
  local IFS=:
  for dir in $PATH; do
    [[ -x "$dir/cargo" ]] && continue
    out="${out:+$out:}$dir"
  done
  printf '%s' "$out"
}

teardown() {
  [[ -z "${FAKE_HOME:-}" ]] || rm -rf "$FAKE_HOME"
}

@test "claude-gh install symlinks task-pm and radio into ~/.local/bin" {
  bash "$REPO_ROOT_REAL/claude-gh/install.sh" >/dev/null
  assert [ -L "$HOME/.local/bin/task-pm" ]
  assert [ -L "$HOME/.local/bin/radio" ]
  # And the existing dispatchers are still there.
  assert [ -L "$HOME/.local/bin/task-work" ]
  assert [ -L "$HOME/.local/bin/task-done" ]
}

# The shared stanza is drift-guarded, so one loadout per agent proves all seven.
@test "install symlinks task-monitor-snapshot to the canonical root bin (#273)" {
  local impl target
  for impl in claude-gh kiro-local; do
    bash "$REPO_ROOT_REAL/$impl/install.sh" >/dev/null
    assert [ -L "$HOME/.local/bin/task-monitor-snapshot" ]
    target=$(cd "$(dirname "$(readlink "$HOME/.local/bin/task-monitor-snapshot")")" && pwd -P)
    assert_equal "$target" "$(cd "$REPO_ROOT_REAL/bin" && pwd -P)"
    rm -f "$HOME/.local/bin/task-monitor-snapshot"
  done
}

@test "install symlinks task-monitor-queue to the canonical root bin (#275)" {
  local impl target
  for impl in claude-gh kiro-local; do
    bash "$REPO_ROOT_REAL/$impl/install.sh" >/dev/null
    assert [ -L "$HOME/.local/bin/task-monitor-queue" ]
    target=$(cd "$(dirname "$(readlink "$HOME/.local/bin/task-monitor-queue")")" && pwd -P)
    assert_equal "$target" "$(cd "$REPO_ROOT_REAL/bin" && pwd -P)"
    rm -f "$HOME/.local/bin/task-monitor-queue"
  done
}

@test "install symlinks task-portfolio to the canonical root bin (#411)" {
  local impl target
  for impl in claude-gh kiro-local; do
    bash "$REPO_ROOT_REAL/$impl/install.sh" >/dev/null
    assert [ -L "$HOME/.local/bin/task-portfolio" ]
    target=$(cd "$(dirname "$(readlink "$HOME/.local/bin/task-portfolio")")" && pwd -P)
    assert_equal "$target" "$(cd "$REPO_ROOT_REAL/bin" && pwd -P)"
    rm -f "$HOME/.local/bin/task-portfolio"
  done
}

@test "install symlinks task-director to the canonical root bin (#413)" {
  local impl target
  for impl in claude-gh kiro-local; do
    bash "$REPO_ROOT_REAL/$impl/install.sh" >/dev/null
    assert [ -L "$HOME/.local/bin/task-director" ]
    target=$(cd "$(dirname "$(readlink "$HOME/.local/bin/task-director")")" && pwd -P)
    assert_equal "$target" "$(cd "$REPO_ROOT_REAL/bin" && pwd -P)"
    rm -f "$HOME/.local/bin/task-director"
  done
}

@test "kiro-gh install symlinks task-pm and radio into ~/.local/bin" {
  bash "$REPO_ROOT_REAL/kiro-gh/install.sh" >/dev/null
  assert [ -L "$HOME/.local/bin/task-pm" ]
  assert [ -L "$HOME/.local/bin/radio" ]
}

@test "claude-local install symlinks task-pm and radio into ~/.local/bin" {
  bash "$REPO_ROOT_REAL/claude-local/install.sh" >/dev/null
  assert [ -L "$HOME/.local/bin/task-pm" ]
  assert [ -L "$HOME/.local/bin/radio" ]
  assert [ -L "$HOME/.local/bin/task-board" ]
}

@test "radio symlink target is the canonical root bin/radio" {
  bash "$REPO_ROOT_REAL/claude-gh/install.sh" >/dev/null
  local target resolved
  target=$(readlink "$HOME/.local/bin/radio")
  # The installer links $SCRIPT_DIR/../bin/radio — resolve the ../ and pin
  # the physical path to the single canonical copy (#170).
  resolved=$(cd "$(dirname "$target")" && pwd)/$(basename "$target")
  [[ "$resolved" == "$REPO_ROOT_REAL/bin/radio" ]]
}

# Resolve a ~/.local/bin symlink to its physical target path.
resolve_link() {
  local target
  target=$(readlink "$HOME/.local/bin/$1")
  echo "$(cd "$(dirname "$target")" && pwd)/$(basename "$target")"
}

@test "all 7 installers: shared symlinks resolve to the canonical root copies" {
  # Every loadout must land radio / task-pm (and, where shipped, task-reviewer)
  # on the same root binaries — the exact regression class the #170
  # consolidation exists to prevent. Each installer runs against a clean
  # ~/.local/bin so a previous loadout's links can't mask a broken target.
  local impls=(claude-gh claude-jira claude-local claude-notion kiro-gh kiro-local kiro-notion)
  for impl in "${impls[@]}"; do
    rm -rf "$HOME/.local/bin"
    bash "$REPO_ROOT_REAL/$impl/install.sh" >/dev/null

    for cmd in task-init task-work task-done task-board task-config task-remove task-recreate-worker task-pm radio ci-guard; do
      [ -L "$HOME/.local/bin/$cmd" ] || { echo "$impl: $cmd symlink missing"; return 1; }
      [ -e "$HOME/.local/bin/$cmd" ] || { echo "$impl: $cmd symlink dangling"; return 1; }
    done
    [ "$(resolve_link radio)" = "$REPO_ROOT_REAL/bin/radio" ] \
      || { echo "$impl: radio resolves to $(resolve_link radio)"; return 1; }
    [ "$(resolve_link task-pm)" = "$REPO_ROOT_REAL/bin/task-pm" ] \
      || { echo "$impl: task-pm resolves to $(resolve_link task-pm)"; return 1; }
    # task-board is linked by every loadout even though only the two *-local
    # ones can render a board (#215): the root copy refuses on the others with
    # a message naming the loadout, which beats "command not found". Before
    # this, only claude-local / kiro-local linked it — straight at their own
    # copy, so installing both made the last one win.
    [ "$(resolve_link task-board)" = "$REPO_ROOT_REAL/bin/task-board" ] \
      || { echo "$impl: task-board resolves to $(resolve_link task-board)"; return 1; }
    # ci-guard is the commit-msg marker guard (#194) — the hook task-work
    # installs execs it off PATH, so a missing link silently disarms it.
    [ "$(resolve_link ci-guard)" = "$REPO_ROOT_REAL/bin/ci-guard" ] \
      || { echo "$impl: ci-guard resolves to $(resolve_link ci-guard)"; return 1; }
    # task-config is canonical rather than dispatching (#219): it acts *across*
    # loadouts and has to keep working when detection is ambiguous, so there is
    # no per-loadout copy for a link to point at by mistake.
    [ "$(resolve_link task-config)" = "$REPO_ROOT_REAL/bin/task-config" ] \
      || { echo "$impl: task-config resolves to $(resolve_link task-config)"; return 1; }
    # task-remove is canonical for the same reason (#220) — it wraps the same
    # cross-loadout removal engine task-config set uses.
    [ "$(resolve_link task-remove)" = "$REPO_ROOT_REAL/bin/task-remove" ] \
      || { echo "$impl: task-remove resolves to $(resolve_link task-remove)"; return 1; }
    # task-recreate-worker is canonical for the same reason as task-pm (#230):
    # only its final launch line differs by agent, and a worker recovered through
    # a per-loadout copy would be one more place for the radio env to drift.
    [ "$(resolve_link task-recreate-worker)" = "$REPO_ROOT_REAL/bin/task-recreate-worker" ] \
      || { echo "$impl: task-recreate-worker resolves to $(resolve_link task-recreate-worker)"; return 1; }

    case "$impl" in
      claude-*|kiro-gh)
        [ -e "$HOME/.local/bin/task-reviewer" ] || { echo "$impl: task-reviewer missing/dangling"; return 1; }
        [ "$(resolve_link task-reviewer)" = "$REPO_ROOT_REAL/bin/task-reviewer" ] \
          || { echo "$impl: task-reviewer resolves to $(resolve_link task-reviewer)"; return 1; }
        ;;
      *)
        # kiro-local / kiro-notion ship no reviewer agent yet.
        [ ! -e "$HOME/.local/bin/task-reviewer" ] || { echo "$impl: unexpected task-reviewer"; return 1; }
        ;;
    esac
    # task-watch (#328) and task-merge-gate (#329) are claude-jira's alone.
    local cmd
    for cmd in task-watch task-merge-gate; do
      if [[ "$impl" == claude-jira ]]; then
        [ "$(resolve_link "$cmd")" = "$REPO_ROOT_REAL/bin/$cmd" ] \
          || { echo "$impl: $cmd resolves to $(resolve_link "$cmd")"; return 1; }
      else
        [ ! -e "$HOME/.local/bin/$cmd" ] || { echo "$impl: unexpected $cmd"; return 1; }
      fi
    done
  done
}

# task-monitor (#277). The stanza is drift-guarded, so one loadout per agent
# proves all seven, as for task-monitor-snapshot above.
@test "install builds task-monitor with cargo and links the executable cargo reports (#277)" {
  local impl
  for impl in claude-gh kiro-local; do
    rm -rf "$HOME/.local/bin" "$FAKE_HOME/cargo.args"
    run bash "$REPO_ROOT_REAL/$impl/install.sh"
    assert_success
    assert_output --partial "✓ Binary: task-monitor"
    assert_equal "$(cat "$FAKE_HOME/cargo.args")" \
      "build --release --locked --quiet --message-format=json-render-diagnostics --manifest-path $REPO_ROOT_REAL/monitor/Cargo.toml"
    assert [ -L "$HOME/.local/bin/task-monitor" ]
    assert_equal "$(readlink "$HOME/.local/bin/task-monitor")" "$REPO_ROOT_REAL/bin/radio"
    refute_output --partial "TASK_MONITOR_SNAPSHOT"
  done
}

@test "install without cargo skips task-monitor in one line and still links the bash commands (#277)" {
  local impl
  for impl in claude-gh kiro-local; do
    rm -rf "$HOME/.local/bin"
    PATH=$(path_without_cargo) run bash "$REPO_ROOT_REAL/$impl/install.sh"
    assert_success
    assert_equal "$(grep -c 'task-monitor (' <<<"$output" | tr -d ' ')" "1"
    assert_line --partial "Skipped: task-monitor (no cargo on PATH; install Rust >= 1.88 from https://rustup.rs"
    assert [ ! -e "$HOME/.local/bin/task-monitor" ]
    assert [ ! -L "$HOME/.local/bin/task-monitor" ]
    assert [ ! -e "$FAKE_HOME/cargo.args" ]
    assert [ -L "$HOME/.local/bin/task-monitor-snapshot" ]
    assert [ -L "$HOME/.local/bin/task-monitor-queue" ]
  done
}

@test "a failed task-monitor build warns, links nothing and does not fail the install (#277)" {
  stub_cargo fail
  run bash "$REPO_ROOT_REAL/claude-gh/install.sh"
  assert_success
  assert_output --partial "task-monitor build failed; not linked. Retry with: cargo build --release --locked --manifest-path"
  assert [ ! -L "$HOME/.local/bin/task-monitor" ]
  # The rest of the install ran past it.
  assert [ -L "$HOME/.local/bin/task-monitor-snapshot" ]
  assert [ -L "$HOME/.local/bin/task-reviewer" ]
  assert_output --partial "Done. Next steps:"
}

@test "a cargo-reported executable that is not there is a failed build, not a dangling link (#277)" {
  stub_cargo "$FAKE_HOME/nowhere/task-monitor"
  run bash "$REPO_ROOT_REAL/claude-gh/install.sh"
  assert_success
  assert_output --partial "task-monitor build failed"
  assert [ ! -L "$HOME/.local/bin/task-monitor" ]
}

@test "task-monitor built outside the checkout is linked with a TASK_MONITOR_SNAPSHOT hint (#277)" {
  # A CARGO_TARGET_DIR elsewhere: the binary can no longer find
  # bin/task-monitor-snapshot beside its canonical path.
  mkdir -p "$FAKE_HOME/target/release"
  printf '#!/bin/sh\n' > "$FAKE_HOME/target/release/task-monitor"
  chmod +x "$FAKE_HOME/target/release/task-monitor"
  stub_cargo "$FAKE_HOME/target/release/task-monitor"
  run bash "$REPO_ROOT_REAL/claude-gh/install.sh"
  assert_success
  assert_equal "$(readlink "$HOME/.local/bin/task-monitor")" "$FAKE_HOME/target/release/task-monitor"
  assert_output --partial "export TASK_MONITOR_SNAPSHOT=$REPO_ROOT_REAL/bin/task-monitor-snapshot"
}
