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
#   - a glob keeps only the matches that are the top of a git worktree (main or
#     linked), each resolved the same way. A plain directory, or a subdirectory
#     of a repo, matched by a glob is skipped silently;
#   - a path that does not exist, or a glob that matches nothing, is `missing`;
#     an existing path in no git repo is `not-a-repo`.
# A repo may be in several portfolios, and twice in one: it is listed once.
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
# line per repo it matches, or one `missing` line when it matches none.
aw_portfolio_resolve_entry() {
  local entry path match root any=0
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
        root=$(_aw_portfolio_main_root "$match") || continue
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
