#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "Installing claude-jira scripts..."

# region:install-shared-symlinks
# Shared root scripts. task-init is an impl-dispatching script at the repo
# root (it routes per-project based on which workflow doc is present);
# task-done and task-work resolve the same way but then compose modules out of
# lib/trackers/ (and, for task-work, lib/agents/) instead of exec'ing a
# per-loadout copy (#236, #237);
# task-board, task-pm, radio, task-config, task-remove,
# task-recreate-worker, task-monitor-snapshot, task-monitor-queue,
# task-portfolio and task-director are canonical single copies (#170, #219,
# #220, #230, #238, #273, #275, #411, #413 —
# task-config and task-remove act *across* loadouts, so a per-loadout copy would
# make no sense; task-pm and task-recreate-worker differ by agent only in their
# final launch line).
# Every loadout links task-board even though only the two *-local
# loadouts can render a board: its job on the others is to refuse with a
# message naming the detected loadout, rather than the command being absent
# (#215). This stanza is byte-identical across all seven loadout installers and
# is drift-guarded by tools/check-drift.sh.
mkdir -p ~/.local/bin
ln -sf "$SCRIPT_DIR/../task-init" ~/.local/bin/task-init
echo "  ✓ Script: task-init (shared dispatcher)"; sleep 0.05
ln -sf "$SCRIPT_DIR/../bin/task-work" ~/.local/bin/task-work
echo "  ✓ Script: task-work (canonical + tracker × agent modules)"; sleep 0.05
ln -sf "$SCRIPT_DIR/../bin/task-done" ~/.local/bin/task-done
echo "  ✓ Script: task-done (canonical + tracker modules)"; sleep 0.05
ln -sf "$SCRIPT_DIR/../bin/task-pm" ~/.local/bin/task-pm
echo "  ✓ Script: task-pm (canonical)"; sleep 0.05
ln -sf "$SCRIPT_DIR/../bin/radio" ~/.local/bin/radio
echo "  ✓ Script: radio (PM↔worker mailbox CLI)"; sleep 0.05
ln -sf "$SCRIPT_DIR/../bin/ci-guard" ~/.local/bin/ci-guard
echo "  ✓ Script: ci-guard (commit-msg CI-skip-marker guard)"; sleep 0.05
ln -sf "$SCRIPT_DIR/../bin/task-board" ~/.local/bin/task-board
echo "  ✓ Script: task-board (canonical)"; sleep 0.05
ln -sf "$SCRIPT_DIR/../bin/task-config" ~/.local/bin/task-config
echo "  ✓ Script: task-config (canonical)"; sleep 0.05
ln -sf "$SCRIPT_DIR/../bin/task-remove" ~/.local/bin/task-remove
echo "  ✓ Script: task-remove (canonical)"; sleep 0.05
ln -sf "$SCRIPT_DIR/../bin/task-recreate-worker" ~/.local/bin/task-recreate-worker
echo "  ✓ Script: task-recreate-worker (canonical)"; sleep 0.05
ln -sf "$SCRIPT_DIR/../bin/task-monitor-snapshot" ~/.local/bin/task-monitor-snapshot
echo "  ✓ Script: task-monitor-snapshot (canonical)"; sleep 0.05
ln -sf "$SCRIPT_DIR/../bin/task-monitor-queue" ~/.local/bin/task-monitor-queue
echo "  ✓ Script: task-monitor-queue (canonical)"; sleep 0.05
ln -sf "$SCRIPT_DIR/../bin/task-portfolio" ~/.local/bin/task-portfolio
echo "  ✓ Script: task-portfolio (canonical)"; sleep 0.05
ln -sf "$SCRIPT_DIR/../bin/task-director" ~/.local/bin/task-director
echo "  ✓ Script: task-director (canonical)"; sleep 0.05
# task-monitor is the one compiled command (#277): built here when cargo is on
# PATH, skipped with one line when it is not.
# shellcheck source=lib/monitor-install.sh
source "$SCRIPT_DIR/../lib/monitor-install.sh"
aw_install_monitor "$SCRIPT_DIR/.."
# endregion:install-shared-symlinks
ln -sf "$SCRIPT_DIR/../bin/task-reviewer" ~/.local/bin/task-reviewer
echo "  ✓ Script: task-reviewer (canonical + kiro routing)"; sleep 0.05
# task-watch is claude-jira's alone (#328): it reads Jira through acli.
ln -sf "$SCRIPT_DIR/../bin/task-watch" ~/.local/bin/task-watch
echo "  ✓ Script: task-watch (Jira auto intake)"; sleep 0.05
# task-merge-gate is too (#329): the PM's merge decision for task-watch's tickets.
ln -sf "$SCRIPT_DIR/../bin/task-merge-gate" ~/.local/bin/task-merge-gate
echo "  ✓ Script: task-merge-gate (auto-merge gate)"; sleep 0.05

# shellcheck disable=SC2016  # literal string written to shell RC; $HOME must not expand here
PATH_LINE='export PATH="$HOME/.local/bin:$PATH"'
MARKER='# added by claude-jira install.sh'

if [[ ":$PATH:" == *":$HOME/.local/bin:"* ]]; then
  echo "  ✓ ~/.local/bin already on PATH"
else
  case "${SHELL:-}" in
    */zsh)  rc="$HOME/.zshrc" ;;
    */bash) rc="$HOME/.bashrc" ;;
    *)      rc="$HOME/.profile" ;;
  esac
  if [[ -f "$rc" ]] && grep -qF "$MARKER" "$rc"; then
    echo "  ✓ PATH already configured in $rc"
  else
    printf '\n%s\n%s\n' "$MARKER" "$PATH_LINE" >> "$rc"
    echo "  ✓ Added ~/.local/bin to PATH in $rc"
    echo "    Run: source $rc   (or open a new terminal)"
  fi
fi

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
sleep 0.3
echo ""
echo "Done. Next steps:"
echo ""
sleep 0.4
echo "  1. Verify the Atlassian MCP is configured:"
echo "       claude mcp list"
sleep 0.4
echo ""
echo "  2. In your project root, run:"
echo "       task-init claude-jira --site https://your-org.atlassian.net --key PROJ"
echo "     (or run without flags to be prompted interactively)"
sleep 0.4
echo ""
echo "  3. Fill in any remaining details in .claude/jira-workflow.md"
sleep 0.4
echo ""
echo "  4. Start Claude and kick off the PM agent:"
echo "       claude"
echo "     then type /pm"
echo ""
