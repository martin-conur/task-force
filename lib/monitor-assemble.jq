# Assembles one repo object of the task-monitor snapshot (#273). Run by
# bin/task-monitor-snapshot with `jq -n -f`; see that file for the inputs, and
# docs/task-monitor-schema.md for the output.
#
# Everything here is a join over data bin/task-monitor-snapshot already read:
# no I/O, no forge, so --local and full runs assemble identically.

include "monitor-session";

# A PR title with the item's label in front of it (#299). On jira the commit
# and PR-title convention is `<KEY>: …`, and the board prints the label before
# the title, so the row would read `ML-450 ML-450: …`. Drop a leading
# `ML-450`, `[ML-450]` or `ml-450` and the `:` / `-` / `—` / space after it.
# Only a whole label counts (`ML-4500` is not `ML-450`), and a title that is
# nothing but the label stays as it is. Not `$label`: jq 1.6 reserves it.
def strip_label($lbl):
  if . == null or $lbl == null or $lbl == "" then . else
    (ascii_downcase) as $t | ($lbl | ascii_downcase) as $l
    | (if ($t | startswith("[" + $l + "]")) then .[($l | length) + 2:]
       elif ($t | startswith($l)) then .[($l | length):] | (if . == "" or test("^[\\s:—-]") then . else null end)
       else null end) as $rest
    | if $rest == null then . else
        ($rest | sub("^[\\s:—-]+"; "")) as $r | if $r == "" then . else $r end
      end
  end;

# Whether a radio role belongs to repo <r>. Role names are task-force's own:
# pm-<repo>, worker-<repo>-<slug>, reviewer-<repo>-pr<N>.
def role_of($r):
  . == ("pm-" + $r)
  or startswith("worker-" + $r + "-")
  or startswith("reviewer-" + $r + "-");

# The intents that move a PR through review, and the subset that settles a
# review: a review-complete-* is waiting on the PM until one of the PM's own
# answers follows it.
def review_intents:
  ["review-requested", "re-review-requested", "changes-requested",
   "review-complete-clean", "review-complete-with-findings", "approved-and-merged"];
def decision_intents:
  ["review-complete-clean", "review-complete-with-findings", "changes-requested", "approved-and-merged"];
def among($set): . as $x | $set | index([$x]) != null;

# A radio session file as a snapshot session object: lib/monitor-session.jq,
# shared with the snapshot's directors (#413). $now and $kiro_busy_stale are
# this program's arguments.
def session_obj($S; $role): session_obj($S; $role; $now; $kiro_busy_stale);

# Message order. created_at has one-second resolution, and a radio id does NOT
# break the tie: after the timestamp it carries the sender and a random suffix,
# so two messages sent in the same second sort by chance. `seq` is the message's
# position among the radio log's `send id=` lines, which radio appends in send
# order; a message the log no longer holds (it keeps its last ~512KB) sorts
# after any that it does in that second, then by id.
def msg_order: [.created_at, (.seq // 1e18), .id];

def status($pr; $last_review; $has_reviewer):
  if $pr == null then "implementing"
  elif $pr.state == "MERGED" then "merged"
  elif $pr.state == "CLOSED" then "closed"
  else ($last_review.intent // null) as $i
    | if $i == null or $i == "review-requested" then
        (if $has_reviewer then "under-review" else "pr-open" end)
      elif $i == "re-review-requested" then "re-review"
      elif $i == "changes-requested" then "changes-requested"
      elif ($i | startswith("review-complete-")) then "waiting-merge"
      elif $i == "approved-and-merged" then "merged"
      else "pr-open" end
  end;

($sessions[0] // {}) as $S
| ("pm-" + $name) as $pm_role
| [$names[] | select(startswith($name + "-"))] as $longer
# The longest repo name wins: `worker-task-force-x` is task-force's, not task's.
| def mine: role_of($name) and ([. as $role | $longer[] as $l | $role | role_of($l)] | any | not);

[$messages[] | select(((.from // "") | mine) or ((.to // "") | mine))]
  | sort_by(msg_order) as $msgs

# Is PR <n> (a string) still open? Only the forge can say. With no answer yet —
# a repo whose first full run has not happened — nothing counts as open: every
# review a mailbox still remembers would otherwise light the repo up at once,
# and a light that fires for anything but a real signal is #272's anti-goal.
| def pr_open($n):
    $open_prs != null and ([$open_prs[] | .number | tostring] | index([$n]) != null);

# Reviewers, from their sidecars and their sessions alike: a reviewer whose
# session is gone but whose worktree remains is still attached, and vice versa.
( [ ($reviewer_infos[] | .pr),
    ($S | keys[] | select(startswith("reviewer-" + $name + "-pr")) | select(mine)
        | ltrimstr("reviewer-" + $name + "-pr")) ]
  | unique
  # `pr` is a number in the document (#307); the string `$n` stays the key a
  # reviewer is matched to its item by, against `$prn` below.
  | map(. as $n | ("reviewer-" + $name + "-pr" + $n) as $role
        | {key: $n, pr: ($n | tonumber? // null), role: $role, session: session_obj($S; $role)}) ) as $reviewers

| [ $inflight[]
    | ("worker-" + $name + "-" + .slug) as $wrole
    | .item.label as $item_label
    # No PR found by head branch: fall back to the PR the worker named in its
    # own review-requested, so a renamed branch still shows its review state.
    | (.pr // ([$msgs[] | select(.from == $wrole and .pr != null)] | last
               | if . == null then null else
                   {number: (.pr | tonumber? // null), url: null, title: null, state: null,
                    is_draft: false, head: null, summary: null, merged_at: null, merge_sha: null}
                 end)) as $pr
    | ($pr.number | if . == null then null else tostring end) as $prn
    | [$reviewers[] | select(.key == $prn) | del(.key)] as $revs
    | ([$msgs[] | select($prn != null and .pr == $prn) | select(.intent | among(review_intents))] | last) as $last_review
    | ([$msgs[] | select(.from == $wrole or .to == $wrole or ($prn != null and .pr == $prn))] | last) as $last
    | { slug, ref, branch, base, worktree,
        # The PM that dispatched it (#415): the sidecar's PM_ROLE=, which only
        # a stream PM's worker has; else the repo's default PM.
        pm_role: (.pm_role // $pm_role),
        label: .item.label, number: .item.number, url: .item.url,
        title: (if ($pr.title // null) != null then ($pr.title | strip_label($item_label)) else .item.title end),
        description: (($pr.summary // null) // .item.description),
        item: .item,
        pr: $pr,
        status: status($pr; $last_review; ($revs | length > 0)),
        last_intent: (if $last == null then null else
                        {intent: $last.intent, from: $last.from, to: $last.to, pr: ($last.pr | tonumber? // null), at: $last.created_at} end),
        session: session_obj($S; $wrole),
        tab_id: .tab_id,
        # The sidecar's PROFILE= (#355), else the one its session recorded.
        profile: (.profile // (session_obj($S; $wrole) | if . == null then null else .profile end)),
        reviewers: $revs } ] as $in_flight

| ([$in_flight[] | .ref, .item.ref | select(. != null)]) as $if_refs
| ([$in_flight[] | .number | select(. != null)]) as $if_numbers
| ([$in_flight[] | .url | select(. != null)]) as $if_urls
# A Next item already in flight, by any PM of the repo, is not next.
| def not_in_flight:
    select((.ref | among($if_refs)) | not)
    | select(.number == null or ((.number | among($if_numbers)) | not))
    | select(.url == null or ((.url | among($if_urls)) | not));
  [ $next[] | not_in_flight ]
  | (if $next_source == "queue" then . else .[:$next_limit] end) as $next_items

# --- streams (#415): the repo's stream PMs, task-pm --stream. Each has its own
# session, inbox, queue and note; its workers are the in-flight items whose
# pm_role is its role. The tracker backlog is not split: it stays the repo's.
# A stream with nothing left (no live session, no queue, no note, no worker,
# no unread mail) is dropped, so one tried once does not haunt every digest:
# its files are all gone or empty, and a later `task-pm --stream` brings it back.
| def inbox_count($role): [$messages[] | select(.box == "inbox" and .mailbox == $role)] | length;
  [ ($streams // [])[]
    | .role as $srole
    | ([.next[] | not_in_flight]) as $sitems
    | { name, role,
        pm: ((session_obj($S; $srole) // {role: $srole, state: null, last_heartbeat: null, busy_stale: false,
                                          tab: null, tab_id: null, zellij_session: null, agent: null,
                                          profile: null, auto_submit: false, auto_submit_until: null})
             + {alias_of: null, unread: inbox_count($srole)}),
        live: ($S[$srole].LAST_HEARTBEAT | fresh($now)),
        in_flight: ([$in_flight[] | select(.pm_role == $srole)] | length),
        next: {source: (if ($sitems | length) == 0 then "none" else .next_source end), items: $sitems},
        handoff,
        _queued: (.next | length) }
    | select(.live or ._queued > 0 or .handoff != null or .in_flight > 0 or .pm.unread > 0)
    | del(._queued) ] as $stream_objs

# --- attention: exactly three signals (#272), the unread inbox counted per PM
# since streams (#415). Nothing else lights a repo.
| ($S[$pm_role].ALIAS | nonempty) as $alias_of
# An alias owns no inbox: radio's alias hop delivers its mail into the
# primary's, and `register-alias` folds in anything that queued before. So the
# primary's own inbox already holds the alias's mail, and the alias repo
# reports 0 with alias_of set — that is the whole of "--also counts toward the
# primary".
| (if $alias_of != null then 0 else
     [$messages[] | select(.box == "inbox" and .mailbox == $pm_role)] | length
   end) as $unread
| ([$msgs[] | select(.pr != null) | select(.intent | among(decision_intents))]
   | group_by(.pr)
   | map(sort_by(msg_order) | last)
   | map(select(.intent | startswith("review-complete-")) | .pr)
   | map(select(pr_open(.)))) as $waiting_prs
| ([$S | to_entries[]
    | select(.key | startswith("worker-")) | select(.key | mine)
    | select(.value.STATE == "awaiting" and (.value.LAST_HEARTBEAT | fresh($now)))
    | {role: .key, slug: (.key | ltrimstr("worker-" + $name + "-")),
       last_heartbeat: (.value.LAST_HEARTBEAT | nonempty)}]) as $awaiting
| ( (if $unread > 0 then [{kind: "unread-inbox", count: $unread, text: "✉ \($unread) unread"}] else [] end)
  + (if ($waiting_prs | length) > 0 then
       [{kind: "review-waiting-merge", prs: ($waiting_prs | map(tonumber? // empty)),
         text: "\($waiting_prs | length) review\(if ($waiting_prs | length) > 1 then "s" else "" end) waiting merge"}]
     else [] end)
  + (if ($awaiting | length) > 0 then
       [{kind: "worker-awaiting", workers: $awaiting,
         text: "❓ \($awaiting | map(.slug) | join(", ")) \(if ($awaiting | length) > 1 then "are" else "is" end) asking"}]
     else [] end)
  # A stream PM's unread mail (#415), one signal per stream: its own kind, so
  # the default PM's row never lights for another PM's inbox.
  + [ $stream_objs[] | select(.pm.unread > 0)
      | {kind: "stream-unread-inbox", role, stream: .name, count: .pm.unread,
         text: "✉ \(.pm.unread) unread (\(.name))"} ] ) as $signals

# --- delivery (#412): only with --portfolio, when $delivery holds the
# thresholds. "Behind" is activity only: every signal is a stall read from data
# already joined above, and none is a due date.
| def secs_since($t): ($now | fromdateiso8601) - ($t | fromdateiso8601);
  def days_ago($t): secs_since($t) / 86400 | floor;
  def hours_ago($t): secs_since($t) / 3600 | floor;
  def label_of: .label // .ref // .slug // "?";
  # Live: a session whose heartbeat (the primary's, for an --also alias) is
  # younger than an hour, radio's own "looks dead" line.
  ($S[$pm_role] // null) as $pm_s
| (if $alias_of != null then $S[$alias_of] // null else $pm_s end) as $pm_hb
| ($pm_s != null and ($pm_hb != null) and ($pm_hb.LAST_HEARTBEAT | fresh($now))) as $pm_live
| (if $delivery == null then null else
    ($delivery.review_days * 86400) as $review_s
    | ($delivery.idle_hours * 3600) as $idle_s
    | ($delivery.drought_days * 86400) as $drought_s
    | ($delivery.queue_days * 86400) as $queue_s
    # Merges of any PR, from the forge's merged index (its last 50).
    | (if $merged == null then null else
         [$merged[] | .mergedAt | select(. != null)] as $at
         | {last_24h: ([$at[] | select(secs_since(.) <= 86400)] | length),
            last_7d: ([$at[] | select(secs_since(.) <= 7 * 86400)] | length),
            last_at: ($at | max)}
       end) as $merges
    # In review: an open PR with a review intent on radio, since its first.
    | ([$msgs[] | select(.pr != null) | select(.intent | among(review_intents))]
       | group_by(.pr)
       | map(sort_by(msg_order))
       | map(select(last.intent != "approved-and-merged") | {pr: .[0].pr, since: .[0].created_at})
       | map(select(pr_open(.pr)) | select(secs_since(.since) > $review_s))
       | map({number: (.pr | tonumber? // null), since, days: days_ago(.since)})) as $stale_prs
    | ([$in_flight[] | select(.session != null)
        | select(.session.state == "idle" or .session.state == "awaiting")
        | select(.session.last_heartbeat != null and secs_since(.session.last_heartbeat) > $idle_s)
        | {slug, label: .label, state: .session.state, since: .session.last_heartbeat,
           hours: hours_ago(.session.last_heartbeat)}]) as $idle
    | (($next_items | length) > 0 and ($pm_live | not)) as $no_pm
    # A repo that has never merged a PR is not judged: how long it has gone
    # without one is unknown, and a new repo would light up at once.
    | ((($in_flight | length) > 0 or ($next_items | length) > 0) and $merges != null
       and $merges.last_at != null and secs_since($merges.last_at) > $drought_s) as $drought
    # Every delivering PR merged within drought_days ($delivered), not only
    # Done's window: an older merge can still have left its issue open.
    | (if $open_numbers == null then [] else
         [$delivered[] | select(.number != null and (.number | among($open_numbers)))
          | {number, label: .label, pr: .pr.number, merged_at}]
       end) as $open_after
    | (if $next_source != "queue" then [] else
         [$next_items[] | select(.queued_at != null and secs_since(.queued_at) > $queue_s)
          | {ref, label: .label, queued_at, days: days_ago(.queued_at)}]
       end) as $stale_queue
    | ( (if ($stale_prs | length) > 0 then
           [{kind: "pr-review-stale", prs: $stale_prs,
             text: "in review over \($delivery.review_days)d: \($stale_prs | map("PR #\(.number) (\(.days)d)") | join(", "))"}]
         else [] end)
      + (if ($idle | length) > 0 then
           [{kind: "worker-idle", workers: $idle,
             text: "idle or gone over \($delivery.idle_hours)h: \($idle | map("\(.slug) (\(.hours)h, \(.state))") | join(", "))"}]
         else [] end)
      + (if $no_pm then
           [{kind: "no-live-pm", next: ($next_items | length),
             text: ("\($next_items | length) next and no live PM"
                    + (if $pm_s == null then " (no session)"
                       elif ($pm_hb.LAST_HEARTBEAT // null) != null then " (last heard \(hours_ago($pm_hb.LAST_HEARTBEAT))h ago)"
                       else "" end))}]
         else [] end)
      + (if $drought then
           [{kind: "merge-drought", last_merged_at: $merges.last_at,
             text: "nothing merged in \(days_ago($merges.last_at))d, with \($in_flight | length) in flight and \($next_items | length) next"}]
         else [] end)
      + (if ($open_after | length) > 0 then
           [{kind: "merged-issue-open", items: $open_after,
             text: "merged but still open: \($open_after | map("\(label_of) (PR #\(.pr))") | join(", "))"}]
         else [] end)
      + (if ($stale_queue | length) > 0 then
           [{kind: "queue-stale", items: $stale_queue,
             text: "queued over \($delivery.queue_days)d, never dispatched: \($stale_queue | map("\(label_of) (\(.days)d)") | join(", "))"}]
         else [] end)
      # Same-named clones (#427): one name, one PM address, queue and note.
      + (if $name_clash == null then [] else
           [{kind: "name-clash", paths: $name_clash.paths, owner: $name_clash.owner,
             text: ("name clash: \($name_clash.paths | join(", "))"
                    + (if $name_clash.owner == null then " (no PM session names any of them: pm-\($name), its queue and note are shown on none)"
                       elif $name_clash.is_owner then " (pm-\($name), its queue and note are this one's)"
                       else " (pm-\($name), its queue and note are \($name_clash.owner)'s)" end))}]
         end) ) as $dsignals
    | {thresholds: $delivery,
       pm_live: $pm_live,
       merges: $merges,
       counts: {in_flight: ($in_flight | length), next: ($next_items | length),
                merged_24h: $merges.last_24h, merged_7d: $merges.last_7d,
                stale_prs: ($stale_prs | length), idle_workers: ($idle | length),
                open_after_merge: ($open_after | length), stale_queue: ($stale_queue | length)},
       signals: $dsignals,
       # Filled by bin/task-monitor-snapshot from the portfolio's history.
       trend: null}
  end) as $delivery_obj

| {
    name: $name,
    root: $root,
    # Where task-work puts this repo's worktrees and their `.<slug>.info`
    # sidecars, so the front end can watch for a new one without re-deriving
    # task-work's path rule.
    worktree_base: $worktree_base,
    loadout: ($impl | nonempty),
    tracker: ($tracker | nonempty),
    agent: ($agent | nonempty),
    pm: ((session_obj($S; $pm_role) // {role: $pm_role, state: null, last_heartbeat: null, busy_stale: false, tab: null,
                                       tab_id: null, zellij_session: null, agent: null,
                                       profile: null, auto_submit: false, auto_submit_until: null})
         + {alias_of: $alias_of, unread: $unread}),
    # `available`: the forge has answered for this repo at least once. A repo
    # with no GitHub remote never has, and would otherwise read as permanently
    # stale; `stale` is only meaningful for a repo whose forge does answer.
    forge: {available: (($fetched_at | nonempty) != null),
            fetched_at: ($fetched_at | nonempty),
            stale: (($fetched_at | nonempty) != null and $forge_ok != 1)},
    in_flight: $in_flight,
    # The repo's stream PMs (#415), each with its own Next and note.
    streams: $stream_objs,
    # Sidecars whose worktree is gone (#286): never in flight, listed so a
    # cleanup can act on them.
    orphans: $orphans,
    next: {source: (if ($next_items | length) == 0 then "none" else $next_source end), items: $next_items},
    done: {window_hours: 24, min_items: 10,
           items: [$done_items[] | .label as $l | .title |= strip_label($l)]},
    attention: {active: ($signals | length > 0), signals: $signals},
    # The previous PM's note (#301), written by `task-monitor-queue handoff
    # write` and kept until the next one replaces it.
    handoff: ($handoff[0] // null)
  }
  + (if $delivery_obj == null then {} else {delivery: $delivery_obj} end)
  # Same-named clones (#427): every clone's physical path, this one's, the one
  # that owns the name-keyed state (pm-<name>, its queue and note) or null when
  # none does, and whether this is it. `root` is spelled as the repo was named,
  # so it is no match for the physical paths: compare with is_owner.
  + (if $name_clash == null then {} else
       {name_clash: {paths: $name_clash.paths, path: $name_clash.path,
                     owner: $name_clash.owner, is_owner: $name_clash.is_owner}} end)
