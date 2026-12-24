# The board digest a fresh PM start prints (#301): the first repo of a
# task-monitor snapshot (docs/task-monitor-schema.md) as plain text lines.
#
# Input: one snapshot document, and `--arg part board|handoff`. Output: raw
# lines, uncapped; tm_board_digest in lib/monitor-text.sh caps them. Attention
# comes first and Done last, so a cap cuts the oldest news, never the signal. Every value is a snapshot field:
# nothing here derives task-force state of its own.

include "monitor-common";

def item_label: .label // .ref // "?";

# The words task-monitor shows for a collector `status` (ui.rs status_words).
def status_words:
  {"implementing": "implementing", "pr-open": "open", "under-review": "under review",
   "changes-requested": "changes requested", "re-review": "re-review requested",
   "waiting-merge": "reviewed, waiting merge", "merged": "merged, not cleaned up",
   "closed": "closed unmerged"}[. // ""] // (. // "?");

def first_sentence:
  if . == null or . == "" then null
  else (capture("^(?<s>.*?[.!?])(\\s|$)") // {s: .}).s end;

.generated_at as $now
| .repos[0] as $r
# One PM's view (task-monitor-snapshot --pm-role, #415): set when the repo
# has stream PMs, and then the other PMs' work is left out, so say so.
| ($r.pm_view.others // []) as $others
| ($r.pm_view.stream // null) as $stream
| if $r == null then empty
  elif $part == "handoff" then
    # The previous PM's note (task-monitor-queue handoff write), with its age.
    ($r.handoff // empty)
    | "[handoff] Note from the previous PM"
      + ([.agent, .role] | map(select(. != null and . != "")) | if length > 0 then " (\(join(", ")))" else "" end)
      + (if .written_at then ", written \(age(.written_at; $now)) ago (\(.written_at))" else "" end) + ":",
      (.text | split("\n")[] | if . == "" then "" else "  " + . end)
  else
  "[board] \($r.name)"
    + (if $stream then " stream \($stream) (\($r.pm_view.role))" else "" end)
    + ": what task-monitor knows, read from disk with no forge call"
    + (if $r.forge.fetched_at then " (PR state as of \(age($r.forge.fetched_at; $now)) ago)"
       else " (the forge has not been asked yet)" end) + ".",
    (if ($others | length) > 0 then
       "Other PMs on this repo, whose work is not listed here: "
       + ($others | map("\(.role) (\(.in_flight) in flight)") | join(", ")) + "."
     else empty end),
    (if $r.attention.active then
       "Attention: " + ([$r.attention.signals[].text] | join(" · "))
     else empty end),
    (if ($r.in_flight | length) > 0 then
       "In flight (\($r.in_flight | length)):",
       ($r.in_flight[]
        | "  \(item_label) \(.title // .slug // "" | clip(90))"
          + (if .pr then " (PR #\(.pr.number // "?")\(if .pr.is_draft then ", draft" else "" end))" else "" end)
          + ": \(.status | status_words)")
     else "In flight: nothing." end),
    (if ($r.next.items | length) > 0 then
       "Next (\(if $r.next.source == "queue" then (if $stream then "this stream's queue" else "PM queue" end)
                elif ($others | length) > 0 then "tracker backlog, shared by every PM on this repo"
                else "tracker backlog" end)):",
       ($r.next.items | to_entries[]
        | "  \(.key + 1). \(.value | item_label) \(.value.title // "" | clip(90))"
          + (if .value.note then ": \(.value.note | clip(120))" else "" end))
     elif $stream then "Next: nothing in this stream's queue. The tracker backlog is shared by every PM on this repo."
     else "Next: nothing queued." end),
    (if ($r.done.items | length) > 0 then
       "Done\(if ($others | length) > 0 then ", every PM's" else "" end) (the last \($r.done.window_hours // 24)h, or the last \($r.done.min_items // 10) if that is more):",
       ($r.done.items[]
        | "  \(item_label) \(.title // "" | clip(90))"
          + (if .pr.number then " (PR #\(.pr.number))" else "" end)
          + ((.description // .summary | first_sentence) as $s | if $s then ": \($s | clip(160))" else "" end))
     else "Done: nothing merged recently." end)
  end
