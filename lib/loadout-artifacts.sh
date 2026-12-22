#!/usr/bin/env bash
# Enumerate — and remove — the artifacts one loadout owns inside a repo (#219).
#
# This file is meant to be sourced, not executed.
#
# Two consumers by design: `bin/task-config set`, which cannot switch a repo
# between loadouts without first taking the old one out (leave one file behind
# and every dispatcher starts refusing with a multi-match error), and
# `task-remove` (#220), which is the same removal with no install after it.
#
# The governing rule is the inverse of task-init's idempotent merge (#183,
# #212): task-init adds its entries to files that may be the user's, so removal
# takes *only* its entries back out and deletes a file only when nothing else
# was in it. Concretely — a CLAUDE.md with the user's own instructions survives
# with just the `@.claude/<t>-workflow.md` import gone; a settings.json carrying
# the user's own Stop hook survives with just the radio hooks gone; a .gitignore
# loses only the `.git/task-force/` entry; and a tasks/ directory holding a real
# backlog keeps it.
#
# The role files need the same care, and this is the likeliest place in a switch
# to destroy work. task-init installs `.claude/commands/<role>.md` and
# `.kiro/agents/<role>.json` through install_file, whose `keep` / `prompt`
# policies let an existing file survive a re-run — and on kiro it then merges the
# radio hooks *into* that kept file (#218/#222), so an agent config can be the
# user's work carrying our entries. So removal never deletes a role file it
# cannot prove is task-init's own: it compares the installed file against the
# copy that shipped (on kiro, after stripping the radio hooks back out, which is
# the exact mirror of the install merge's `startswith("radio ")` guard), deletes
# only on a match, and otherwise keeps the file and says so.
#
# The workflow doc is the one file that must go regardless — it is the detection
# key, and leaving it is the multi-match state this all exists to avoid. When it
# carries repo-specific sections below the managed-region end marker (#183), it
# is copied to <doc>.bak first, the same way task-init's own adoption path does.
#
# Every function is safe to call for a loadout that was never installed here:
# enumeration reports only what is actually on disk.
#
# The keep-bias has one documented escape hatch, added for #220. Setting
# LA_PURGE=1 makes the walk delete what it would otherwise keep and report: a
# role file that no longer matches the shipped copy, the <doc>.bak (both the one
# this run would have written and any left by an earlier one), and the tasks/
# backlog. It exists because `task-remove`'s second use case — stripping
# task-force out of a repo that does not use it, before opening a PR — turns
# "kept, and reported" from a courtesy into a file the upstream maintainer reads
# in the diff. It is deliberately not the default, and `task-remove` only offers
# it *after* printing the list, so the safety comes from the user having seen
# what goes rather than from the tool guessing. It also fires on a merely stale
# install (a repo set up from an older checkout has role files that no longer
# byte-match), which is the case the keep-bias cannot distinguish from a real
# customization and this flag lets the user resolve.
#
# Exports:
#   la_assistant <loadout>            -> claude | kiro
#   la_tracker <loadout>              -> gh | jira | notion | local
#   la_workflow_doc <root> <loadout>  -> the detection key's path
#   la_owned_paths <root> <loadout>   -> existing task-init-written files, repo-relative
#                                        (inventory only — #220's task-remove asks
#                                        this without removing anything)
#   la_sync_paths <root> <loadout>    -> what a new worktree copies from the main
#                                        checkout (#393): owned + edited files
#   la_seeded_allow <loadout>         -> the permission literals task-init seeds
#   la_plan <root> <loadout>          -> what removal would do; touches nothing
#   la_remove <root> <loadout>        -> does it, printing the same lines
#   la_ci_guard_plan <root>           -> what the commit-msg guard's removal would do
#   la_ci_guard_remove <root>         -> does it (#194's hook, task-work-installed,
#                                        so it is task-remove's business and not a
#                                        loadout switch's)
#
# Honours: LA_PURGE=1 (see above)
#          LA_REMOVING="<loadout> ..." — every loadout this run removes, in order
#          (see _la_shared_owner)

_LA_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The task-force checkout, one level up from lib/. Removal needs it to compare an
# installed role file against the copy that shipped — see _la_role_disposition.
LA_AW_ROOT="$(dirname "$_LA_LIB_DIR")"
# shellcheck source=lib/detect-impl.sh
. "$_LA_LIB_DIR/detect-impl.sh"
# For MANAGED_END / managed_markers_present / _managed_tail_stub /
# _managed_backup_path — removal reads the same boundary task-init writes, so the
# "everything below the end marker is yours" promise (#183) survives a switch.
# shellcheck source=lib/managed-region.sh
. "$_LA_LIB_DIR/managed-region.sh"
# For AW_CI_GUARD_HOOK_MARKER / aw_ci_guard_hooks_dir — removal of the commit-msg
# guard has to look where git will actually look (core.hooksPath, and the shared
# common dir every worktree of a repo points at), which is the same question the
# installer answers. Sourcing the installer's own lib rather than restating it
# keeps the two from disagreeing about which file is even in play.
# shellcheck source=lib/ci-guard.sh
. "$_LA_LIB_DIR/ci-guard.sh"
# For tf_local_only — a local-only install (#327) keeps its import line and hooks
# in CLAUDE.local.md / settings.local.json, which the walk then takes out too.
# shellcheck source=lib/local-only.sh
. "$_LA_LIB_DIR/local-only.sh"
# For tf_skill_names / tf_skill_src / tf_skill_rel — the on-demand skills (#398)
# are removed by the same proof as a role file. (local-only.sh sources it too.)
# shellcheck source=lib/skills.sh
. "$_LA_LIB_DIR/skills.sh"

# The role files task-init installs. Enumerated by name rather than globbed:
# `.claude/commands/` and `.kiro/agents/` are shared directories, and a command
# or agent of the user's own sitting beside ours is not ours to delete. (The
# kiro local/notion loadouts ship only three of the five — a name that is not
# there is skipped, not an error.)
LA_ROLES=(pm planner worker reviewer director)

# The inert .kiro/hooks/*.json files task-init wrote before #218, when it
# believed kiro-cli read that directory. Removed here for the same reason the
# #218 sweep removes them: left behind they are a stale copy of the radio
# wiring, pointed at by the docs, that never runs.
LA_LEGACY_KIRO_HOOKS=(radio-register radio-busy radio-ready)

# The two files task-init scaffolds inside tasks/ on the *-local loadouts.
# Everything else in tasks/ is the backlog, and stays.
LA_LOCAL_SCAFFOLD=(README.md _board.md)

# Directories task-init may create, deepest first. Each is reclaimed only once
# removal has emptied it — a .claude/ still holding the user's settings, or a
# second loadout's workflow doc, stays.
LA_DIRS=(.claude/commands .kiro/agents .kiro/hooks .kiro/steering tasks)
# Each skill's own directory, then the skills/ that held it (#398).
for _la_assistant in claude kiro; do
  while IFS= read -r _la_skill; do
    [[ -n "$_la_skill" ]] && LA_DIRS+=(".$_la_assistant/skills/$_la_skill")
  done < <(tf_skill_names "$_la_assistant")
  LA_DIRS+=(".$_la_assistant/skills")
done
unset _la_assistant _la_skill
LA_DIRS+=(.claude .kiro)

# True when the caller has asked for the keep-bias to be overridden. Read as a
# variable rather than threaded through every signature because it is orthogonal
# to the plan/apply mode: `_la_walk` must stay *one* body for both modes so a
# --dry-run cannot diverge from the real run, and a purge has to be previewable
# by the same rule.
_la_purging() { [[ "${LA_PURGE:-0}" == 1 ]]; }

la_assistant() { printf '%s' "${1%%-*}"; }
la_tracker()   { printf '%s' "${1##*-}"; }

la_workflow_doc() { aw_impl_workflow_doc "$1" "$2"; }

# la_seeded_allow <loadout>
# The `permissions.allow` literals that loadout's task-init seeds into
# .claude/settings.json, one per line. Kept in lockstep with the jq merge in
# <loadout>/bin/task-init — tests/task_config.bats reads both and compares.
#
# Known imprecision, accepted (#219): removal matches this literal set, so an
# entry the user independently wanted *and* task-init also seeds (`Read`,
# `Bash(ls *)`) goes away with a switch. `--dry-run` is the mitigation. A
# provenance manifest was weighed and rejected: task-config only ever removes
# one *named* loadout's artifacts, never "everything task-init ever did here",
# so the set is derivable from the loadout name alone.
la_seeded_allow() {
  local loadout="$1"
  case "$(la_tracker "$loadout")" in
    gh)
      printf '%s\n' \
        'Bash(gh issue view *)' \
        'Bash(gh issue list *)' \
        'Bash(gh issue comment *)' \
        'Bash(gh project view *)' \
        'Bash(gh project item-list *)' \
        'Bash(gh project field-list *)' \
        'Bash(gh project list *)' \
        'Bash(gh search issues *)' \
        'Bash(gh pr view *)' \
        'Bash(gh pr diff *)' \
        'Bash(gh pr list *)' \
        'Bash(gh label list *)' \
        'Bash(gh auth status)' \
        'Bash(gh repo view *)' ;;
    jira)
      printf '%s\n' \
        'mcp__atlassian__getJiraIssue' \
        'mcp__atlassian__searchJiraIssuesUsingJql' \
        'mcp__atlassian__getVisibleJiraProjects' \
        'mcp__atlassian__getJiraIssueRemoteIssueLinks' \
        'mcp__atlassian__getTransitionsForJiraIssue' \
        'mcp__atlassian__getJiraProjectIssueTypesMetadata' \
        'mcp__atlassian__getIssueLinkTypes' \
        'mcp__atlassian__lookupJiraAccountId' \
        'mcp__atlassian__atlassianUserInfo' ;;
    notion)
      printf '%s\n' \
        'mcp__notion__notion-search' \
        'mcp__notion__notion-fetch' \
        'mcp__notion__notion-query-data-sources' \
        'mcp__notion__notion-query-database-view' \
        'mcp__notion__notion-get-comments' \
        'mcp__notion__notion-get-teams' \
        'mcp__notion__notion-get-users' \
        'mcp__notion__notion-get-user' \
        'mcp__notion__notion-get-self' ;;
  esac
  # The tail every claude loadout shares: `Bash(radio *)` plus the
  # `read-only-allow` region.
  printf '%s\n' \
    'Bash(radio *)' \
    'Read' \
    'Grep' \
    'Glob' \
    'Bash(find *)' \
    'Bash(ls *)' \
    'Bash(cat *)' \
    'Bash(rg *)'
}

# region:radio-legacy-hook-guard
# True only for a .kiro/hooks/<name>.json that radio itself wrote: it carries
# both the "shellCommand" wrapper the pre-#218 installer used and a radio command
# inside it. A hook of the user's own in that directory is not ours to touch.
#
# Deliberately duplicated rather than shared, and guarded because of it: the kiro
# installers sweep these files when they install (#218/#222), lib/loadout-artifacts.sh
# removes them when a loadout is taken out (#219), and the installers do not
# source that lib. Extracting it would mean reworking a region that #220 and #221
# both queue against, so the copies stay — byte-identical and drift-guarded, so
# editing one without the other is caught instead of silently diverging, which is
# the failure that produced the ${TASK_FORCE_LOADOUT:-} drift #222 had to clean up.
_tf_is_legacy_radio_hook() {
  local f="$1"
  [[ -f "$f" ]] || return 1
  grep -q '"shellCommand"' "$f" 2>/dev/null || return 1
  grep -q '"radio ' "$f" 2>/dev/null || return 1
  return 0
}
# endregion:radio-legacy-hook-guard

# _la_other_owned_paths <root> <loadout>
# The task-init-written files that are unconditionally removable — nothing of the
# user's is ever merged into them, so there is no disposition to decide. Today:
# the inert pre-#218 .kiro/hooks/*.json, and the tasks/ scaffolding on the
# *-local loadouts. One repo-relative path per line.
_la_other_owned_paths() {
  local root="$1" loadout="$2" name
  if [[ "$(la_assistant "$loadout")" == kiro ]]; then
    for name in "${LA_LEGACY_KIRO_HOOKS[@]}"; do
      if _tf_is_legacy_radio_hook "$root/.kiro/hooks/$name.json"; then
        printf '.kiro/hooks/%s.json\n' "$name"
      fi
    done
  fi
  if [[ "$(la_tracker "$loadout")" == local ]]; then
    for name in "${LA_LOCAL_SCAFFOLD[@]}"; do
      if [[ -f "$root/tasks/$name" ]]; then printf 'tasks/%s\n' "$name"; fi
    done
  fi
  return 0
}

# la_owned_paths <root> <loadout>
# Every task-init-written file for that loadout that currently exists, one
# repo-relative path per line — the *inventory*, with no judgement about what a
# removal would do to each. #220's task-remove asks exactly this question before
# deciding anything, and `task-config show` renders it as the `owns` list.
#
# CLAUDE.md, .claude/settings.json and .gitignore are *edited* rather than owned,
# so they are not here; la_plan / la_remove report what comes out of them.
la_owned_paths() {
  local root="$1" loadout="$2" doc action rel
  if doc=$(la_workflow_doc "$root" "$loadout"); then
    if [[ -f "$doc" ]]; then printf '%s\n' "${doc#"$root"/}"; fi
  fi
  while IFS=$'\t' read -r action rel; do
    [[ "$action" == absent ]] || printf '%s\n' "$rel"
  done < <(_la_dispositions "$root" "$loadout")
  _la_other_owned_paths "$root" "$loadout"
  return 0
}

# la_sync_paths <root> <loadout>
# The files a new worktree needs from the main checkout before its agent starts
# (#393), one repo-relative path per line, existing under <root> only. Built on
# the same inventory as the removal walk, so the two cannot drift: the owned
# files (workflow doc, role files) plus the files the walk *edits*, which carry
# our entries (CLAUDE.md's import, settings.json's hooks), and the two files a
# local-only install writes. The tasks/ backlog and the inert pre-#218 kiro
# hooks are left out: the backlog is read from the main checkout only, and the
# hooks never run. `.mcp.json` rides along because the tracker MCP lives there.
la_sync_paths() {
  local root="$1" loadout="$2" rel
  while IFS= read -r rel; do
    case "$rel" in tasks/*|.kiro/hooks/*) continue ;; esac
    printf '%s\n' "$rel"
  done < <(la_owned_paths "$root" "$loadout")
  if [[ "$(la_assistant "$loadout")" == claude ]]; then
    for rel in CLAUDE.md CLAUDE.local.md .claude/settings.json .claude/settings.local.json .mcp.json; do
      if [[ -f "$root/$rel" ]]; then printf '%s\n' "$rel"; fi
    done
  fi
  return 0
}

# _la_strip_agent_hooks <agent-json>
# Print the agent config with every radio-owned hook entry removed, emptied
# triggers dropped, and `hooks` itself dropped if that empties it.
#
# The `is_radio` test is the exact mirror of the
# guard kiro-*/bin/task-init's _radio_install_hooks merge uses to recognise its
# own work (#218/#222) — an entry of the user's own on the same trigger is left
# alone. Unlike the install merge this sweeps *every* trigger rather than the
# three it writes, so the invalid `agentStop` entries older task-inits left
# behind come out too.
#
# Both `hooks` shapes are handled, as in the merge (#267): task-init's object
# keyed by trigger, and the array kiro-cli's "universal" format rewrites it into,
# whose entries carry the command at `.action.command`. Each keeps its shape.
_la_strip_agent_hooks() {
  jq '
    def is_radio: (.command // .action.command? // "") | startswith("radio ");
    def drop_radio(arr):
      [ (arr // [])[] | select(is_radio | not) ];
    ( if (.hooks | type) == "object"
      then .hooks = ( .hooks
                      | with_entries(.value = drop_radio(.value))
                      | with_entries(select((.value | length) > 0)) )
      elif (.hooks | type) == "array"
      then .hooks = drop_radio(.hooks)
      else . end )
    | ( if (.hooks | type) == "object" or (.hooks | type) == "array"
        then (if (.hooks | length) == 0 then del(.hooks) else . end)
        else . end )
    ' "$1"
}

# _la_strip_agent_radio_hooks <root> <rel> <mode>
# Take the radio hooks out of an agent config that is staying, and say so. This
# is the kiro counterpart of the settings.json strip: the file is the user's, our
# entries are not, and only ours come out.
_la_strip_agent_radio_hooks() {
  local root="$1" rel="$2" mode="$3"
  local f="$root/$rel" stripped
  if ! command -v jq >/dev/null 2>&1; then
    echo "Warning: jq not found — leaving $rel alone; remove its radio hooks by hand" >&2
    return 0
  fi
  if ! stripped=$(_la_strip_agent_hooks "$f" 2>/dev/null); then
    echo "Warning: $rel is not valid JSON — leaving it alone" >&2
    return 0
  fi
  if [[ "$(printf '%s' "$stripped" | jq -S .)" == "$(jq -S . "$f")" ]]; then
    # No radio hooks in it after all — nothing to take out, nothing to report
    # beyond the fact that the file is staying.
    if [[ "$mode" == plan ]]; then
      printf '  would keep %s — it is not the copy task-init ships, so it may be yours\n' "$rel"
    else
      printf '  kept %s — it is not the copy task-init ships, so it may be yours\n' "$rel"
    fi
    return 0
  fi
  if [[ "$mode" == apply ]]; then printf '%s\n' "$stripped" >"$f"; fi
  if [[ "$mode" == plan ]]; then
    printf '  would keep %s, radio hooks stripped — the rest of it may be yours\n' "$rel"
  else
    printf '  kept %s, radio hooks stripped — the rest of it may be yours\n' "$rel"
  fi
  return 0
}

# _la_role_disposition <root> <loadout> <role>
#
# Decide what to do with one installed role file, and print
# "<action>\t<repo-relative-path>" where <action> is:
#
#   delete   the file is task-init's own copy — safe to remove
#   keep     it differs from the shipped copy, so treat it as the user's
#   absent   task-init never installed it here (or it is already gone)
#
# For kiro the comparison is made against the *stripped* installed file, because
# task-init merges the radio hooks into whatever is on disk. So a pristine agent
# config compares equal and is deleted; a customized one does not, and is kept
# with only the radio hooks taken out.
_la_role_disposition() {
  local root="$1" loadout="$2" role="$3"
  local assistant installed shipped rel
  assistant=$(la_assistant "$loadout")

  if [[ "$assistant" == claude ]]; then
    rel=".claude/commands/$role.md"
    installed="$root/$rel"
    shipped="$LA_AW_ROOT/$loadout/commands/$role.md"
    [[ -f "$installed" ]] || { printf 'absent\t%s\n' "$rel"; return 0; }
    if [[ -f "$shipped" ]] && cmp -s "$shipped" "$installed"; then
      printf 'delete\t%s\n' "$rel"
    else
      printf 'keep\t%s\n' "$rel"
    fi
    return 0
  fi

  rel=".kiro/agents/$role.json"
  installed="$root/$rel"
  shipped="$LA_AW_ROOT/$loadout/agents/$role.json"
  [[ -f "$installed" ]] || { printf 'absent\t%s\n' "$rel"; return 0; }
  if ! command -v jq >/dev/null 2>&1 || [[ ! -f "$shipped" ]]; then
    # Without jq there is no way to tell a pristine agent config from the user's,
    # and guessing here is exactly the guess that loses work.
    printf 'keep\t%s\n' "$rel"
    return 0
  fi
  local stripped
  if ! stripped=$(_la_strip_agent_hooks "$installed" 2>/dev/null); then
    printf 'keep\t%s\n' "$rel"
    return 0
  fi
  if [[ "$(printf '%s' "$stripped" | jq -S .)" == "$(jq -S . "$shipped")" ]]; then
    printf 'delete\t%s\n' "$rel"
  else
    printf 'keep\t%s\n' "$rel"
  fi
  return 0
}

# _la_skill_disposition <root> <loadout> <name>
#
# The same three answers as _la_role_disposition, for one on-demand skill
# (#398). Nothing is ever merged into a skill, so a plain compare against the
# shipped copy is the whole proof.
_la_skill_disposition() {
  local root="$1" loadout="$2" name="$3" assistant rel shipped
  assistant=$(la_assistant "$loadout")
  rel=$(tf_skill_rel "$assistant" "$name")
  shipped=$(tf_skill_src "$assistant" "$name")
  if [[ ! -f "$root/$rel" ]]; then
    printf 'absent\t%s\n' "$rel"
  elif cmp -s "$shipped" "$root/$rel"; then
    printf 'delete\t%s\n' "$rel"
  else
    printf 'keep\t%s\n' "$rel"
  fi
}

# _la_dispositions <root> <loadout>
# Every role file, then every skill, as "<action>\t<repo-relative-path>".
_la_dispositions() {
  local root="$1" loadout="$2" role name
  for role in "${LA_ROLES[@]}"; do
    _la_role_disposition "$root" "$loadout" "$role"
  done
  while IFS= read -r name; do
    [[ -n "$name" ]] || continue
    _la_skill_disposition "$root" "$loadout" "$name"
  done < <(tf_skill_names "$(la_assistant "$loadout")")
  return 0
}

# _la_workflow_doc_tail <doc>
# Whatever the user put below the managed-region end marker, with task-init's own
# stub tail removed. Empty when there is nothing of theirs to preserve.
_la_workflow_doc_tail() {
  local doc="$1" tail stub
  [[ -f "$doc" ]] || return 0
  if ! managed_markers_present "$doc"; then
    # A pre-#183 doc has no boundary to read. Its whole body is either the
    # template or the template plus the user's edits, and task-init's own
    # adoption path already refuses to guess which — so neither will this: treat
    # it as having content worth backing up.
    printf 'pre-markers'
    return 0
  fi
  tail=$(awk -v e="$MANAGED_END" 'f { print } $0 == e { f = 1 }' "$doc")
  stub=$(_managed_tail_stub)
  # Strip the stub wherever it sits, then see whether anything is left.
  tail=${tail//"$stub"/}
  if _la_has_content "$tail"; then printf '%s' "$tail"; fi
}

# _la_has_content <string>
# True when <string> holds anything besides whitespace. Not
# `[[ -n "${s//[[:space:]]/}" ]]`: bash 3.2's matcher is superlinear on a
# bracket class under a multibyte locale, so over a file-sized string that
# substitution never finishes (#266). A here-string rather than a pipe, because
# `grep -q` exits on its first match and under the callers' pipefail the
# SIGPIPE'd printf would make a non-blank file read as blank.
_la_has_content() {
  grep -q '[^[:space:]]' <<<"$1"
}

# Everything in tasks/ that is backlog rather than task-init scaffolding, one
# repo-relative path per line. The count and the purge sweep read the same list,
# so "kept tasks/ — 3 backlog file(s)" and what --purge would delete cannot
# disagree about which files those are.
_la_backlog_paths() {
  local root="$1" base scaffold keep
  [[ -d "$root/tasks" ]] || return 0
  while IFS= read -r base; do
    [[ -n "$base" ]] || continue
    keep=0
    for scaffold in "${LA_LOCAL_SCAFFOLD[@]}"; do
      if [[ "$base" == "$scaffold" ]]; then keep=1; fi
    done
    if (( ! keep )); then printf 'tasks/%s\n' "$base"; fi
  done < <(ls -A "$root/tasks" 2>/dev/null || true)
  return 0
}

# How many files in tasks/ are backlog rather than task-init scaffolding.
_la_backlog_count() {
  local n
  n=$(_la_backlog_paths "$1" | grep -c . || true)
  printf '%s' "${n:-0}"
}

# _la_dir_empty_after <root> <dir> <removed-newline-list> <created-newline-list>
# True when every entry currently in <dir> is one the removal takes out, and the
# removal puts nothing new there. In apply mode the removed entries are already
# gone and the created ones already present, so this degrades to a plain
# emptiness test; in plan mode it is what lets the plan predict the rmdir.
#
# <created> is why this takes four arguments rather than three. A workflow doc
# with sections of the user's own is backed up beside itself, and in plan mode
# that .bak does not exist yet — so without it the plan promised to reclaim
# .kiro/steering/ while the real run correctly left the backup sitting in it.
# A dry-run that over-promises is the failure the shared code path exists to
# rule out, so the created set travels with the removed one.
_la_dir_empty_after() {
  local root="$1" dir="$2" removed="$3" created="${4-}" base
  [[ -d "$root/$dir" ]] || return 1
  while IFS= read -r base; do
    [[ -n "$base" ]] || continue
    if ! printf '%s\n' "$removed" | grep -qxF -- "$dir/$base"; then
      return 1
    fi
  done < <(ls -A "$root/$dir" 2>/dev/null || true)
  while IFS= read -r base; do
    [[ -n "$base" ]] || continue
    [[ "$base" == "$dir/"* && "$base" != "$dir/"*/* ]] && return 1
  done < <(printf '%s\n' "$created")
  return 0
}

# _la_shared_owner <root> <loadout>
#
# Whether this walk is the one that handles the artifacts a loadout shares with
# its sibling on the same tracker (#293). Both assistants can be installed on one
# tracker, and on the *-local loadouts they then share the tasks/ scaffolding and
# the .gitignore entry. Prints why not, and fails, when this walk must leave them:
#
#   - a sibling on the same tracker stays configured: it still uses them, so
#     removing one assistant of a dual repo cannot take its partner's backlog
#     scaffolding with it;
#   - a sibling earlier in $LA_REMOVING is removed by this same run: that walk
#     already handled them, and handling them twice would print every line twice
#     in a plan (where nothing has gone yet) and the backlog count twice in a run.
#
# LA_REMOVING unset means "only this loadout", which is what a `set` passes.
_la_shared_owner() {
  local root="$1" loadout="$2" tracker m removing
  tracker=$(la_tracker "$loadout")
  removing=$(printf '%s' "${LA_REMOVING:-$loadout}" | tr ' ' '\n')
  while IFS= read -r m; do
    [[ -n "$m" ]] || continue
    [[ "$m" == "$loadout" ]] && break
    if [[ "$(la_tracker "$m")" == "$tracker" ]]; then
      printf 'handled with %s' "$m"
      return 1
    fi
  done <<<"$removing"
  while IFS= read -r m; do
    [[ -n "$m" && "$m" != "$loadout" ]] || continue
    [[ "$(la_tracker "$m")" == "$tracker" ]] || continue
    _aw_list_has "$m" "$removing" && continue
    printf '%s still uses them' "$m"
    return 1
  done < <(aw_detect_matches "$root")
  return 0
}

la_plan()   { _la_walk "$1" "$2" plan; }
la_remove() { _la_walk "$1" "$2" apply; }

# _la_walk <root> <loadout> <plan|apply>
#
# One body for both modes on purpose: a --dry-run that is a separate code path
# from the real thing is a --dry-run that can lie.
_la_walk() {
  local root="$1" loadout="$2" mode="$3"
  local assistant tracker verb rel dir removed="" created=""
  assistant=$(la_assistant "$loadout")
  tracker=$(la_tracker "$loadout")
  if [[ "$mode" == plan ]]; then verb="would remove"; else verb="removed"; fi

  # 1. The workflow doc — the detection key. It goes either way, but repo-specific
  #    sections below the managed-region end marker are backed up first.
  local doc doc_rel doc_tail backup
  doc=$(la_workflow_doc "$root" "$loadout")
  if [[ -f "$doc" ]]; then
    doc_rel="${doc#"$root"/}"
    doc_tail=$(_la_workflow_doc_tail "$doc")
    if [[ -n "$doc_tail" ]] && ! _la_purging; then
      backup=$(_managed_backup_path "$doc")
      if [[ "$mode" == apply ]]; then cp "$doc" "$backup"; fi
      created+="${backup#"$root"/}"$'\n'
      printf '  %s %s → kept a copy at %s (it has sections of yours below the managed-region marker)\n' \
        "$verb" "$doc_rel" "${backup#"$root"/}"
    elif [[ -n "$doc_tail" ]]; then
      printf '  %s %s, sections of yours below the managed-region marker included (--purge)\n' \
        "$verb" "$doc_rel"
    else
      printf '  %s %s\n' "$verb" "$doc_rel"
    fi
    if [[ "$mode" == apply ]]; then rm -f "$doc"; fi
    removed+="$doc_rel"$'\n'
  fi

  # A .bak beside the doc is the one thing a *previous* removal deliberately left
  # behind, so a purge has to be able to reach it — otherwise the flag whose whole
  # point is "leave nothing in the diff" leaves the one file the last run created.
  # Swept whether or not the doc itself is still here, because the usual way to
  # meet a stray .bak is a second run after the first one wrote it.
  if _la_purging && [[ -n "$doc" ]]; then
    local bak
    for bak in "$doc".bak*; do
      [[ -e "$bak" ]] || continue
      if [[ "$mode" == apply ]]; then rm -f "$bak"; fi
      removed+="${bak#"$root"/}"$'\n'
      printf '  %s %s (--purge)\n' "$verb" "${bak#"$root"/}"
    done
  fi

  # 2. The role files and the skills — deleted only where they can be proven
  #    task-init's own.
  local action
  while IFS=$'\t' read -r action rel; do
    case "$action" in
      delete)
        if [[ "$mode" == apply ]]; then rm -f "$root/$rel"; fi
        removed+="$rel"$'\n'
        printf '  %s %s\n' "$verb" "$rel" ;;
      keep)
        if _la_purging; then
          # The user has seen this file named in the plan and asked for it anyway.
          # Said with the reason attached, because this is the one line in the run
          # that might be destroying work rather than reclaiming scaffolding.
          if [[ "$mode" == apply ]]; then rm -f "$root/$rel"; fi
          removed+="$rel"$'\n'
          printf '  %s %s — it differs from the copy %s ships (--purge)\n' "$verb" "$rel" "$loadout"
        elif [[ "$rel" == .kiro/agents/* ]]; then
          _la_strip_agent_radio_hooks "$root" "$rel" "$mode"
        else
          if [[ "$mode" == plan ]]; then
            printf '  would keep %s — it differs from the copy %s ships, so it may be yours\n' "$rel" "$loadout"
          else
            printf '  kept %s — it differs from the copy %s ships, so it may be yours\n' "$rel" "$loadout"
          fi
        fi ;;
    esac
  done < <(_la_dispositions "$root" "$loadout")

  # The *-local tracker artifacts are shared by both assistants on that tracker;
  # see _la_shared_owner for when this walk must leave them alone.
  local shared=true why=""
  if [[ "$tracker" == local ]] && ! why=$(_la_shared_owner "$root" "$loadout"); then
    shared=false
    if [[ "$why" == *"still uses them" ]]; then
      if [[ "$mode" == plan ]]; then
        printf '  would keep tasks/ scaffolding and the .gitignore entry — %s\n' "$why"
      else
        printf '  kept tasks/ scaffolding and the .gitignore entry — %s\n' "$why"
      fi
    fi
  fi

  # 3. The inert pre-#218 .kiro/hooks/*.json, and the *-local tasks/ scaffolding.
  while IFS= read -r rel; do
    [[ -n "$rel" ]] || continue
    [[ "$shared" == true || "$rel" != tasks/* ]] || continue
    if [[ "$mode" == apply ]]; then rm -f "$root/$rel"; fi
    removed+="$rel"$'\n'
    printf '  %s %s\n' "$verb" "$rel"
  done < <(_la_other_owned_paths "$root" "$loadout")

  if [[ "$tracker" == local && "$shared" == true ]]; then
    local backlog
    backlog=$(_la_backlog_count "$root")
    if (( backlog > 0 )) && _la_purging; then
      # "The project is done" is a real reason to want the backlog gone (#220),
      # and it is the only reason this is reachable: a loadout *switch* never
      # sets LA_PURGE, so a task-config run cannot arrive here.
      while IFS= read -r rel; do
        [[ -n "$rel" ]] || continue
        # -rf because a backlog entry can be a directory. The :? guards satisfy
        # SC2115 and are worth keeping on the one recursive delete in this file:
        # an empty pair here would expand to `rm -rf /`.
        if [[ "$mode" == apply ]]; then rm -rf "${root:?}/${rel:?}"; fi
        removed+="$rel"$'\n'
        printf '  %s %s (--purge — backlog, not scaffolding)\n' "$verb" "$rel"
      done < <(_la_backlog_paths "$root")
    elif (( backlog > 0 )); then
      # The backlog is the user's content, exactly as their own CLAUDE.md
      # sections are. Scaffolding goes; task files stay, and say so.
      printf '  kept tasks/ — %s backlog file(s), yours rather than task-init'\''s\n' "$backlog"
    fi
  fi

  # CLAUDE.md and settings.json are claude-side only; kiro's task-init never
  # touches either.
  # A local-only install (#327) wrote CLAUDE.local.md and settings.local.json
  # instead; they are walked only then, since on a normal install
  # settings.local.json holds nothing of ours and is Claude Code's own record of
  # the permissions approved in this checkout.
  if [[ "$assistant" == claude ]]; then
    local claude_md settings
    claude_md=(CLAUDE.md)
    settings=(.claude/settings.json)
    if tf_local_only "$root"; then
      claude_md+=(CLAUDE.local.md)
      settings+=(.claude/settings.local.json)
    fi
    for rel in "${claude_md[@]}"; do
      if _la_strip_line "$root" "$rel" "@.claude/$tracker-workflow.md" "$mode" \
           "@.claude/$tracker-workflow.md import"; then
        removed+="$rel"$'\n'
      fi
    done
    for rel in "${settings[@]}"; do
      if _la_strip_settings "$root" "$loadout" "$mode" "$rel"; then
        removed+="$rel"$'\n'
      fi
    done
  fi

  # The *-local loadouts also append .git/task-force/ to .gitignore, on both
  # assistants.
  if [[ "$tracker" == local && "$shared" == true ]]; then
    if _la_strip_line "$root" .gitignore '.git/task-force/' "$mode" \
         ".git/task-force/ entry"; then
      removed+=".gitignore"$'\n'
    fi
  fi

  for dir in "${LA_DIRS[@]}"; do
    if _la_dir_empty_after "$root" "$dir" "$removed" "$created"; then
      if [[ "$mode" == apply ]]; then rmdir "$root/$dir" 2>/dev/null || continue; fi
      removed+="$dir"$'\n'
      printf '  %s %s/ (now empty)\n' "$verb" "$dir"
    fi
  done
  return 0
}

# _la_strip_line <root> <relpath> <line> <mode> <what>
#
# Take one whole line back out of a file task-init appended it to — the
# `@.claude/<t>-workflow.md` import in CLAUDE.md, the `.git/task-force/` entry
# the *-local loadouts append to .gitignore. The file is deleted only when that
# line was all it held, and <what> names the line in the report.
#
# Returns 0 only when the whole file went, so the caller can count it toward
# emptying a parent directory.
_la_strip_line() {
  local root="$1" rel="$2" line="$3" mode="$4" what="$5"
  local f="$root/$rel"
  [[ -f "$f" ]] || return 1
  grep -qxF -- "$line" "$f" || return 1

  local remaining
  remaining=$(grep -vxF -- "$line" "$f" || true)
  if ! _la_has_content "$remaining"; then
    if [[ "$mode" == apply ]]; then rm -f "$f"; fi
    if [[ "$mode" == plan ]]; then
      printf '  would remove %s (it held only the %s)\n' "$rel" "$what"
    else
      printf '  removed %s (it held only the %s)\n' "$rel" "$what"
    fi
    return 0
  fi

  if [[ "$mode" == apply ]]; then printf '%s\n' "$remaining" >"$f"; fi
  if [[ "$mode" == plan ]]; then
    printf '  would strip the %s from %s (your own content stays)\n' "$what" "$rel"
  else
    printf '  stripped the %s from %s (your own content stays)\n' "$what" "$rel"
  fi
  return 1
}

# Strip the radio hook entries and the seeded allow-list literals from
# .claude/settings.json (or the <rel> given: settings.local.json on a local-only
# install). Radio entries are identified the same way task-init's
# merge recognises its own work — `(.command // "") | startswith("radio ")` —
# so a hook of the user's own on the same event survives. Returns 0 only when
# the whole file goes, as above.
_la_strip_settings() {
  local root="$1" loadout="$2" mode="$3" rel="${4:-.claude/settings.json}"
  local f="$root/$rel"
  [[ -f "$f" ]] || return 1
  if ! command -v jq >/dev/null 2>&1; then
    echo "Warning: jq not found — leaving $rel alone; remove its radio hooks by hand" >&2
    return 1
  fi

  local seeded stripped
  seeded=$(la_seeded_allow "$loadout" | jq -Rn '[inputs]')

  if ! stripped=$(jq --argjson seeded "$seeded" '
    def strip_radio(arr):
      [ (arr // [])[]
        | .hooks = [ ((.hooks // [])[])
                     | select(((.command // "") | startswith("radio ")) | not) ]
        | select((.hooks | length) > 0) ];

    ( if (.hooks | type) == "object"
      then .hooks = ( .hooks
                      | with_entries(.value = strip_radio(.value))
                      | with_entries(select((.value | length) > 0)) )
      else . end )
    | ( if (.hooks | type) == "object" and (.hooks | length) == 0
        then del(.hooks) else . end )
    # `. as $entry` is load-bearing: inside index(f), jq evaluates f with the
    # *piped* input as `.`, so a bare `$seeded | index(.)` would ask whether
    # $seeded contains itself — true for every entry, which quietly deleted the
    # whole allow-list including the users own.
    | ( if (.permissions | type) == "object" and (.permissions.allow | type) == "array"
        then .permissions.allow = [ .permissions.allow[]
                                    | . as $entry
                                    | select(($seeded | index($entry)) | not) ]
        else . end )
    | ( if (.permissions | type) == "object" and (.permissions.allow | type) == "array"
          and (.permissions.allow | length) == 0
        then .permissions = (.permissions | del(.allow)) else . end )
    | ( if (.permissions | type) == "object" and (.permissions | length) == 0
        then del(.permissions) else . end )
    ' "$f" 2>/dev/null); then
    echo "Warning: $rel is not valid JSON — leaving it alone" >&2
    return 1
  fi

  if [[ "$(printf '%s' "$stripped" | jq -c .)" == '{}' ]]; then
    if [[ "$mode" == apply ]]; then rm -f "$f"; fi
    if [[ "$mode" == plan ]]; then
      printf '  would remove %s (it held only task-force entries)\n' "$rel"
    else
      printf '  removed %s (it held only task-force entries)\n' "$rel"
    fi
    return 0
  fi

  if [[ "$mode" == apply ]]; then printf '%s\n' "$stripped" >"$f"; fi
  if [[ "$mode" == plan ]]; then
    printf '  would strip the radio hooks + seeded allow-list from %s (your own entries stay)\n' "$rel"
  else
    printf '  stripped the radio hooks + seeded allow-list from %s (your own entries stay)\n' "$rel"
  fi
  return 1
}

# la_ci_guard_plan <root> / la_ci_guard_remove <root>
#
# Take out the `commit-msg` hook task-work installs (#194), restoring whatever
# hook was there before task-force arrived — the chain-install preserves it as
# `commit-msg.local`, so putting that name back is the exact inverse.
#
# Deliberately outside _la_walk, and unreachable from a loadout switch: the guard
# is installed by task-work rather than by task-init, is not per-loadout, and a
# repo moving from claude to kiro still wants it. Only `task-remove` asks (#220).
#
# Two things this has to respect. The hook is only removed when it carries
# task-force's own marker, so a `commit-msg` of the user's own — or husky's, via
# core.hooksPath — is named and left alone. And because git shares one hooks
# directory across every worktree of a repo, this is a repo-wide removal made
# from whichever worktree you happen to be standing in; `task-remove` says so.
la_ci_guard_plan()   { _la_ci_guard_hook "$1" plan; }
la_ci_guard_remove() { _la_ci_guard_hook "$1" apply; }

_la_ci_guard_hook() {
  local root="$1" mode="$2" hooks_dir hook prev verb rel prev_rel
  if [[ "$mode" == plan ]]; then verb="would remove"; else verb="removed"; fi

  hooks_dir=$(aw_ci_guard_hooks_dir "$root") || return 0
  hook="$hooks_dir/commit-msg"
  prev="$hooks_dir/commit-msg.local"
  [[ -e "$hook" ]] || return 0
  rel="${hook#"$root"/}"
  prev_rel="${prev#"$root"/}"

  if ! grep -qF "$AW_CI_GUARD_HOOK_MARKER" "$hook" 2>/dev/null; then
    if [[ "$mode" == plan ]]; then
      printf '  would keep %s — no task-force marker in it, so it is not ours\n' "$rel"
    else
      printf '  kept %s — no task-force marker in it, so it is not ours\n' "$rel"
    fi
    return 0
  fi

  if [[ -e "$prev" ]]; then
    if [[ "$mode" == apply ]]; then mv "$prev" "$hook"; fi
    if [[ "$mode" == plan ]]; then
      printf '  would restore %s → %s (the hook that was here before task-force)\n' "$prev_rel" "$rel"
    else
      printf '  restored %s → %s (the hook that was here before task-force)\n' "$prev_rel" "$rel"
    fi
    return 0
  fi

  if [[ "$mode" == apply ]]; then rm -f "$hook"; fi
  printf '  %s %s (the ci-guard commit-msg hook)\n' "$verb" "$rel"
  return 0
}
