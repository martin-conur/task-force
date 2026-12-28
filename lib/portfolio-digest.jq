# The portfolio digest (#412): `task-monitor-snapshot --portfolio NAME --brief`,
# the director's starting picture of a whole portfolio (epic #410).
#
# Input: one snapshot document from a --portfolio run, so every repo carries
# `delivery`, `--argjson repo_cap N --argjson note_cap N`, and `--arg part
# digest|handoff`: the digest, or the previous director's note (#413). Output: raw
# lines. Each repo's block (PM, counts, signals, trend) is at most <repo_cap>
# lines and its handoff note at most <note_cap>; tm_portfolio_digest in
# lib/monitor-text.sh caps the whole. Every value is a snapshot field: nothing
# here derives task-force state of its own.

include "monitor-common";

# At most <n> lines; past that, the last one kept says how many were cut.
def cap($n; $more):
  if length > $n then (length - $n + 1) as $k | .[:$n - 1] + ["  … \($k) more line(s)\($more)"]
  else . end;

def plural($n; $w): "\($n) \($w)\(if $n == 1 then "" else "s" end)";

# The trend's metrics, in the order they print.
def trend_metrics:
  [["in_flight", "in flight"], ["next", "next"], ["merged_7d", "merged 7d"],
   ["stale_prs", "stale PRs"], ["idle_workers", "idle workers"],
   ["open_after_merge", "open after merge"], ["stale_queue", "stale queue"]];

.generated_at as $now
| (.portfolio.thresholds // {}) as $t
| if $part == "handoff" then
    # The previous director's note (#413), task-monitor-queue handoff write
    # --portfolio, with its age: what a fresh director start prints last.
    (.portfolio.handoff // empty)
    | "[handoff] Note from the previous director"
      + ([.agent, .role] | map(select(. != null and . != "")) | if length > 0 then " (\(join(", ")))" else "" end)
      + (if .written_at then ", written \(age(.written_at; $now)) ago (\(.written_at))" else "" end) + ":",
      (.text | split("\n")[] | if . == "" then "" else "  " + . end)
  else
  "[portfolio] \(.portfolio.name // "?"): \(plural(.repos | length; "repo")), "
  + (if .mode == "local" then "read from disk with no forge call" else "PR state fresh from the forge" end)
  + ", at \($now).",
  "Thresholds: in review \($t.review_days)d · idle \($t.idle_hours)h · no merge \($t.drought_days)d · queued \($t.queue_days)d.",
  ( .repos[]
    | . as $r
    | (.delivery // {}) as $d
    | "",
      # Same-named clones (#427) are told apart by their path.
      ( [ "== \(.name) (\(.loadout // "not initialized"))\(if .name_clash != null then " at \(.name_clash.path)" else "" end) ==",
          ( "PM: "
            # A same-named clone that does not own pm-<name> (#427): its PM
            # address is the other clone's, so it has none of its own.
            + (if .name_clash != null and (.name_clash.is_owner | not) then
                 (if .name_clash.owner == null then "none: no pm-\(.name) session names a clone of this name"
                  else "none of its own: pm-\(.name) is \(.name_clash.owner)'s" end)
               elif .pm.alias_of != null then "via \(.pm.alias_of)" + (if $d.pm_live then "" else ", not live" end)
               elif .pm.state == null then "no session"
               elif $d.pm_live then "live (\(.pm.state), heard from \(age(.pm.last_heartbeat; $now) // "?") ago)"
               else "not live (\(.pm.state), last heard \(age(.pm.last_heartbeat; $now) // "?") ago)" end) ),
          # Each stream PM (task-pm --stream, #415) is a unit of its own: an
          # address the director can send a directive to.
          ( (.streams // [])[]
            | "Stream \(.name): \(.role) "
              + (if .live then "live" elif .pm.state == null then "no session"
                 else "not live (last heard \(age(.pm.last_heartbeat; $now) // "?") ago)" end)
              + " · \(.in_flight) in flight · \(.next.items | length) queued" ),
          ( "Work: \(.in_flight | length) in flight · \(.next.items | length) next"
            + (if .next.source == "queue" then " (PM queue)" elif .next.source == "tracker" then " (tracker backlog)" else "" end)
            + (if $d.merges == null then " · merges unknown (the forge has not answered)"
               else " · merged \($d.merges.last_24h) in 24h, \($d.merges.last_7d) in 7d" end)
            + (if .forge.stale and .forge.fetched_at != null then " · PR state \(age(.forge.fetched_at; $now)) old" else "" end) ),
          ( if (($d.signals // []) | length) == 0 then "Signals: none."
            # A name clash names whole paths, which a clip would cut.
            else ($d.signals[] | "⚠ " + (if .kind == "name-clash" then .text else (.text | clip(160)) end)) end ),
          ( $d.trend // empty
            | .counts as $prior
            | [trend_metrics[] | . as [$k, $w]
               | ($prior[$k]) as $a | ($d.counts[$k]) as $b
               | select($a != null and $b != null and $a != $b)
               | "\($w): \($a) → \($b)"] as $changes
            | "Trend since \(.since): " + (if ($changes | length) == 0 then "no change." else ($changes | join(" · ")) end) )
        ] | cap($repo_cap; "") | .[] ),
      ( .handoff // empty
        | [ "Handoff"
            + ([.role, .agent] | map(select(. != null and . != "")) | if length > 0 then " (\(join(", ")))" else "" end)
            + (if .written_at then ", written \(age(.written_at; $now)) ago" else "" end) + ":",
            (.text | split("\n")[] | if . == "" then "" else "  " + . end) ]
          | cap($note_cap; ": task-monitor-queue handoff show --repo \($r.root)") | .[] ) )
  end
