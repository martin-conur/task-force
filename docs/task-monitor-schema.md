# task-monitor snapshot schema (version 1)

`task-monitor-snapshot --json` prints one JSON document describing what is in
flight, next and done in a repo, plus the attention signals that say whether the
repo needs you (#273, epic #272). It is the contract between the bash collector
and the ratatui front end (`monitor/`, the `task-monitor` binary). A full example, taken from this repo, is in
[`task-monitor-schema.example.json`](task-monitor-schema.example.json).

Every value is read deterministically: from radio's on-disk state, task-work's
worktree sidecars, the tracker, and the forge (`gh`). Nothing is written or
summarised by a model.

```
task-monitor-snapshot [--json | --brief] [--all | --portfolio NAME] [--local] [--repo DIR]
```

| flag | effect |
|---|---|
| `--json` | the output format: this document. It is the default, and the flag is accepted for clarity |
| `--brief` | the board digest instead of JSON: the repo as at most 40 lines of text, then its handoff note (see [The board digest](#the-board-digest)). One repo only, so not with `--all`. With `--portfolio`, the [portfolio digest](#the-portfolio-digest) instead |
| `--all` | every repo a radio session file names (`REPO=`, resolved to its main checkout), plus the current one |
| `--portfolio NAME` | the repos of portfolio `NAME` ([`task-portfolio`](shell-commands.md#task-portfolio)), resolved to their main checkouts, and nothing else: not the current repo, not other repos radio knows. A member no session names yet is still described, with a `pm` whose `state` is `null`. Each repo also carries [`delivery`](#delivery), the document a top-level [`portfolio`](#top-level), and a full run writes the day's [history](#history). Not with `--all` or `--repo`; an empty portfolio is `"repos": []` |
| `--local` | no forge calls. Reads disk only and merges with the last full run's cache |
| `--repo DIR` | describe the repo containing `DIR` instead of `$PWD` |

It exits non-zero only on bad arguments, an unknown or unreadable portfolio,
outside a repo without `--all` or `--portfolio`, or when every repo failed. A failure in one repo leaves that repo out and says so on
stderr. The front end keeps its last good snapshot on a non-zero exit.

## Compatibility

Every PR number in the document is a JSON number: `pr.number`,
`reviewers[].pr`, `last_intent.pr` and the `prs` of a `review-waiting-merge`
signal. Radio's frontmatter and the reviewer sidecars carry them as text, so
the collector converts them; a reader should still accept a numeric string,
as `task-monitor` does (#307).

`schema` is bumped only for a change that breaks a reader: a field removed,
renamed or retyped. New fields can appear within version 1, so a reader must
ignore fields it does not know.

Revisions within version 1:

| issue | added |
|---|---|
| #412 | top-level `portfolio`, repo `delivery` (both with `--portfolio` only), `next.items[].queued_at`. Additive, so still `1`: task-monitor refuses any other version, and the portfolio document is the one it reads |
| #413 | top-level `directors`, and `portfolio.handoff`. Additive |
| #427 | repo `name_clash` (only on a repo that shares its name with another in the document), and the `name-clash` delivery signal. Additive |

## Top level

| field | type | meaning |
|---|---|---|
| `schema` | number | `1` |
| `generated_at` | ISO-8601 UTC | when this document was produced |
| `mode` | `"full"` \| `"local"` | `local` when run with `--local` |
| `repos` | array of repo | the current repo first, then the others by path |
| `portfolio` | object | with `--portfolio` only: `name`, `thresholds` (the [delivery](#delivery) thresholds in effect), and `handoff`, the previous director's note in the shape of a repo's [`handoff`](#handoff), or null (#413) |
| `directors` | array | every `director-<portfolio>` radio session (`task-director`, #413), alias sessions left out; with `--portfolio`, that portfolio's only. Each is a [`pm`](#pm)-shaped session object (`role`, `state`, `last_heartbeat`, `busy_stale`, `tab`, `tab_id`, `zellij_session`, `agent`, `profile`, `auto_submit`, `auto_submit_until`) plus `portfolio`, its name, and `stale`: true when its heartbeat is over an hour old (`radio orphans`' rule), as a quit kiro director leaves its session file behind. Empty when there is none |

## Repo

| field | type | meaning |
|---|---|---|
| `name` | string | the main repo's name, sanitized to radio's role charset (`task-force`) |
| `root` | path | the main checkout |
| `worktree_base` | path | where task-work puts this repo's worktrees and their `.<slug>.info` sidecars. The front end watches it for a new sidecar, so it never re-derives task-work's path rule |
| `loadout` | string \| null | `claude-gh` …, from the repo's one workflow doc, else from its PM session's `LOADOUT=` |
| `tracker`, `agent` | string \| null | the loadout's two halves |
| `pm` | object | the PM session (see below) |
| `forge` | object | `available`: the forge has answered for this repo at least once. A repo with no GitHub remote never has, so it reports `false` rather than a permanent `stale`; its PR-derived fields are simply empty. `fetched_at`: the last time the forge answered, or null. `stale`: the forge is available, but this run did not hear from it (always so under `--local`), so PR state shows the last result |
| `in_flight` | array | one entry per live worktree's sidecar |
| `streams` | array | the repo's stream PMs, `task-pm --stream` (see [`streams`](#streams)); empty when it has none |
| `orphans` | array | sidecars whose worktree is gone (see below) |
| `next` | object | `source` (`queue` \| `tracker` \| `none`) and `items` |
| `done` | object | `window_hours` (24), `min_items` (10) and `items` |
| `attention` | object | `active` and `signals` |
| `handoff` | object \| null | the previous PM's handoff note (see below), or null |
| `delivery` | object | with `--portfolio` only: whether work is moving (see [`delivery`](#delivery)) |
| `name_clash` | object | only when another repo in the document has the same `name` (#427): two clones in different parent folders, which share one PM address, queue and handoff note. `paths`, every such clone's physical path in document order; `path`, this clone's physical path (`root` is spelled as the repo was named, so through a symlink it can differ); `owner`, the one `pm-<name>.info`'s `REPO=` resolves to, or null when it names none of them; and `is_owner`, whether this clone is that one. Test `is_owner`, never `owner` against `root`. Only the owner carries the PM session, its unread mail, the queue, the handoff note and the stream PMs; every other clone reports none, and reads and writes no `monitor/<name>/` file. Workers and reviewers go by their own session's `REPO=`, a worktree of one clone |

### `pm`

`role`, `state` (`idle` \| `busy` \| `awaiting` \| null), `last_heartbeat` (the
session's `LAST_HEARTBEAT`: radio rewrites it on every state change and every
register, so it is when the session was last heard from, not when it entered
its current state), `busy_stale` (true for a kiro session at `busy` that no
hook has touched for `TASK_FORCE_KIRO_BUSY_STALE_SECS`, default 600: its turn
likely died on an API error, which fires no `stop`, #322. kiro refreshes the
heartbeat on every tool call, so a working turn stays fresh. Always false for
claude and with no session; `state` itself stays the raw `STATE=`), `tab`, `tab_id`,
`zellij_session`, `agent`, `profile` (the agent profile it was launched with,
`--profile`, #355, or null), `auto_submit` (true when its wakes submit
themselves: `AUTO_SUBMIT=1`, from `task-pm --auto-submit` or a runtime `radio
auto-submit on`, #385, and false once that setting's `AUTO_SUBMIT_UNTIL` has
passed), `auto_submit_until` (that expiry, UTC ISO, while `auto_submit` is
true; else null): all from `radio/sessions/pm-<name>.info`, null (false for
the booleans) when there is no session. Then:

- `alias_of`: the primary PM's role when this repo's PM is a `task-pm --also`
  alias, else null.
- `unread`: messages in the PM's `inbox/`. An alias owns no inbox: radio
  delivers mail sent to it into the primary's inbox. So an aliased repo reports
  `0` with `alias_of` set, and its unread mail is counted on the primary repo.

### Item fields

Every item has these, whatever the tracker, so the front end never has to ask
which tracker made it:

| field | meaning |
|---|---|
| `ref` | what the tracker names the item by: an issue URL or number, a Jira key, a Notion URL, a task file |
| `label` | what a list shows: `#267`, `PROJ-42`, a local task id. Null when there is nothing short |
| `number` | the issue number or numeric task id, else null |
| `title` | one line |
| `description` | one plain paragraph, or null |
| `url` | what `o` opens, or null |

How `title` and `description` are found:

| | gh / local | jira / notion |
|---|---|---|
| before a PR exists | issue title and the first prose paragraph of the body (gh via `gh issue view`; local from the `tasks/` file's frontmatter `title` and body) | the ref and the worker slug, `PROJ-42 · kiro-config`. The shell cannot read these trackers |
| once a PR exists | the PR title, and its `## Summary` | the same |

The "first prose paragraph" skips headings, HTML comments, fences and rules. A
list item starts a paragraph of its own. A PR with no `## Summary` uses the
first prose paragraph after its `Closes #N` line (or `Closes PROJ-42`, or a
`Closes` with a Jira browse URL), then its first prose paragraph. Here a
paragraph that is only a link, only `Label: <url>` (a jira body's
`JIRA: <url>`) or only a `Closes …` line does not count, and with no other
paragraph the description is null (#299).

A PR title that opens with the item's label loses it, with the separator after
it: `PROJ-42: Add login`, `[PROJ-42] Add login` and `proj-42 - Add login` all
become `Add login`, because the board prints the label in front of the title.
Only a whole label at the start counts, matched ignoring case. A gh title never
starts with `#N`, so gh titles are unchanged. `pr.title` keeps the raw title.

### `in_flight[]`

An item is in flight while its `<worktree-base>/.<slug>.info` sidecar exists
and its worktree, `<worktree-base>/<slug>`, is live: the directory exists and
`git worktree list` registers it. A fresh heartbeat is not required, so a
resumed or roleless session is still in flight. Reviewer sidecars
(`PR_NUMBER=`) are not items; they attach to the item whose PR they review. A
sidecar whose worktree is not live is in `orphans` instead, reviewer or not.

### `orphans[]`

Sidecars left behind by a worktree removal that bypassed `task-done` (a
`gh pr merge --delete-branch`, a `git worktree remove`, an `rm -rf`). The
snapshot only reports them; nothing deletes them.

| field | meaning |
|---|---|
| `slug` | the sidecar's `SLUG=`, else its file name |
| `info_path` | the sidecar file |
| `reason` | `missing`: no worktree directory. `unregistered`: a directory, but not a worktree git lists for this repo |

The item fields above, plus:

| field | meaning |
|---|---|
| `slug`, `branch`, `base`, `worktree`, `tab_id` | from the sidecar; `branch` is `task/<slug>` |
| `pm_role` | the PM that dispatched it (#415): the sidecar's `PM_ROLE=`, which task-work writes for a stream PM's worker, else the repo's default `pm-<name>` |
| `profile` | the agent profile the worker was launched with (`task-work --profile`, #355): the sidecar's `PROFILE=`, else its session's, else null. Only the name: a profile's values are never recorded |
| `item` | the tracker's own item object, before any PR overrides `title` / `description` |
| `pr` | `{number, url, title, state, is_draft, head, summary, merged_at, merge_sha}`, found by the `task/<slug>` head branch on every tracker, else null. If no PR has that head, the PR the worker named in its own radio messages is used |
| `status` | see below |
| `last_intent` | the latest radio message to or from this worker, or about its PR: `{intent, from, to, pr, at}`. `pr` is a number, or null when the message names none |
| `session` | the worker's radio session: `{role, state, last_heartbeat, busy_stale, tab, tab_id, zellij_session, agent, profile, auto_submit, auto_submit_until}`, or null |
| `reviewers` | `[{pr, role, session}]`. `pr` is a number |

`status` comes from the PR's state plus the latest review intent exchanged about
that PR:

| status | when |
|---|---|
| `implementing` | no PR yet |
| `pr-open` | a PR, and no review intent yet (or only `review-requested`) |
| `under-review` | as `pr-open`, with a reviewer attached |
| `changes-requested` | the PM's last word was `changes-requested` |
| `re-review` | the worker's last word was `re-review-requested` |
| `waiting-merge` | a `review-complete-*` is the latest |
| `merged` | the PR is merged, or the PM sent `approved-and-merged`. The worktree has not been cleaned up yet |
| `closed` | the PR was closed unmerged |

### `next`

`items[]` are item objects plus `note` (string or null) and `queued_at`
(ISO-8601 UTC or null): when the ref was first queued, from the
`queue.since` file `task-monitor-queue` keeps beside the queue (#412). Null for
a tracker item, and for a ref queued before that file existed until the next
queue write dates it.

- `source: "queue"`: the PM's queue, in its order. It is read from
  `${TASK_FORCE_HOME}/monitor/<name>/queue`, one ref per line, with an optional
  tab-separated note, an optional title after a second tab, and `#` comments.
  `task-monitor-queue` (#275) writes this file and owns the format;
  `task-work` drops the ref it dispatches from it. The PM's title (#306) is the
  item's `title` when the tracker gave no real one: an empty title, or one
  that only repeats the `ref` or `label`, as jira and notion always do. gh and
  local keep the tracker's. On notion the `label` is the compact page id,
  `notion:…589b5b1c`, its last 8 hex digits (#317), and the page URL stays in
  `url`.
- `source: "tracker"`: the queue is empty, so the tracker's fallback is used.
  - **gh**: open issues on the configured project whose status is none of the
    three in the workflow doc (starting work, in review, done), compared
    case-insensitively. Limited to this repo's issues, top 10. Archived items,
    drafts, closed issues and issues that have sub-issues (an epic is tracked
    through its children) are left out. They are ordered by the project's
    `Priority` field when it has one, in its option order, and otherwise in API
    order. API order is roughly the order items were added, not the board's
    order, which the API does not expose.
  - **local**: the `tasks/` backlog by numeric id, skipping `in-progress`,
    `in-review` and `done`.
  - **jira / notion**: there is no fallback, so the source is `none`.
- `source: "none"`: nothing to show.

Items already in flight are left out either way.

### `done`

Merged PRs that deliver an item, newest first. That means the last 24 hours or
the last 10, whichever is more. A PR delivers an item through `Closes #N` (or
`Fixes` / `Resolves`) on gh, and through its `task/<slug>` head branch on every
tracker. Other merged PRs are left out.

The item fields, where `title` is the PR title and `description` its summary,
plus `summary`, `body` (the full PR body, for the expanded view), `pr`
(`{number, url, title, state, is_draft, head, merged_at, merge_sha}`),
`merged_at` and `merge_sha`.

Merged PRs never change, so each is fetched once and cached for good, under
`${TASK_FORCE_HOME}/monitor/<name>/prs/<N>.json`.

### `attention`

Exactly three signals, the unread inbox counted per PM: a stream PM's (#415)
is its own `stream-unread-inbox`. Nothing else lights a repo.

| `kind` | fires when | extra fields |
|---|---|---|
| `unread-inbox` | the PM's inbox is not empty. `--also` alias inboxes count toward the primary | `count` |
| `review-waiting-merge` | the latest decision about a PR is a `review-complete-clean` or `review-complete-with-findings`, with no later `changes-requested` or `approved-and-merged`, and the forge lists the PR as open | `prs` |
| `worker-awaiting` | a worker session of the repo is in `awaiting`, the state behind the tab's `❓`, with a heartbeat younger than an hour (`radio orphans`' threshold: a crashed tab leaves `awaiting` behind forever) | `workers: [{role, slug, last_heartbeat}]` |
| `stream-unread-inbox` | a stream PM's inbox is not empty (#415), one signal per stream. Its own kind, so the default PM's `unread-inbox` never counts another PM's mail | `role`, `stream`, `count` |

Each signal has a `text` in words, such as `✉ 2 unread`, `1 review waiting
merge`, `❓ issue-5 is asking` or `✉ 1 unread (api)`. `active` is true when
there is any signal.

A PR counts as open only when the forge says so. A repo with no full run yet
therefore shows no `review-waiting-merge`, rather than lighting up for every
review its mailboxes remember. The review timeline is rebuilt from message
frontmatter (`intent:`, `pr:`) in every mailbox, `processed/` and `dead-letter/`
included. The radio log cannot be the source, because its `send` lines carry no
`pr=`. It does break ties, though. `created_at` has one-second resolution, and a
radio id cannot order two messages from the same second: after the timestamp it
holds the sender and a random suffix. So messages sort by `created_at`, then by
their position among the log's `send id=` lines, then by id.

`worker-awaiting` is claude-only. Only the claude loadouts wire
`radio awaiting`. kiro-cli (checked on 2.32.0) has no hook that fires while it
waits on the user, so a waiting kiro worker reads `idle` after a question, and
most likely `busy` during a tool-approval prompt. The README's "No awaiting
state on kiro" section has the evidence (#278).

A role belongs to the longest repo name it starts with, so
`worker-task-force-x` is `task-force`'s even when a repo named `task` exists.

### `delivery`

With `--portfolio` only (#412, epic #410): the delivery picture a director reads
across a portfolio. "Behind" means activity only: no due dates, milestones or
goals. Every value is read from data the rest of the repo object already
joined, so `--local` computes it from disk and the cache.

| field | meaning |
|---|---|
| `thresholds` | `{review_days, idle_hours, drought_days, queue_days}`, the same as the top-level `portfolio.thresholds` |
| `pm_live` | the PM has a session whose heartbeat (the primary's, for an `--also` alias) is under an hour old, radio's own "looks dead" line. A PM idle for longer reads as not live |
| `merges` | `{last_24h, last_7d, last_at}` over every merged PR in the forge's merged index (its last 50), whether or not it delivered an item. Null until the forge has answered |
| `counts` | `{in_flight, next, merged_24h, merged_7d, stale_prs, idle_workers, open_after_merge, stale_queue}`: what the history records and the trend compares |
| `signals` | the delivery signals, below |
| `trend` | `{since, counts}`: the counts of the oldest [history](#history) day of the last 7 (today left out), or null when there is none |

Each signal has a `kind`, a `text` in words, and its own fields:

| `kind` | fires when | extra fields |
|---|---|---|
| `pr-review-stale` | a PR the forge lists as open has a review intent on radio (`review-requested` onward, rebuilt as for `attention`), the first of them over `review_days` ago, and its last is not `approved-and-merged` | `prs: [{number, since, days}]` |
| `worker-idle` | an in-flight worker's session is `idle` or `awaiting` with a heartbeat over `idle_hours` old. Radio rewrites the heartbeat on every state change, so its age is how long the worker has been in that state. A worker whose tab died looks the same, so the text says "idle or gone" | `workers: [{slug, label, state, since, hours}]` |
| `no-live-pm` | Next (queue or tracker backlog) is not empty and `pm_live` is false | `next` |
| `merge-drought` | something is in flight or next, and the last merge the forge lists is over `drought_days` ago. A repo with no merged PR at all is not judged: how long it has gone without one is unknown | `last_merged_at` |
| `merged-issue-open` | a PR merged within `drought_days` delivered an item (`Closes #N`) that is still open on the tracker. The look-back is every merge in that window, not only Done's (the last 24h or the last 10), so an older merge is not missed once newer ones push it out of Done. gh only: the other trackers cannot say, so it never fires there | `items: [{number, label, pr, merged_at}]` |
| `queue-stale` | a queue item's `queued_at` is over `queue_days` ago. `task-work` drops what it dispatches, so a queued item has never been dispatched | `items: [{ref, label, queued_at, days}]` |
| `name-clash` | the repo carries [`name_clash`](#repo) (#427). The text is `name clash: <path>, <path>` and says which clone the PM's state is shown on; the digest prints it unclipped | `paths`, `owner` |

The thresholds default to 3 days, 24 hours, 7 days and 7 days. A portfolio
overrides any of them in a `[signals]` table after its `repos` array
(`task-portfolio --help`); `lib/portfolio.sh` owns the defaults.

### History

Every full (not `--local`) `--portfolio` run writes
`${TASK_FORCE_HOME}/portfolios/<name>/history/<YYYY-MM-DD>.json`, the date in
UTC, replacing that day's file, so the last run of a day wins:

```json
{"schema": 1, "portfolio": "work", "date": "2026-12-21", "generated_at": "…",
 "repos": [{"name": "api", "root": "/…/api", "pm_live": true,
            "counts": {"in_flight": 2, "next": 4, "merged_24h": 1, "merged_7d": 5,
                       "stale_prs": 0, "idle_workers": 0, "open_after_merge": 0, "stale_queue": 0},
            "signals": [ … ]}]}
```

A repo's `delivery.trend` is matched by `root` in the oldest day file dated
within the last 7 days, before today. `--local` reads the history but never
writes it. Nothing prunes old days.

### `streams`

A stream PM (#415) is a second, independent PM on one repo:
`task-pm --stream <name>` registers `pm-<name>-<stream>`. A stream is listed
when a session of that role was registered from this repo (its `REPO_NAME=` is
this repo's: a repo named `<name>-<x>` registers `pm-<name>-<x>` too, and is
not a stream of this one), when it has a queue or handoff note on disk, or when
a live worker's `pm_role` names it. Sorted by name. A stream with nothing
left, no live session, no queued item, no note, no worker and no unread mail,
is dropped: one tried once does not stay on the board.

| field | meaning |
|---|---|
| `name`, `role` | the stream's name and its PM's role, `pm-<name>-<stream>` |
| `pm` | its session, shaped as [`pm`](#pm), `alias_of` always null; `unread` is its own inbox |
| `live` | its heartbeat is younger than an hour |
| `in_flight` | how many `in_flight[]` items have its role as `pm_role` |
| `next` | as the repo's [`next`](#next), from the stream's own queue, `${TASK_FORCE_HOME}/monitor/<name>/streams/<stream>/queue`. Never the tracker backlog: that is the repo's, shared by every PM on it, so a stream with an empty queue has `source: none` |
| `handoff` | as the repo's [`handoff`](#handoff), from `monitor/<name>/streams/<stream>/handoff.md` |

The repo's own `pm`, `next` and `handoff` stay the default PM's, at the paths
they always had.

`--pm-role <role>` reshapes the one repo into that PM's view: `in_flight` keeps
only the items whose `pm_role` is `<role>`, and for a stream `pm`, `next` and
`handoff` become the stream's (`next` falls back to the repo's tracker backlog
when the stream's queue is empty and this run has one). It adds `pm_view`:
`{role, stream, others}`, `stream` null for the default PM and `others` the
repo's other PMs as `[{role, in_flight}]`. `attention` and `done` stay the
repo's.

### `handoff`

The note a PM leaves for the next one (#301), written with
`task-monitor-queue handoff write` on stdin and kept until the next write
replaces it (or `handoff clear` removes it). The file is
`${TASK_FORCE_HOME}/monitor/<name>/handoff.md`: a `---` frontmatter block, then
the note. `task-monitor-queue` owns that format. Read from disk, so `--local`
has it too.

| field | meaning |
|---|---|
| `text` | the note, without its frontmatter or surrounding blank lines |
| `written_at` | ISO-8601 UTC, when it was written, or null |
| `role` | the PM role that wrote it, `pm-<name>`, or a stream's `pm-<name>-<stream>` |
| `agent` | that PM's agent (`claude` / `kiro`) as its radio session recorded it, or null |

## The board digest

`--brief` prints the first repo as plain text, for a fresh PM start to put in
the model's context (#301): `radio register` runs
`task-monitor-snapshot --local --brief --pm-role <role>` for a `pm-*` role on a
fresh register only. On a repo with stream PMs (#415) the digest is that PM's:
its header names the stream, a line lists the other PMs and their in-flight
counts, whose work is left out, and Next says when it is the tracker backlog
every PM shares. On a repo without, it is the whole repo, as before. In order: a header saying how old the PR state is, the attention signals'
`text`, in flight (label, title, PR number, status), next (in order, with
notes), and done (label, title, PR number, the first sentence of the summary).
Titles past 90 characters and sentences past 160 end in `…`. The digest is at
most 40 lines; when there are more, the 40th says how many were cut, so the
oldest news goes first and the signals never do. The handoff note follows under
a `[handoff]` line that gives its agent, role and age, itself at most 20 lines.
Every word is a snapshot field (`lib/monitor-digest.jq`).

## The portfolio digest

`--portfolio <name> --brief` prints the whole portfolio as text (#412): the
director's starting picture (epic #410), and readable by a human as is. A
header names the portfolio, the mode and the thresholds. Then, per repo:

```
== api (claude-gh) ==
PM: live (idle, heard from 5m ago)
Stream web: pm-api-web live · 1 in flight · 2 queued
Work: 2 in flight · 4 next (PM queue) · merged 1 in 24h, 5 in 7d
⚠ in review over 3d: PR #41 (4d)
⚠ queued over 7d, never dispatched: #7 (9d)
Trend since 2026-12-14: merged 7d: 5 → 1 · stale PRs: 0 → 1
Handoff (pm-api, claude, written 2h ago):
  …
```

A `Stream` line per stream PM (#415) names its role, the address a director
sends a directive to; `Work` counts the whole repo. `Signals: none.` stands in
for a repo with no signal, and the trend lists only
the counts that changed (`no change.` when none did); there is no trend line
without a history day to compare with. Each repo's block is at most 10 lines,
its handoff note at most 6 (the last saying how many lines were cut and where
the rest is), and the whole digest at most 200, so a ten-repo portfolio fits.
After the cap, so a long portfolio never pushes it out, comes the previous
director's note (`portfolio.handoff`, #413) under a `[handoff] Note from the
previous director` line with its role, agent and age, itself at most 20 lines.
Every word is a snapshot field (`lib/portfolio-digest.jq`).

## The cache

Everything the forge said is kept in `${TASK_FORCE_HOME}/monitor/<name>/`:

- `forge.json`: the open PR list, the merged-PR index, item descriptions by
  ref, and the Todo fallback. A full run replaces only the parts the forge
  answered.
- `prs/<N>.json`: one per merged PR.
- `forge.json`'s `open_numbers`: the tracker's open items, asked only by a
  `--portfolio` run, for `merged-issue-open`.

`--local` reads these files and writes nothing. It never calls `gh`: the
collector shadows `gh` with a function that fails, so every forge read takes its
cache path.

## Tracker hooks

Per-tracker behaviour is four hooks in `lib/trackers/`, with `_default.sh`
bodies. `tests/loadout_modules.bats` checks that every hook resolves for every
loadout.

| hook | default | overridden by |
|---|---|---|
| `aw_tracker_item_describe <ref> <slug> <root>` | `ref · slug` | gh (`gh issue view`), local (the task file), jira (a browse URL shortened to its key) |
| `aw_tracker_pr_item <head> <body>` | the `task/<slug>` head branch | gh (`Closes #N` first), jira (the key in upper case) |
| `aw_tracker_next_fallback <root> <doc> <limit>` | nothing | gh (project items, one paginated GraphQL query), local (`tasks/`) |
| `aw_tracker_open_numbers <root>` | `null`: cannot say | gh (`gh issue list --state open`, numbers) |

A hook that reaches the forge returns non-zero when the forge does not answer.
That is how the collector tells "nothing to show" from "could not ask". On the
second, it uses the cache.
