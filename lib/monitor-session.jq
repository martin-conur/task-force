# A radio session file as a task-monitor snapshot session object (#273). Shared
# by lib/monitor-assemble.jq (a repo's PM, workers, reviewers) and the
# snapshot's top-level directors (#413). Loaded with `include "monitor-session";`
# and `jq -L lib/`. A module cannot see its includer's --arg values, so $now and
# the kiro busy window are parameters here.

def nonempty: if . == null or . == "" then null else . end;

# A kiro turn that dies on an API error fires no `stop` (#322), so its `busy`
# outlives it. While a turn runs, every tool call refreshes the heartbeat
# (`radio heartbeat` on postToolUse), so a kiro `busy` that no hook has touched
# for $stale seconds is probably sitting idle on an error. bin/radio's send
# wakes such a role by the same window. Claude's Stop is reliable.
def busy_stale($s; $now; $stale):
  $s.AGENT == "kiro" and $s.STATE == "busy"
  and (($s.LAST_HEARTBEAT // "") as $hb
       | $hb != "" and (($now | fromdateiso8601) - ($hb | fromdateiso8601) > $stale));

# Whether its wakes auto-submit (#385): AUTO_SUBMIT=1, unless a runtime
# `radio auto-submit on --for/--until` has passed its AUTO_SUBMIT_UNTIL, which
# radio clears only at the next send or check.
def auto_submit($s; $now):
  $s.AUTO_SUBMIT == "1"
  and (($s.AUTO_SUBMIT_UNTIL // "") as $u
       | $u == "" or (($u | fromdateiso8601) > ($now | fromdateiso8601)));

# A heartbeat older than `radio orphans`' threshold (1h) means the tab is gone:
# a crashed tab leaves STATE=awaiting behind forever (bin/radio, cmd_send).
def fresh($now): (. // "") as $hb
  | $hb != "" and (($now | fromdateiso8601) - ($hb | fromdateiso8601) < 3600);
# Shared with the snapshot's directors (#413), whose `stale` is its negation.

# $S is every session file, {role: {KEY: value}}; null when <role> has none.
def session_obj($S; $role; $now; $stale):
  $S[$role] as $s
  | if $s == null then null else
      {role: $role, state: ($s.STATE | nonempty), last_heartbeat: ($s.LAST_HEARTBEAT | nonempty),
       busy_stale: busy_stale($s; $now; $stale),
       tab: ($s.TAB | nonempty), tab_id: ($s.TAB_ID | nonempty),
       zellij_session: ($s.ZELLIJ_SESSION | nonempty), agent: ($s.AGENT | nonempty),
       profile: ($s.PROFILE | nonempty),
       auto_submit: auto_submit($s; $now),
       auto_submit_until: (if auto_submit($s; $now) then ($s.AUTO_SUBMIT_UNTIL | nonempty) else null end)}
    end;
