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
| `--brief` | the board digest instead of JSON: the repo as at most 40 lines of text, then its handoff note (see [The board digest](#the-board-digest)). One repo only, so not with `--all` |
| `--all` | every repo a radio session file names (`REPO=`, resolved to its main checkout), plus the current one |
| `--portfolio NAME` | the repos of portfolio `NAME` ([`task-portfolio`](shell-commands.md#task-portfolio)), resolved to their main checkouts, and nothing else: not the current repo, not other repos radio knows. A member no session names yet is still described, with a `pm` whose `state` is `null`. Not with `--all`, `--brief` or `--repo`; an empty portfolio is `"repos": []` |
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

## Top level

| field | type | meaning |
|---|---|---|
| `schema` | number | `1` |
| `generated_at` | ISO-8601 UTC | when this document was produced |
| `mode` | `"full"` \| `"local"` | `local` when run with `--local` |
| `repos` | array of repo | the current repo first, then the others by path |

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
| `orphans` | array | sidecars whose worktree is gone (see below) |
| `next` | object | `source` (`queue` \| `tracker` \| `none`) and `items` |
| `done` | object | `window_hours` (24), `min_items` (10) and `items` |
| `attention` | object | `active` and `signals` |
| `handoff` | object \| null | the previous PM's handoff note (see below), or null |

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

`items[]` are item objects plus `note` (string or null).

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

Exactly three signals. Nothing else lights a repo.

| `kind` | fires when | extra fields |
|---|---|---|
| `unread-inbox` | the PM's inbox is not empty. `--also` alias inboxes count toward the primary | `count` |
| `review-waiting-merge` | the latest decision about a PR is a `review-complete-clean` or `review-complete-with-findings`, with no later `changes-requested` or `approved-and-merged`, and the forge lists the PR as open | `prs` |
| `worker-awaiting` | a worker session of the repo is in `awaiting`, the state behind the tab's `❓`, with a heartbeat younger than an hour (`radio orphans`' threshold: a crashed tab leaves `awaiting` behind forever) | `workers: [{role, slug, last_heartbeat}]` |

Each signal has a `text` in words, such as `✉ 2 unread`, `1 review waiting
merge` or `❓ issue-5 is asking`. `active` is true when there is any signal.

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
| `role` | the PM role that wrote it, `pm-<name>` |
| `agent` | that PM's agent (`claude` / `kiro`) as its radio session recorded it, or null |

## The board digest

`--brief` prints the first repo as plain text, for a fresh PM start to put in
the model's context (#301): `radio register` runs
`task-monitor-snapshot --local --brief` for a `pm-*` role on a fresh register
only. In order: a header saying how old the PR state is, the attention signals'
`text`, in flight (label, title, PR number, status), next (in order, with
notes), and done (label, title, PR number, the first sentence of the summary).
Titles past 90 characters and sentences past 160 end in `…`. The digest is at
most 40 lines; when there are more, the 40th says how many were cut, so the
oldest news goes first and the signals never do. The handoff note follows under
a `[handoff]` line that gives its agent, role and age, itself at most 20 lines.
Every word is a snapshot field (`lib/monitor-digest.jq`).

## The cache

Everything the forge said is kept in `${TASK_FORCE_HOME}/monitor/<name>/`:

- `forge.json`: the open PR list, the merged-PR index, item descriptions by
  ref, and the Todo fallback. A full run replaces only the parts the forge
  answered.
- `prs/<N>.json`: one per merged PR.

`--local` reads these files and writes nothing. It never calls `gh`: the
collector shadows `gh` with a function that fails, so every forge read takes its
cache path.

## Tracker hooks

Per-tracker behaviour is three hooks in `lib/trackers/`, with `_default.sh`
bodies. `tests/loadout_modules.bats` checks that every hook resolves for every
loadout.

| hook | default | overridden by |
|---|---|---|
| `aw_tracker_item_describe <ref> <slug> <root>` | `ref · slug` | gh (`gh issue view`), local (the task file), jira (a browse URL shortened to its key) |
| `aw_tracker_pr_item <head> <body>` | the `task/<slug>` head branch | gh (`Closes #N` first), jira (the key in upper case) |
| `aw_tracker_next_fallback <root> <doc> <limit>` | nothing | gh (project items, one paginated GraphQL query), local (`tasks/`) |

A hook that reaches the forge returns non-zero when the forge does not answer.
That is how the collector tells "nothing to show" from "could not ask". On the
second, it uses the cache.
