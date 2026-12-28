#!/usr/bin/env bash
# Worktree-proof main-repo name for radio roles (#165 RC-2 / RC-6).
#
# Inside a linked git worktree, `basename $(git rev-parse --show-toplevel)` is
# the *worktree* directory name (the task slug), not the repository — so radio
# roles derived from it (`pm-<reponame>`, `worker-<reponame>-<slug>`) would key
# off the slug and never match across worktrees. `git rev-parse --git-common-dir`
# points at the shared `.git` of the main worktree regardless of which worktree
# we're standing in; its parent directory is the repository root. The result is
# sanitized to radio's role charset ([a-z0-9-]) so a repo with a dot or other
# character (`my.app`) can't produce a role name `_validate_role` rejects (#165
# RC-6) — mirrors task-work's `sanitize_slug`.

# Sanitize an arbitrary string to radio's role-segment charset. Keep this
# byte-identical with radio's `_sanitize_role_segment` and task-work's
# `sanitize_slug` so a repo name derived launcher-side and re-derived
# register-side resolve to the same role.
aw_sanitize_repo_name() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr ' ' '-' | sed 's/[^a-z0-9-]//g'
}

# Print the MAIN worktree root of the git repo containing $1 (default cwd): the
# same absolute path from every linked worktree of one repo. Empty, and
# non-zero, when git can't answer.
aw_main_repo_root() {
  local dir="${1:-$PWD}" common
  common=$(git -C "$dir" rev-parse --git-common-dir 2>/dev/null) || return 1
  [[ -n "$common" ]] || return 1
  # --git-common-dir is absolute for a linked worktree, relative (".git") for
  # the main worktree — resolve it against $dir in the relative case.
  case "$common" in /*) : ;; *) common="$dir/$common" ;; esac
  (cd "$common/.." 2>/dev/null && pwd)
}

# Print the sanitized main-repo name for the git repo containing $1 (default cwd).
# Falls back to the sanitized basename of $1 when git can't answer (not a repo).
aw_main_repo_name() {
  local dir="${1:-$PWD}" root
  root=$(aw_main_repo_root "$dir") || root="$dir"
  aw_sanitize_repo_name "$(basename "$root")"
}

# ----- PM streams (#415) -----------------------------------------------------
#
# `task-pm --stream <name>` runs a second, independent PM on one repo:
# pm-<reponame>-<stream>, beside the default pm-<reponame>. Each stream has its
# own radio address, queue and handoff note; the default stream keeps the
# storage it always had. The stream travels to the PM's children as
# TASK_FORCE_PM_STREAM, next to the TASK_FORCE_ROLE it is part of.

# A stream name is [a-z0-9] and nothing else: no `-`. With one allowed, repo
# `api` stream `web-v2` and repo `api-web` stream `v2` would both be
# pm-api-web-v2, one inbox for two PMs. Without, a role pm-<x>-<s> splits
# into its repo and stream at its last `-`, and only one repo can claim it.
aw_pm_stream_valid() {
  [[ "$1" =~ ^[a-z0-9]+$ ]]
}

# aw_pm_role <repo-name> [<stream>]: the PM's radio role.
aw_pm_role() {
  if [[ -n "${2:-}" ]]; then
    printf 'pm-%s-%s' "$1" "$2"
  else
    printf 'pm-%s' "$1"
  fi
}

# aw_pm_stream_of_env <repo-name>: the stream of the PM this process runs
# under, when that PM is <repo-name>'s: TASK_FORCE_PM_STREAM, trusted only when
# TASK_FORCE_ROLE is that stream's role. Empty for the default stream, for an
# --also repo (whose address is an alias of the PM's own), and outside a PM.
aw_pm_stream_of_env() {
  local s="${TASK_FORCE_PM_STREAM:-}"
  [[ -n "$s" ]] || return 0
  [[ "${TASK_FORCE_ROLE:-}" == "pm-$1-$s" ]] || return 0
  printf '%s' "$s"
}

# aw_dispatching_pm_role <repo-name>: the PM a worker or reviewer launched
# from here reports to. A stream PM dispatching in its own repo gets its own
# role; everything else gets the repo's default PM, as before streams.
aw_dispatching_pm_role() {
  aw_pm_role "$1" "$(aw_pm_stream_of_env "$1")"
}

# aw_pm_stream_dir <repo-name> [<stream>]: where the PM's queue and handoff
# note live. The default stream keeps ${TASK_FORCE_HOME}/monitor/<repo>, so
# nothing migrates; a stream is a directory below it.
aw_pm_stream_dir() {
  local d="${TASK_FORCE_HOME:-$HOME/.task-force}/monitor/$1"
  [[ -n "${2:-}" ]] && d="$d/streams/$2"
  printf '%s' "$d"
}

# aw_pm_stream_clash <repo-root> <repo-name> [<stream>]: why this repo's PM
# role, pm-<repo-name>[-<stream>], would be another repo's PM address, on
# stdout, or nothing. Both directions:
#   - a stream: a repo named <repo>-<stream> (the second-clone alternative to a
#     stream is exactly that) owns pm-<repo>-<stream>. Evidence, any of: a
#     radio session of that role registered from another repo, the board's
#     cache for a repo of that name, or a git repo of that name beside this one.
#   - the default PM of a repo named <p>-<s>: repo <p>'s stream <s> owns
#     pm-<p>-<s> already when it has a queue or note on disk, or a session of
#     that role registered from repo <p>.
aw_pm_stream_clash() {
  local root="$1" name="$2" stream="${3:-}" role f rn sib tf p s
  tf="${TASK_FORCE_HOME:-$HOME/.task-force}"
  role=$(aw_pm_role "$name" "$stream")
  f="$tf/radio/sessions/$role.info"
  if [[ -f "$f" ]]; then
    rn=$(grep -E '^REPO_NAME=' "$f" 2>/dev/null | head -1 | cut -d= -f2-)
    if [[ -n "$rn" && "$rn" != "$name" ]]; then
      printf "%s is already the PM of repo '%s' (radio session %s)" "$role" "$rn" "$f"
      return 0
    fi
  fi
  if [[ -z "$stream" ]]; then
    [[ "$name" == *-* ]] || return 0
    p="${name%-*}" s="${name##*-}"
    if [[ -d "$tf/monitor/$p/streams/$s" ]]; then
      printf "repo '%s' has a stream '%s' (%s), whose PM is %s" "$p" "$s" "$tf/monitor/$p/streams/$s" "$role"
    fi
    return 0
  fi
  if [[ -d "$tf/monitor/$name-$stream" ]]; then
    printf "repo '%s' is on the board (%s), and its PM is %s" "$name-$stream" "$tf/monitor/$name-$stream" "$role"
    return 0
  fi
  for sib in "$(dirname "$root")"/*; do
    [[ -d "$sib/.git" || -f "$sib/.git" ]] || continue
    [[ "$sib" != "$root" ]] || continue
    if [[ "$(aw_sanitize_repo_name "$(basename "$sib")")" == "$name-$stream" ]]; then
      printf "repo %s sits beside this one, and its PM is %s" "$sib" "$role"
      return 0
    fi
  done
  return 0
}

# ----- same-named clones (#427) ----------------------------------------------
#
# A repo's identity is its main checkout's basename, so two clones in different
# parent folders (~/gits/work/etl, /private/var/work/etl) are both `etl`: one
# pm-etl, one queue, one handoff note. The identity scheme stays as it is; these
# detect the clash so the launchers and the board can refuse or say so. Radio's
# session files record the path a role registered from (REPO=), which is what
# tells the two apart.

# aw_physical_dir <dir>: <dir> with symlinks resolved (/var → /private/var on
# macOS), so one checkout is one string. Fails when <dir> is not a directory.
aw_physical_dir() {
  [[ -n "$1" && -d "$1" ]] || return 1
  (cd -P "$1" 2>/dev/null && pwd -P)
}

# aw_session_main_root <session-file>: the physical main checkout of the repo
# the session registered from, its REPO= resolved through git. Empty, and
# non-zero, when REPO= is not a directory in a git repo any more (a stale clone,
# a bare --also name): such a file names no checkout to clash with.
aw_session_main_root() {
  local repo root
  repo=$(grep -E '^REPO=' "$1" 2>/dev/null | head -1 | cut -d= -f2-)
  [[ -n "$repo" && -d "$repo" ]] || return 1
  root=$(aw_main_repo_root "$repo") || return 1
  [[ -n "$root" ]] || return 1
  aw_physical_dir "$root"
}

# aw_role_clone_clash <repo-root> <role>: the other main checkout that <role>'s
# radio session file registered from, when it is a different checkout with this
# repo's name; nothing otherwise. A session of the role from a repo with
# another name is aw_pm_stream_clash's case, not this one.
aw_role_clone_clash() {
  local root="$1" role="$2" f mine other
  f="${TASK_FORCE_HOME:-$HOME/.task-force}/radio/sessions/$role.info"
  [[ -f "$f" ]] || return 0
  other=$(aw_session_main_root "$f") || return 0
  mine=$(aw_physical_dir "$(aw_main_repo_root "$root" 2>/dev/null || printf '%s' "$root")") || mine="$root"
  [[ "$other" != "$mine" ]] || return 0
  [[ "$(aw_sanitize_repo_name "$(basename "$other")")" == "$(aw_main_repo_name "$root")" ]] || return 0
  printf '%s' "$other"
}

# aw_repo_name_clones <repo-root>: every other main checkout with this repo's
# name that has radio state, one per line, sorted: a session file whose REPO=
# resolves to it, a PM's or a worker's alike.
aw_repo_name_clones() {
  local root="$1" name mine f rn other
  name=$(aw_main_repo_name "$root")
  mine=$(aw_physical_dir "$(aw_main_repo_root "$root" 2>/dev/null || printf '%s' "$root")") || mine="$root"
  for f in "${TASK_FORCE_HOME:-$HOME/.task-force}/radio/sessions"/*.info; do
    [[ -f "$f" ]] || continue
    rn=$(grep -E '^REPO_NAME=' "$f" 2>/dev/null | head -1 | cut -d= -f2-)
    # An alias session (task-pm --also) records no REPO_NAME=; its role says it.
    if [[ -z "$rn" ]]; then
      [[ "$(basename "$f" .info)" == "pm-$name" ]] || continue
    else
      [[ "$rn" == "$name" ]] || continue
    fi
    other=$(aw_session_main_root "$f") || continue
    [[ "$other" != "$mine" ]] || continue
    [[ "$(aw_sanitize_repo_name "$(basename "$other")")" == "$name" ]] || continue
    printf '%s\n' "$other"
  done | sort -u
}
