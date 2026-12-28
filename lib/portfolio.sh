#!/usr/bin/env bash
# Portfolios (#411, epic #410): a named set of repos, kept outside every repo in
# ${TASK_FORCE_HOME:-~/.task-force}/portfolios/<name>.toml. Sourced, not
# executed: by bin/task-portfolio, which writes the files, and by
# bin/task-monitor-snapshot, which reads them for --portfolio. The director
# phases of #410 read membership through this file too, so there is one
# resolver.
#
# The file is one TOML array of strings:
#
#   repos = [
#     "/Users/me/gits/api",
#     "~/gits/personal/*",
#   ]
#
# An entry is an absolute path or a glob, `~` allowed. It is resolved at read
# time, never at write time, so a glob picks up a repo cloned later:
#   - a path inside a git repo resolves to that repo's MAIN checkout, through
#     lib/repo-name.sh's common-dir logic, so a worktree path names its repo.
#     The path printed is physical (symlinks resolved), so one repo is one path;
#   - a glob keeps only the matches that are the top of a repo's MAIN checkout,
#     each resolved the same way. A plain directory, a subdirectory of a repo,
#     or a linked worktree (#426: not a separate repo; its main checkout is
#     either matched by the glob too or deliberately left out) matched by a
#     glob is skipped silently;
#   - a path that does not exist, or a glob that matches nothing, is `missing`;
#     an existing path in no git repo is `not-a-repo`.
# A repo may be in several portfolios, and twice in one: it is listed once.
#
# After the array, an optional `[signals]` table sets the delivery-signal
# thresholds of task-monitor-snapshot's portfolio digest (#412). Every key is
# optional and a whole number; a key left out keeps its default
# (aw_portfolio_thresholds):
#
#   [signals]
#   review_days = 3    # a PR in review longer than this
#   idle_hours = 24    # a worker idle or awaiting longer than this
#   drought_days = 7   # nothing merged for this long while work is in flight or queued
#   queue_days = 7     # a queue item waiting this long, never dispatched
#
# Must run on /bin/bash 3.2 under `set -euo pipefail` (task-monitor-snapshot
# does): no associative arrays, no mapfile, no empty-array expansion.
#
# Exports:
#   aw_portfolio_dir                   the portfolios directory
#   aw_portfolio_file <name>           <dir>/<name>.toml
#   aw_portfolio_valid_name <name>     0 when <name> is a usable portfolio name
#   aw_portfolio_names                 every portfolio, one name per line, sorted
#   aw_portfolio_entries <name>        its entries, one per line, as written
#   aw_portfolio_resolve_entry <entry> `<status>\t<path>` lines (see above)
#   aw_portfolio_repos <name>          its repos' main checkouts, one per line
#   aw_portfolio_thresholds <name>     `<key>\t<value>\t<default|set>` per threshold
#   aw_portfolio_history_dir <name>    where the digest keeps its daily history
#   aw_portfolio_workspace <name>      the director's workspace (#413)
#   aw_portfolio_handoff_file <name>   the director's handoff note (#413)
#   aw_portfolio_containing <repo>...  the portfolios holding any of the repos (#414)
#   aw_portfolio_director_roles <repo>...
#                                      their directors, `director-<name>` space-separated
#   aw_portfolio_name_clashes <name>   members that share a repo name (#427),
#                                      `<repo-name>\t<path>\t<path>...` per name

# shellcheck source=lib/repo-name.sh
source "$(dirname "${BASH_SOURCE[0]}")/repo-name.sh"

aw_portfolio_dir() {
  printf '%s/portfolios' "${TASK_FORCE_HOME:-$HOME/.task-force}"
}

aw_portfolio_file() {
  printf '%s/%s.toml' "$(aw_portfolio_dir)" "$1"
}

# A name is a radio role segment: the director of portfolio <name> will be
# `director-<name>` (#410), so the charset is radio's, [a-z0-9-].
aw_portfolio_valid_name() {
  [[ "$1" =~ ^[a-z0-9][a-z0-9-]*$ ]]
}

aw_portfolio_names() {
  local f dir
  dir=$(aw_portfolio_dir)
  [[ -d "$dir" ]] || return 0
  for f in "$dir"/*.toml; do
    [[ -f "$f" ]] || continue
    basename "$f" .toml
  done | sort
}

# aw_portfolio_entries <name>
#
# The strings of the file's `repos` array, one per line. Basic ("…", with \"
# and \\ escapes) and literal ('…') strings; the array may span lines, and `#`
# comments are skipped. Fails, saying so on stderr, when the portfolio does not
# exist (1) or a line cannot be read (2).
aw_portfolio_entries() {
  local f
  f=$(aw_portfolio_file "$1")
  [[ -f "$f" ]] || { echo "Error: no portfolio '$1' (task-portfolio list)" >&2; return 1; }
  awk -v file="$f" '
    function fail(msg) { printf "Error: %s:%d: %s\n", file, NR, msg > "/dev/stderr"; failed = 1; exit 2 }
    function skipws() { while (pos <= length(s) && substr(s, pos, 1) ~ /[ \t]/) pos++ }
    function str(   q, out, c, e) {
      q = substr(s, pos, 1); pos++
      out = ""
      while (1) {
        if (pos > length(s)) fail("unterminated string")
        c = substr(s, pos, 1); pos++
        if (c == q) return out
        if (q == "\"" && c == "\\") {
          e = substr(s, pos, 1); pos++
          if (e == "\"" || e == "\\") { out = out e; continue }
          fail("unsupported escape \\" e " (only \\\" and \\\\)")
        }
        out = out c
      }
    }
    # The array body from pos: strings, commas, and the closing bracket.
    function items(   c) {
      while (1) {
        skipws()
        if (pos > length(s) || substr(s, pos, 1) == "#") return
        c = substr(s, pos, 1)
        if (c == "]") { pos++; inarr = 0; done = 1; return }
        if (c == ",") { pos++; continue }
        if (c == "\"" || c == "\047") { print str(); continue }
        fail("expected a quoted path, a comma or ]")
      }
    }
    {
      s = $0; sub(/\r$/, "", s); pos = 1
      if (inarr) { items(); next }
      skipws()
      if (pos > length(s) || substr(s, pos, 1) == "#") next
      # The [signals] table (#412): aw_portfolio_thresholds reads its keys.
      if (substr(s, pos) ~ /^\[[ \t]*signals[ \t]*\][ \t]*(#.*)?$/) {
        if (!done) fail("[signals] goes after the repos array")
        insig = 1; next
      }
      if (insig) {
        if (substr(s, pos) ~ /^[A-Za-z0-9_-]+[ \t]*=/) next
        fail("expected <threshold> = <whole number> in [signals]")
      }
      if (substr(s, pos, 1) == "[") fail("unknown table; the only one is [signals]")
      if (done) fail("unexpected text after the repos array")
      if (substr(s, pos) !~ /^repos[ \t]*=[ \t]*\[/) fail("expected repos = [")
      pos = index(s, "[") + 1
      inarr = 1
      items()
    }
    END {
      if (failed) exit 2
      if (inarr) fail("the repos array is not closed")
    }
  ' "$f"
}

# ~ and ~/… to $HOME; anything else as it is.
_aw_portfolio_expand_tilde() {
  # shellcheck disable=SC2088  # matching a literal ~ is the point
  case "$1" in
    "~")   printf '%s' "$HOME" ;;
    "~/"*) printf '%s/%s' "$HOME" "${1#\~/}" ;;
    *)     printf '%s' "$1" ;;
  esac
}

_aw_portfolio_is_glob() {
  case "$1" in *[\*\?\[]*) return 0 ;; esac
  return 1
}

# Whether <dir> is the top of a git worktree (main or linked), not a directory
# inside one.
_aw_portfolio_is_worktree_top() {
  local top real
  top=$(git -C "$1" rev-parse --show-toplevel 2>/dev/null) || return 1
  [[ -n "$top" ]] || return 1
  real=$(cd -P "$1" 2>/dev/null && pwd -P) || return 1
  top=$(cd -P "$top" 2>/dev/null && pwd -P) || return 1
  [[ "$real" == "$top" ]]
}

# Whether <dir> is in a linked worktree (#426): its git dir is not the repo's
# common dir. A submodule's `.git` is a file too, but its git dir is its own
# common dir, so this does not call it a worktree.
_aw_portfolio_is_linked_worktree() {
  local gitdir common
  gitdir=$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null) || return 1
  common=$(git -C "$1" rev-parse --git-common-dir 2>/dev/null) || return 1
  case "$common" in /*) : ;; *) common="$1/$common" ;; esac
  gitdir=$(cd -P "$gitdir" 2>/dev/null && pwd -P) || return 1
  common=$(cd -P "$common" 2>/dev/null && pwd -P) || return 1
  [[ "$gitdir" != "$common" ]]
}

# The main checkout of the repo holding <dir>, as a physical path. Physical,
# because git answers a linked worktree's common dir with symlinks resolved
# (/private/var on macOS) and a main worktree's relative to the path given
# (/var): one repo must come out as one path, whichever way it was named.
_aw_portfolio_main_root() {
  local root
  root=$(aw_main_repo_root "$1" 2>/dev/null) || return 1
  [[ -n "$root" ]] || return 1
  (cd -P "$root" 2>/dev/null && pwd -P)
}

# aw_portfolio_resolve_entry <entry>
#
# One `<status>\t<path>` line per thing the entry names: `repo\t<main root>`,
# `missing\t<path or pattern>`, `not-a-repo\t<path>`. A glob prints one `repo`
# line per repo it matches, each once, or one `missing` line when it matches
# none (a glob that matches only linked worktrees matches none).
aw_portfolio_resolve_entry() {
  local entry path match root any=0 seen=$'\n'
  entry="$1"
  path=$(_aw_portfolio_expand_tilde "$entry")
  if _aw_portfolio_is_glob "$path"; then
    # Unquoted on purpose, so the pattern globs; IFS is a newline only, which
    # no entry holds, so a path with spaces stays one word.
    local IFS=$'\n' restore_nullglob
    restore_nullglob=$(shopt -p nullglob || true)
    shopt -s nullglob
    # shellcheck disable=SC2206
    local matches=( $path )
    eval "$restore_nullglob"
    if [[ ${#matches[@]} -gt 0 ]]; then
      for match in "${matches[@]}"; do
        [[ -d "$match" ]] || continue
        _aw_portfolio_is_worktree_top "$match" || continue
        ! _aw_portfolio_is_linked_worktree "$match" || continue
        root=$(_aw_portfolio_main_root "$match") || continue
        # Once per root: two matches can name one repo (a symlink to it).
        case "$seen" in *$'\n'"$root"$'\n'*) continue ;; esac
        seen+="$root"$'\n'
        printf 'repo\t%s\n' "$root"
        any=1
      done
    fi
    [[ "$any" == 1 ]] || printf 'missing\t%s\n' "$path"
    return 0
  fi
  if [[ ! -e "$path" ]]; then
    printf 'missing\t%s\n' "$path"
  elif root=$(_aw_portfolio_main_root "$path"); then
    printf 'repo\t%s\n' "$root"
  else
    printf 'not-a-repo\t%s\n' "$path"
  fi
}

# aw_portfolio_repos <name>
#
# Every repo the portfolio resolves to, main checkouts, in entry order, each
# once. Fails as aw_portfolio_entries does.
aw_portfolio_repos() {
  local entries entry
  entries=$(aw_portfolio_entries "$1") || return $?
  [[ -n "$entries" ]] || return 0
  while IFS= read -r entry; do
    [[ -n "$entry" ]] || continue
    aw_portfolio_resolve_entry "$entry"
  done <<<"$entries" | awk -F '\t' '$1 == "repo" && !seen[$2]++ { print $2 }'
}

# The delivery-signal thresholds and their defaults (#412), in the order the
# digest names them. The defaults live here and nowhere else.
_AW_PORTFOLIO_THRESHOLDS='review_days=3 idle_hours=24 drought_days=7 queue_days=7'

# aw_portfolio_thresholds <name>
#
# One `<key>\t<value>\t<source>` line per threshold, every one of them: the
# value the portfolio's [signals] table sets (source `set`), else the default
# (`default`). Fails, saying so on stderr, as aw_portfolio_entries does, and on
# an unknown key or a value that is not a whole number (2).
aw_portfolio_thresholds() {
  local f
  aw_portfolio_entries "$1" >/dev/null || return $?
  f=$(aw_portfolio_file "$1")
  awk -v file="$f" -v defaults="$_AW_PORTFOLIO_THRESHOLDS" '
    function fail(msg) { printf "Error: %s:%d: %s\n", file, NR, msg > "/dev/stderr"; failed = 1; exit 2 }
    BEGIN {
      n = split(defaults, pairs, " ")
      for (i = 1; i <= n; i++) { split(pairs[i], kv, "="); key[i] = kv[1]; val[kv[1]] = kv[2]; src[kv[1]] = "default" }
    }
    { l = $0; sub(/\r$/, "", l); sub(/^[ \t]+/, "", l) }
    l ~ /^\[[ \t]*signals[ \t]*\][ \t]*(#.*)?$/ { insig = 1; next }
    !insig || l == "" || l ~ /^#/ { next }
    {
      k = l; sub(/[ \t]*=.*/, "", k)
      v = l; sub(/^[^=]*=[ \t]*/, "", v); sub(/[ \t]*(#.*)?$/, "", v)
      if (!(k in val)) fail("unknown threshold " k " (known: review_days, idle_hours, drought_days, queue_days)")
      if (v !~ /^[0-9]+$/) fail(k " must be a whole number, got: " v)
      val[k] = v + 0; src[k] = "set"
    }
    END {
      if (failed) exit 2
      for (i = 1; i <= n; i++) printf "%s\t%s\t%s\n", key[i], val[key[i]], src[key[i]]
    }
  ' "$f"
}

# The digest's daily history (#412): <dir>/<name>/history/<YYYY-MM-DD>.json.
# Beside the .toml, in the directory the director of #410 works in.
aw_portfolio_history_dir() {
  printf '%s/history' "$(aw_portfolio_workspace "$1")"
}

# The director's workspace (#413): <dir>/<name>/, beside the .toml. task-director
# runs the director there; the history and the handoff note live in it.
aw_portfolio_workspace() {
  printf '%s/%s' "$(aw_portfolio_dir)" "$1"
}

# The director's handoff note (#413), in task-monitor-queue's handoff format.
aw_portfolio_handoff_file() {
  printf '%s/handoff.md' "$(aw_portfolio_workspace "$1")"
}

# aw_portfolio_containing <repo>...
#
# Every portfolio holding any of the repos, one name per line, sorted, each
# once (#414). A repo is named by any path inside it, a worktree included: it is
# compared by its main checkout, as aw_portfolio_repos resolves entries. A path
# in no git repo matches nothing. A portfolio whose file cannot be read is
# skipped, saying so on stderr: one bad file must not cost every PM its
# director.
aw_portfolio_containing() {
  local want="" repo root name repos
  for repo in "$@"; do
    root=$(_aw_portfolio_main_root "$repo") || continue
    want="${want}${root}"$'\n'
  done
  [[ -n "$want" ]] || return 0
  while IFS= read -r name; do
    # A hand-made file whose name is no radio role segment has no director.
    aw_portfolio_valid_name "$name" || continue
    if ! repos=$(aw_portfolio_repos "$name"); then
      echo "Warning: skipping portfolio '$name': its file cannot be read" >&2
      continue
    fi
    [[ -n "$repos" ]] || continue
    if awk 'NR == FNR { want[$0] = 1; next } ($0 in want) { found = 1; exit } END { exit !found }' \
        <(printf '%s' "$want") <(printf '%s\n' "$repos"); then
      printf '%s\n' "$name"
    fi
  done < <(aw_portfolio_names)
}

# aw_portfolio_director_roles <repo>...
#
# The radio roles of the directors above the repos (#414), `director-<name>`
# for each portfolio aw_portfolio_containing names, space-separated on one
# line; nothing when the repos are in no portfolio. task-pm exports it as
# TASK_FORCE_DIRECTOR_ROLES.
aw_portfolio_director_roles() {
  aw_portfolio_containing "$@" | awk 'NF { printf "%s%s", (n++ ? " " : ""), "director-" $0 }'
}

# aw_portfolio_name_clashes <name>
#
# The portfolio's members that share a repo name (#427): two clones of one
# remote in different parent folders are both `<name>`, so they share one PM
# address, queue and handoff note. One `<repo-name>\t<path>\t<path>...` line per
# shared name, the paths in entry order; nothing when every name is its own.
# Fails as aw_portfolio_entries does.
aw_portfolio_name_clashes() {
  local repos root
  repos=$(aw_portfolio_repos "$1") || return $?
  [[ -n "$repos" ]] || return 0
  while IFS= read -r root; do
    [[ -n "$root" ]] || continue
    printf '%s\t%s\n' "$(aw_main_repo_name "$root")" "$root"
  done <<<"$repos" | awk -F '\t' '
    !($1 in paths) { order[++n] = $1 }
    { paths[$1] = paths[$1] "\t" $2; count[$1]++ }
    END { for (i = 1; i <= n; i++) if (count[order[i]] > 1) print order[i] paths[order[i]] }'
}
