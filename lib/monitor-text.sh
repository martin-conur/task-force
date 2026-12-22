#!/usr/bin/env bash
# Plain-text extraction for the task-monitor snapshot (#273).
#
# This file is meant to be sourced, not executed.
#
# Every function here reads markdown on stdin and prints one line: the
# paragraph's lines joined by single spaces, trimmed. Line-oriented awk on
# purpose. The bodies are issue and PR bodies, which run to kilobytes of UTF-8,
# and a bash `${var//pat/rep}` over a string that size is what hung task-remove
# under /bin/bash 3.2 (#266).
#
# Exports:
#   tm_first_paragraph      -> the first prose paragraph of a markdown body
#   tm_pr_summary           -> a PR body's `## Summary`, else the first prose
#                              paragraph after its `Closes #N` / `Closes PROJ-42`
#                              line, else its first prose paragraph
#   tm_strip_frontmatter    -> the body with a leading `---` … `---` block removed
#   tm_board_digest         -> a snapshot document as the capped text digest a
#                              fresh PM start prints (#301)
#   tm_portfolio_digest     -> a --portfolio snapshot document as the capped
#                              portfolio digest (#412)

# What counts as prose: not a heading, not an HTML comment, not a fence, not a
# horizontal rule. A paragraph ends at a blank line or at the next non-prose line.
_TM_AWK_COMMON='
  function trim(s) { sub(/^[ \t\r]+/, "", s); sub(/[ \t\r]+$/, "", s); return s }
  function skip(l) {
    return (l ~ /^#/ || l ~ /^<!--/ || l ~ /^```/ || l ~ /^(---|\*\*\*|___)$/)
  }
  # With prose=1 a paragraph that is only a link, "Label: <url>" or a "Closes …"
  # line is dropped and the search goes on (#299): a jira PR body opens with
  # "JIRA: <url>", which says nothing about the change.
  function link(p) { return (p ~ /^<?https?:\/\/[^ \t]+>?$/ || p ~ /^\[[^()]+\]\(https?:\/\/[^ \t)]+\)$/) }
  function junk(p,   q) {
    q = p; sub(/^[^ \t:]+([ \t]+[^ \t:]+)*:[ \t]+/, "", q)
    return (link(p) || link(q) ||
            tolower(p) ~ /^(close[sd]?|fix(e[sd])?|resolve[sd]?):?[ \t]+([^ \t]*#[0-9]+|[a-z][a-z0-9_]*-[0-9]+|<?https?:\/\/[^ \t]+>?)[.,]?$/)
  }
  function emit() {
    if (out == "") return
    if (prose && junk(out)) { out = ""; return }
    print out; done = 1
  }
  # A list item starts a block of its own, so a body that opens with a list
  # yields its first item rather than the whole list run together.
  function item(l) { return (l ~ /^([-*+]|[0-9]+[.)])[ \t]/) }
  function unmark(l) { sub(/^([-*+]|[0-9]+[.)])[ \t]+/, "", l); return l }
'

tm_first_paragraph() { _tm_first_paragraph 0; }

# The same, skipping link-only and `Closes …`-only paragraphs: for a PR body
# with no `## Summary`. Prints nothing when no paragraph has real prose.
tm_first_prose() { _tm_first_paragraph 1; }

_tm_first_paragraph() {
  awk -v prose="$1" "$_TM_AWK_COMMON"'
    done { next }
    { l = trim($0) }
    l == "" { emit(); next }
    skip(l) { emit(); next }
    item(l) { emit(); if (done) next; l = unmark(l) }
    { out = (out == "" ? l : out " " l) }
    END { if (!done) emit() }
  '
}

tm_strip_frontmatter() {
  awk '
    NR == 1 && $0 ~ /^---[ \t\r]*$/ { infm = 1; next }
    infm && $0 ~ /^---[ \t\r]*$/    { infm = 0; next }
    !infm { print }
  '
}

# The worker prompts ask for `## Summary` first in every PR body (#272 sub-issue
# 2): two or three plain sentences for the user. Older PRs have none, and on
# this repo their first paragraph is the `Closes #N` line itself, which is why
# the fallback starts after it rather than at the top. A jira PR closes a key or
# a browse URL rather than `#N` (#299).
tm_pr_summary() {
  local body summary
  body=$(cat)
  summary=$(printf '%s\n' "$body" | awk "$_TM_AWK_COMMON"'
    done { next }
    { l = trim($0) }
    !insec && tolower(l) ~ /^##[ \t]+summary[ \t]*$/ { insec = 1; next }
    !insec { next }
    l ~ /^#/ { emit(); exit }
    l == "" { if (out != "") { emit() } ; next }
    skip(l) { next }
    item(l) { emit(); if (done) next; l = unmark(l) }
    { out = (out == "" ? l : out " " l) }
    END { if (!done) emit() }
  ')
  if [[ -z "$summary" ]]; then
    summary=$(printf '%s\n' "$body" | awk '
      found { print; next }
      tolower($0) ~ /(close[sd]?|fix(e[sd])?|resolve[sd]?):?[ \t]+([^ \t]*#[0-9]+|[^ \t]*\/browse\/[a-z][a-z0-9_]*-[0-9]+|[a-z][a-z0-9_]*-[0-9]+([^a-z0-9_-]|$))/ { found = 1 }
    ' | tm_first_prose)
  fi
  if [[ -z "$summary" ]]; then
    summary=$(printf '%s\n' "$body" | tm_first_prose)
  fi
  printf '%s\n' "$summary"
}

# The board digest (#301): a snapshot document on stdin, its first repo printed
# as at most <cap> lines (default 40), then the previous PM's handoff note, if
# there is one, as at most <note-cap> lines (default 20). The cap is what keeps
# a big repo from flooding the context a fresh PM opens with. The text itself
# comes from lib/monitor-digest.jq; this only caps it.
tm_board_digest() {
  local cap="${1:-40}" note_cap="${2:-20}" doc lib
  lib="$(dirname "${BASH_SOURCE[0]}")"
  doc=$(cat)
  printf '%s\n' "$doc" | jq -r -L "$lib" --arg part board -f "$lib/monitor-digest.jq" | _tm_cap "$cap" \
    '… %d more line(s): run task-monitor-snapshot --local, or open task-monitor, for the rest.'
  printf '%s\n' "$doc" | jq -r -L "$lib" --arg part handoff -f "$lib/monitor-digest.jq" | _tm_cap "$note_cap" \
    '  … %d more line(s): task-monitor-queue handoff show prints the whole note.'
}

# The portfolio digest (#412): a --portfolio snapshot document on stdin, each
# repo as at most <repo-cap> lines (default 10) and its PM's handoff note as at
# most <note-cap> (default 6), the whole at most <cap> lines (default 200), so
# a ten-repo portfolio still fits a context. Then the previous director's note
# (#413), if there is one, as at most <director-cap> lines (default 20), after
# the cap so a long portfolio never pushes it out. The text comes from
# lib/portfolio-digest.jq; this only caps the whole.
tm_portfolio_digest() {
  local repo_cap="${1:-10}" note_cap="${2:-6}" cap="${3:-200}" director_cap="${4:-20}" lib doc
  lib="$(dirname "${BASH_SOURCE[0]}")"
  doc=$(cat)
  printf '%s\n' "$doc" | jq -r -L "$lib" --argjson repo_cap "$repo_cap" --argjson note_cap "$note_cap" \
    --arg part digest -f "$lib/portfolio-digest.jq" | _tm_cap "$cap" \
    '… %d more line(s): run task-monitor-snapshot --portfolio <name> --local for the JSON.'
  # A note jq cannot render is said to be there, never dropped in silence.
  local note name
  if note=$(printf '%s\n' "$doc" | jq -r -L "$lib" --argjson repo_cap "$repo_cap" --argjson note_cap "$note_cap" \
              --arg part handoff -f "$lib/portfolio-digest.jq" 2>/dev/null); then
    [[ -z "$note" ]] || printf '%s\n' "$note" | _tm_cap "$director_cap" \
      '  … %d more line(s): task-monitor-queue handoff show --portfolio <name> prints the whole note.'
  else
    name=$(printf '%s\n' "$doc" | jq -r '.portfolio.name // empty' 2>/dev/null) || name=""
    printf '[handoff] The previous director left a note that could not be read: task-monitor-queue handoff show --portfolio %s\n' \
      "${name:-<name>}"
  fi
}

# At most <cap> lines of stdin. When there are more, the last line kept is
# replaced by <format>, which takes the count of lines left out.
_tm_cap() {
  awk -v cap="$1" -v fmt="$2" '
    { line[NR] = $0 }
    END {
      if (NR <= cap) { for (i = 1; i <= NR; i++) print line[i]; exit }
      for (i = 1; i < cap; i++) print line[i]
      printf fmt "\n", NR - cap + 1
    }
  '
}
