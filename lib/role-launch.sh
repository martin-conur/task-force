#!/usr/bin/env bash
# The in-place takeover steps a long-lived role's launcher shares: task-pm
# (pm-<reponame>, #170) and task-director (director-<portfolio>, #413). Each
# runs in the tab the user typed it in, owns one radio address, and replaces
# that address's earlier session. Sourced, not executed; needs
# lib/zellij-tab.sh (aw_radio_log) sourced first.
#
# Exports:
#   aw_role_refuse_if_live <radio> <role> <own-tab-id> <noun> <scope> <retry>
#       fails, explaining, when <role> is live in another tab (#301)
#   aw_role_retire <radio> <role>
#       retires <role>'s earlier session file, so the next register is fresh
#   aw_role_rename_tab <tab-id> <role> <launcher>
#       renames our own tab to <role> by id (#358), or says why it cannot

_aw_role_session() {
  printf '%s/radio/sessions/%s.info' "${TASK_FORCE_HOME:-$HOME/.task-force}" "$1"
}

_aw_role_field() {
  grep -E "^$2=" "$1" 2>/dev/null | head -1 | cut -d= -f2-
}

# One live session per address (#301). The address is the same whichever
# assistant runs it, so a second one, the other assistant's included, would
# share the one inbox and split its wakes. "Live" is what task-recreate-worker
# means by it: a session file `radio orphans` does not list, so a heartbeat
# under an hour old. A live session in THIS tab is the role being replaced in
# place, the handoff the launcher exists for: kiro has no exit hook, so a kiro
# session quit a minute ago still looks live. An alias session (task-pm --also)
# is no rival. <noun> names the role in the message ("PM"), <scope> what it is
# for ("for this repo"), <retry> the launcher's own command ("task-pm"), which
# the message offers again with --force.
aw_role_refuse_if_live() {
  local radio="$1" role="$2" own_tab="$3" noun="$4" scope="$5" retry="$6"
  local f sessions orphans prev_tab prev_zs prev_agent where hb
  f=$(_aw_role_session "$role")
  [[ -f "$f" ]] || return 0
  [[ -z "$(_aw_role_field "$f" ALIAS)" ]] || return 0
  orphans=$("$radio" orphans 2>/dev/null || true)
  grep -q "^${role}[[:space:]]" <<<"$orphans" && return 0
  prev_tab=$(_aw_role_field "$f" TAB_ID)
  prev_zs=$(_aw_role_field "$f" ZELLIJ_SESSION)
  if [[ -n "$prev_tab" && "$prev_tab" == "$own_tab" \
        && ( -z "$prev_zs" || "$prev_zs" == "${ZELLIJ_SESSION_NAME:-}" ) ]]; then
    return 0
  fi
  sessions=$(dirname "$f")
  prev_agent=$(head -1 "$sessions/$role.agent" 2>/dev/null || true)
  [[ -n "$prev_agent" ]] || prev_agent=$(_aw_role_field "$f" AGENT)
  where="tab_id=${prev_tab:-none}"
  [[ -n "$prev_zs" ]] && where+=" in zellij session $prev_zs"
  hb=$(_aw_role_field "$f" LAST_HEARTBEAT)
  {
    echo "Error: $role is already live on ${prev_agent:-an unknown agent} — refusing to start a second $noun $scope."
    echo "       Its session file has a heartbeat newer than 1h (${hb:-none}, $where), and that is not this tab."
    echo "       Two ${noun}s on one address split one inbox's wakes between them."
    echo ""
    echo "       Close that $noun first, then run $retry again. If it is really gone:"
    echo "         radio orphans          # what radio thinks is dead"
    echo "         $retry --force"
  } >&2
  return 1
}

# The session this one replaces is gone, or is being replaced in this tab, or
# --force said so: retire its session file now, so the new register is a fresh
# start. Only a fresh register prints the offline backlog and the start digest
# (#168, #301), and a kiro session leaves its file behind when it quits. The
# inbox, the mailbox and the sidecars are untouched. An alias is left alone.
aw_role_retire() {
  local radio="$1" role="$2" f
  f=$(_aw_role_session "$role")
  [[ -f "$f" && -z "$(_aw_role_field "$f" ALIAS)" ]] || return 0
  TASK_FORCE_ROLE="$role" "$radio" unregister --manual </dev/null >/dev/null 2>&1 || true
}

# Rename our own tab by id (#358). A bare `rename-tab` renames the focused tab,
# which by now may be another one, and radio would then wake that tab as this
# role. When our tab cannot be resolved, skip: never the focused tab. Outside
# zellij, nothing.
aw_role_rename_tab() {
  local tab_id="$1" role="$2" launcher="$3" why
  [[ -n "${ZELLIJ:-}" ]] || return 0
  if [[ -n "$tab_id" ]]; then
    zellij action rename-tab-by-id "$tab_id" "$role" >/dev/null 2>&1 || true
    return 0
  fi
  if [[ -z "${ZELLIJ_PANE_ID:-}" ]]; then
    why="ZELLIJ_PANE_ID is unset"
  elif ! command -v jq >/dev/null 2>&1; then
    why="jq is not on PATH"
  else
    why="pane ${ZELLIJ_PANE_ID} is not in zellij's pane list"
  fi
  echo "⚠ Not renaming this tab to $role: could not tell which tab is ours ($why). Rename it by hand (logged, grep 'tab-rename:')." >&2
  aw_radio_log "$(printf 'tab-rename: %s skipped role=%s reason=%s' "$launcher" "$role" "$why")"
}
