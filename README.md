<p align="center">
  <img src="docs/task-force.png" alt="Task-Force — Tasked to Ship" width="640">
</p>

<h1 align="center">task-force</h1>

<p align="center"><em>Run a squadron of AI coding agents in parallel — each one isolated, briefed, and tasked to ship.</em></p>

<p align="center">
  <a href="https://github.com/martin-conur/agentic-workflow/actions"><img alt="CI" src="https://img.shields.io/badge/tests-bats-blue"></a>
  <a href="#pick-your-loadout"><img alt="impls" src="https://img.shields.io/badge/loadouts-7-red"></a>
  <a href="https://zellij.dev"><img alt="zellij" src="https://img.shields.io/badge/multiplexer-zellij-black"></a>
</p>

---

## What is this?

A small toolkit that lets you run **multiple AI coding agents at the same time** — each one in its own Git worktree and Zellij tab, all coordinating through a shared task tracker (Jira, Notion, or GitHub Projects).

You stay in the cockpit. The agents fly the missions:

- **PM** grooms the backlog and creates tasks
- **Planner** reads the code and writes the spec into the tracker
- **Worker** picks up the spec, implements it on its own branch, runs tests, opens a PR

Pick which AI tool you fly with (**Claude Code** or **Kiro**) and which tracker you brief them through (**Jira**, **Notion**, or **GitHub Projects**). One combo, or all of them.

Inspired by [How I run 4–8 parallel coding agents](https://schipper.ai/posts/parallel-coding-agents/).

---

## Pick your loadout

| Combo | AI Agent | Task Tracker | Folder |
|-------|----------|--------------|--------|
| **claude-jira**   | Claude Code | Jira (Atlassian MCP)                  | [`claude-jira/`](claude-jira/)     |
| **claude-notion** | Claude Code | Notion (Notion MCP)                   | [`claude-notion/`](claude-notion/) |
| **claude-gh**     | Claude Code | GitHub Projects (gh CLI)              | [`claude-gh/`](claude-gh/)         |
| **claude-local**  | Claude Code | Local markdown files (Obsidian-style) | [`claude-local/`](claude-local/)   |
| **kiro-notion**   | Kiro CLI    | Notion (Notion MCP)                   | [`kiro-notion/`](kiro-notion/)     |
| **kiro-gh**       | Kiro CLI    | GitHub Projects (gh CLI)              | [`kiro-gh/`](kiro-gh/)             |
| **kiro-local**    | Kiro CLI    | Local markdown files (Obsidian-style) | [`kiro-local/`](kiro-local/)       |

All seven share the same shape — same roles, same `task-work` / `task-done` commands, same Zellij workflow. The only thing that changes is which AI flies the missions and where the briefings (or markdown task files) live.

---

## Quick start

### 1. Check you have the basics

You always need:

- [Zellij](https://zellij.dev) (≥ 0.44) — the multiplexer that hosts each agent in its own tab
- [gh CLI](https://cli.github.com) — opens pull requests
- Git
- [jq](https://jqlang.github.io/jq/) (≥ 1.6) — `task-init`, radio and `task-monitor-snapshot` all use it. 1.6 is the supported floor, since Ubuntu 22.04 and older Homebrew installs still ship it, and CI runs the suite against it (#296)
- Either [Claude Code](https://docs.claude.com/claude-code) or [Kiro CLI](https://kiro.dev)
- For Jira / Notion trackers, the matching MCP server; for GitHub Projects, just the `gh` CLI authenticated (`gh auth status`) — see [Per-combo setup](#per-combo-setup)

### 2. Clone and install

```bash
git clone https://github.com/martin-conur/agentic-workflow ~/agentic-workflow
cd ~/agentic-workflow
./install.sh
```

`./install.sh` shows an interactive picker (uses fzf or gum if installed, falls back to a numbered menu). Or be explicit:

```bash
./install.sh claude-gh        # install one combo
./install.sh all              # install all seven
```

The installer drops slash commands / agents into your AI tool's config and links `task-work`, `task-done`, `task-init`, `task-board`, `task-config`, `task-remove`, `task-pm`, `radio`, and `ci-guard` into `~/.local/bin`.

### 3. Set up a project

In any Git repo you want to use this with:

```bash
cd ~/my-project
task-init                     # interactive picker
# or skip the picker:
task-init claude-gh
```

This writes a workflow config (e.g. `.claude/gh-workflow.md` or `.kiro/steering/notion-workflow.md`) so your agents know which board to read from. After that, `task-work` and `task-done` **auto-detect** the right combo from that file — see [How the dispatchers work](#how-the-dispatchers-work).

#### Local-only install: nothing reaches the repo's branches (#327)

In a repo owned by another team, even the install is a problem: a normal one commits `.claude/settings.json`'s hook merge, `.claude/commands/*.md`, the workflow doc and a `CLAUDE.md` import, and every worker forked from `HEAD` carries them into its PR. `--local-only` writes the same artifacts **untracked**:

```bash
task-init claude-jira --local-only
```

| Normal install | Local-only install |
|---|---|
| hooks + allow-list in `.claude/settings.json` | in `.claude/settings.local.json` (Claude Code reads both) |
| `@.claude/<t>-workflow.md` in `CLAUDE.md` | in `CLAUDE.local.md` (auto-loaded the same way) |
| workflow doc, `.claude/commands/*.md` committed | written as usual, listed in `.git/info/exclude` |
| `.git/task-force/` appended to `.gitignore` (*-local) | `.gitignore` untouched; `tasks/` excluded instead |

`.git/info/exclude` lives in git's common dir, so one block covers the main checkout and every worktree, and it is never committed (a `.gitignore` line would itself be a tracked change). The mode is recorded in `git config task-force.install local-only`, and every later `task-init` reads it, so a re-run, or a `task-config set`, stays local-only without the flag. A target git already tracks is refused, since excluding a tracked file does nothing.

Untracked files do not follow `git worktree add`, so `task-work`, `task-reviewer` and `task-recreate-worker` copy the set from the main checkout into each worktree before the agent starts (since #393 every install does this for the files a worktree lacks; [see below](#what-a-launch-copies-checks-and-waits-for-393)). They copy only missing files, so permissions a session approved into its own `settings.local.json` survive a recovery. #304's hook check accepts a `radio register` hook in `settings.local.json`: a worktree with its copy passes, and one with none, and nothing in the main checkout to copy from, is refused with the local-only fix. A worker's `git add -A` stages none of it, so its PR carries none of it. `task-remove` takes it all back out, the exclude block and the git config included, and `task-config show` prints `install   : local-only`.

**claude only.** kiro reads its hooks from `.kiro/agents/<role>.json`, which has no untracked counterpart, so `task-init kiro-* --local-only` is refused, and so is any kiro install, `task-config add assistant kiro` or `set assistant kiro` on a repo already local-only.

#### Any setting from the command line: `--set` (#346)

`task-init <loadout> --set "<setting>=<value>"` writes one setting bullet of the workflow doc (a list item that is a bold label, a colon and
a code span), so a config tool can own the values
instead of hand edits a `--force` would lose. `<setting>` is the bullet label as
written in the doc, such as `Status when done` or, on jira, `Watch poll seconds`,
matched case-insensitively and split on the first `=`. Repeatable. An empty value
restores the template default. A label this loadout's template does not carry is
refused with the list of valid ones, exit 2, before anything is written. Values
land inside the managed region: a re-run with the same `--set` gives the same
file, and a re-run without one keeps the value already there. The tracker flags
(`--owner` / `--repo` / `--project`, `--site` / `--key` / `--board`, `--tasks` /
`--projects` / `--board`) are shorthands for `--set` on their own bullet. An
existing doc is rewritten only with `--force` (or at a prompt), as for every
other value. It works with `--local-only`, and `task-config set` / `add
assistant` / `sync` carry every bullet that differs from the template default as
a `--set`. A bullet below the end marker is never touched, and still wins for
the readers that take the last one (`task-watch`, `task-merge-gate`).

```bash
# an external config tool, per repo, from its own records
task-init claude-jira --local-only --force --site https://<site>.atlassian.net --key OPS \
  --set "Status when in review=Code Review" --set "Watch poll seconds=120"
```

#### Re-running `task-init`

`task-init` is safe to re-run any time you want to pull in new template scaffolding or restore deleted files. Two orthogonal axes of control:

**Scope** — which categories of files to touch:

| Flag         | Files touched                                           |
|--------------|---------------------------------------------------------|
| _(none)_     | workflow doc + slash commands / agents + tasks/ for local |
| `--workflow` | workflow doc only (+ CLAUDE.md import for Claude loadouts) |
| `--commands` | slash commands / agents only                            |

**Overwrite policy** — what to do when a target file already exists:

| Flag        | Existing file behavior                                                                  |
|-------------|-----------------------------------------------------------------------------------------|
| _(TTY)_     | per-file prompt: `[k]eep / [o]verwrite / [d]iff` (default = keep)                       |
| _(non-TTY)_ | silently keep (exit 0) — script-safe                                                    |
| `--force`   | overwrite everything in scope, no prompt                                                |
| `--restore` | fill missing files only; never touch anything that exists                               |

`--force` and `--restore` are mutually exclusive.

When the workflow doc is re-rendered, previously-filled `{OWNER}` / `{REPO}` / `{PROJECT}` / `{SITE}` / `{KEY}` / `{BOARD}` values are **carried forward automatically**. Precedence: this-run flag → existing-file value → `{PLACEHOLDER}`. So `task-init claude-gh --force` after you've already filled in your IDs does the right thing (refreshes the template, keeps your values).

**The workflow doc is a managed region.** It is the one installed file you are actively encouraged to edit — repo-specific guidance belongs in it — and also the one a documented upgrade re-renders. So `task-init` writes it with a boundary inside:

```markdown
<!-- task-init:managed:start -->
…the rendered template — task-init owns this and rebuilds it on every re-run…
<!-- task-init:managed:end -->

## Repo-specific notes      ← yours, forever
```

A re-run rebuilds only what is between the markers and copies everything outside them through verbatim. Anything you add below the end marker — what "Green" means in this repo, a pre-PR checklist, local conventions — survives `--force`. Because that refresh cannot touch your content, it no longer prompts about the workflow doc at all; `--restore` and the non-TTY default still leave the file completely alone.

A doc written before this existed has no markers. The first re-run adopts it: if it is byte-identical to the template it is simply re-wrapped, and if you have edited it the old file is copied to `<doc>.bak` first, with a note telling you to move what you want to keep below the end marker. Nothing is deleted either way.

Common use cases:

```bash
task-init claude-gh --restore                # restore a deleted slash command, leave everything else alone
task-init claude-gh --commands --force       # refresh slash commands to current templates
task-init claude-gh --workflow               # pull in template updates, keep current scope's other files
```

### 4. Fly

Open Zellij, start your AI tool, and brief the PM:

```text
/pm show me the backlog
/pm create task for "add login button"
/planner plan the new task
task-work <task-url>          # spawns a fresh tab with a worker on its own branch
```

When the worker is done it opens a PR. Run `task-done` in the worker's tab to clean up the worktree and close the tab. Whichever tab you run it from, it takes down the radio state of the worktree's own role (`worker-<repo>-<slug>`) and nobody else's (#377).

---

## How the workflow flies

```text
┌─ Zellij Tab 1 (main branch, always open) ──────────────────────┐
│                                                                │
│  /pm       → grooms backlog, creates tasks in the tracker      │
│  /planner  → reads code, writes spec into the task             │
│  task-work → spawns a new tab with a worker on a fresh branch  │
│                                                                │
└────────────────────────────────────────────────────────────────┘
        │
        │ task-work creates a Git worktree + new Zellij tab
        ▼
┌─ Zellij Tabs 2…N (one per task, isolated worktrees) ───────────┐
│                                                                │
│  /worker   → reads spec, implements, tests, commits            │
│  task-done → opens PR, removes worktree, closes the tab        │
│                                                                │
└────────────────────────────────────────────────────────────────┘
```

Each worker has its own checkout of the repo, so 4–8 of them can fly in parallel without colliding.

---

## How the dispatchers work

**Where each command is documented** (#397). The installed workflow doc lists the commands one line each, because every agent session loads it and few of them need a command reference. Each command's `--help` is the reference for what it does and which flags it takes, and [`docs/shell-commands.md`](docs/shell-commands.md) keeps the long form: why each behaviour is there, the incidents behind it, the log lines that tell one failure from another, and what differs per loadout. claude-jira's `task-watch` and `task-merge-gate` follow the same split since #401: the jira workflow doc keeps an index line for each and their settings bullets, which both read. A test fails when any template's managed region tops 10 KB (`tests/context_diet_size_guard.bats`).

`task-init` is a **project-aware dispatcher** that lives at the repo root: it detects the loadout and `exec`s that loadout's own copy. After install, they're symlinked into `~/.local/bin` and work the same regardless of which combo was installed last. (`task-board`, `task-pm`, `radio`, `ci-guard`, `task-config`, `task-remove` and `task-recreate-worker` are canonical single copies instead — see [`task-config`](#task-config--which-loadout-is-this-repo-on-and-switching-it) for why `task-config` and `task-remove` in particular cannot be dispatchers.)

**`task-done` and `task-work` are a third thing: they detect like a dispatcher and then compose instead of dispatching** (#236, #237). There is one `bin/task-done` and one `bin/task-work`, and the loadout decides which *modules* they source — a tracker module out of `lib/trackers/` and, for `task-work`, an agent module out of `lib/agents/`.

`task-done` composes a tracker only: its seven per-loadout copies were a three-variant file wearing seven hats (`claude-gh`, `claude-notion`, `kiro-gh` and `kiro-notion` byte-identical; the two locals byte-identical to each other; `claude-jira` seven lines off), and removing a worktree, sweeping radio state and closing a tab never depended on which *agent* was in the tab.

`task-work` composes both, because its 2124 lines of variation ran along two orthogonal axes rather than seven shapes. The **tracker** decides ref parsing, the slug a ref derives, the usage synopsis, the `.info` key (`GH_URL` / `JIRA_REF` / `NOTION_URL` / `TASK_FILE`), the worker-prompt payload and — on `local` only — the `state.json` + board bookkeeping. The **agent** decides the extra flags (`--plan` on claude; `-m` / `-a` on kiro), the preflight (kiro's #218 agent check), the launch line and the completion message. Everything else — worktree creation, the auto-refresh, the commit-msg guard, the radio env prefix, `--auto`'s effect on radio auto-submit, the tab id capture — is the one shared body. The agent module gets first refusal on each command-line token, so its flags cannot be interleaved into the shared `case`; `tests/task_work_agents.bats` pins that no agent module claims a shared flag.

A loadout is therefore {tracker × agent}, and the modules are keyed on the axes rather than on the combo: four tracker files and two agent files, not seven of each. `lib/trackers/_default.sh` carries the behaviour most trackers share, so a module overrides only what differs — `gh.sh` and `notion.sh` override nothing for `task-done`, and for `task-work` the trackers supply two predicates (`aw_tracker_is_ref`, `aw_tracker_ref_slug`) that drive one shared positional-resolution chain.

When you run one of them inside a project, the dispatcher detects the impl by looking at which workflow doc is present:

| File present | Combo |
|---|---|
| `.claude/jira-workflow.md`          | `claude-jira`   |
| `.claude/notion-workflow.md`        | `claude-notion` |
| `.claude/gh-workflow.md`            | `claude-gh`     |
| `.claude/local-workflow.md`         | `claude-local`  |
| `.kiro/steering/notion-workflow.md` | `kiro-notion`   |
| `.kiro/steering/gh-workflow.md`     | `kiro-gh`       |
| `.kiro/steering/local-workflow.md`  | `kiro-local`    |

So you can have different combos in different projects and never have to think about it.

**Overrides** (in priority order):

- `--impl <name>` flag
- `AW_IMPL=<name>` environment variable
- Auto-detection from the workflow file

`task-done` is worktree-aware: when run from a task worktree (which has no workflow doc), it falls back to inspecting the main worktree so detection still works. `task-board` detects from `--repo PATH` when that flag is given, since `task-work` and `task-done` call it that way from a worktree.

**`task-board` detects like a dispatcher, then either renders or refuses.** Since #238 there is one copy, `bin/task-board`: the two per-loadout bodies it used to `exec` were byte-identical, so the render now lives in the root file below the loadout check. It renders `tasks/_board.md` out of local task-file frontmatter, which only the two local-tracking loadouts have — so on a `gh` / `jira` / `notion` repo it exits non-zero naming the detected loadout and where that repo's board actually lives:

```
$ task-board                       # in a claude-gh repo
Error: task-board is only available on the local-tracking loadouts
       (claude-local, kiro-local); this repo uses 'claude-gh'.
       It renders tasks/_board.md from local task-file frontmatter,
       which a 'claude-gh' repo has none of — its board lives in GitHub Projects.
```

Every loadout links it anyway, on purpose: a command that explains itself beats one that is silently missing. Before #215 only the two `*-local` installers linked `task-board`, each straight at its own copy — so it was absent everywhere else, and installing both local loadouts left whichever ran last owning the symlink.

### What a launch copies, checks and waits for (#393)

A worktree holds what its fork point committed. Some repos commit the task-force install on a local branch and never push it, and a worktree forked from a ref without those commits (task-work's auto-refresh onto `origin/<base>`, a reviewer's PR head) used to boot with no `/worker` command, no radio hooks and no tracker MCP, while the launcher printed `Started` as usual. So `task-work`, `task-reviewer` and `task-recreate-worker` now do three things around every launch:

1. **Copy what the worktree lacks from the main checkout.** The list is the removal walk's own inventory (`la_sync_paths` in `lib/loadout-artifacts.sh`): the workflow doc, the role files and the on-demand skills, and on claude `CLAUDE.md`, `CLAUDE.local.md`, `.claude/settings.json`, `.claude/settings.local.json` and `.mcp.json`. Missing files only, never over one the worktree has. A branch whose own `CLAUDE.md` lacks the workflow import gets it in `CLAUDE.local.md`. The copies are kept out of the worktree's commits by a **per-worktree exclude**: `extensions.worktreeConfig` with `core.excludesFile` pointing at a file in the worktree's own git dir, which starts with a copy of your global excludes, since that setting replaces them for the worktree. The shared `info/exclude` is not used: the main checkout tracks these very files, and an entry there would also hide a new file of the same name in every other worktree. A worker's `git add -A` stages none of them. A later merge that brings the same files in tracked simply overwrites the copies, because git treats an ignored file as one it may replace, and from then on the tracked file wins. The launch says what it copied, and logs it (`grep 'worktree-sync:' ~/.task-force/radio/log`). A [local-only install](#local-only-install-nothing-reaches-the-repos-branches-327) copies its own set first, as before, under its own exclude block.
2. **Refuse before the agent starts** when the worktree still has no role file (`.claude/commands/<role>.md`, or kiro's `.kiro/agents/<role>.json`) or no `radio register` hook, naming which one is missing and the fix. `task-work` leaves the worktree and its sidecar for `task-recreate-worker <slug>` once the file is in place; `task-reviewer` unwinds its own, so a re-run is not blocked.
3. **Wait for the register**, up to 30s (`TASK_FORCE_REGISTER_WAIT`; for a recovery `TASK_RECREATE_WORKER_REGISTER_WAIT` still wins). The shared wait lives in `lib/register-wait.sh`. When none lands, the launcher warns and exits 0, since the tab and the agent are up, and says which case it is, checked from the worktree: no role file (the role never started: retry), no radio hook (it runs and its own `radio send` still works, but nothing can wake it: do not retype its prompt), or both there (still starting, or a startup prompt such as claude's folder-trust question is waiting in the tab).

---

## `task-config` — which loadout is this repo on, and switching it

`task-config` is the one task-force command that is deliberately **not** a dispatcher. `task-work` and `task-done` compose (#236, #237) and `task-board` refuses off the local loadouts (#215), because all three act *within* one loadout and only need to resolve which; `task-config` acts *across* them, has to know about a loadout the repo is not on, and has to keep working when detection is ambiguous — which is exactly when you reach for it. So it is a canonical single copy, like `task-pm` and `radio`.

### `task-config show`

```
$ task-config show
  loadout   : claude-gh
  assistant : claude
  tracker   : gh  (owner=martin-conur repo=task-force project=1)
  config    : .claude/gh-workflow.md
  owns      : .claude/commands/pm.md
              .claude/commands/planner.md
              .claude/commands/worker.md
              .claude/commands/reviewer.md
              .claude/skills/radio-troubleshooting/SKILL.md
              CLAUDE.md  (the @.claude/gh-workflow.md import line)
              .claude/settings.json  (radio hooks + seeded allow-list)
```

**`show` never refuses — it describes and signals.** The states every other command treats as fatal are output here, because describing them is the whole point:

```
$ task-config show                 # a repo with no loadout
  loadout   : none

No loadout configured in /path/to/repo; run task-init to pick one:
  task-init            # interactive picker
  task-init claude-gh  # or name one: claude-jira claude-notion claude-gh …
```

```
$ task-config show                 # a repo with two, on different trackers
Ambiguous: 2 loadouts are configured in /path/to/repo.
Every task-force dispatcher refuses in this state.
  … a full block for each match …
Pick one, then remove the other:
  task-config set loadout <name> --impl <the-one-to-replace>
```

Both exit non-zero, so a script can still branch on it. Before this, the only way to find the *second* workflow doc behind `Error: multiple agentic-workflow impls detected` was to know which seven paths to stat.

### `task-config set`

```bash
task-config set assistant kiro            # same tracker, swap claude → kiro
task-config set tracker local             # same assistant, swap the tracker
task-config set loadout claude-notion     # swap both at once
```

Five steps, every time: detect the current loadout, carry the tracker settings off its workflow doc, remove its artifacts, hand the settings to `<new-loadout>/bin/task-init --force`, report what moved. Step 4 is a delegation, not a reimplementation — `task-init` already knows how to render every template, preserve placeholders and merge hooks idempotently, and a second copy of that here would be a second thing to keep in step.

`--dry-run` prints the plan and changes nothing; otherwise a TTY run confirms first, and `--yes` skips the prompt. In an ambiguous repo, `--impl <name>` says which loadout to replace.

An `--impl` — or an ambient `$AW_IMPL` — naming a loadout that is **not** configured in this repo is refused by `set` rather than believed. `aw_all_impls` answers "is this a loadout name" and says nothing about what the repo has, so before #227 the pinned name was taken at face value and every value below it derived from that name instead of from reality: `task-config set tracker notion --impl kiro-gh` on a claude-gh repo removed kiro-gh's nonexistent artifacts and installed kiro-notion *beside* the untouched `.claude/gh-workflow.md` — two loadouts configured, which is the ambiguous state this command exists to prevent.

`show` is the deliberate exception, and does **not** refuse: it is the command you reach for when a repo is confusing, so a refusal would break the one contract that makes it useful. It annotates and signals instead, because describing is not the same as asserting:

```
$ task-config show --impl kiro-gh    # in a claude-gh repo
  loadout   : kiro-gh  (NOT configured here — pinned via --impl / $AW_IMPL)
  assistant : kiro
  tracker   : gh  (unset — fill in .kiro/steering/gh-workflow.md)
  config    : .kiro/steering/gh-workflow.md
$ echo $?
1
```

Without that first-line annotation the `tracker` line reads as "kiro-gh *is* configured, the values just aren't filled in" — an affirmative invitation to go edit a file that does not exist, in the one command whose whole job is telling you what is configured.

The non-zero exit is the **third** instance of the same describe-but-signal rule the no-loadout and ambiguous cases follow, and was the only one of the three exiting 0 — so `task-config show --impl X && do_something` proceeded on a phantom, which is the same success-signal-for-work-that-did-not-happen shape as the `--impl` bug the guard above exists for. The annotation and the exit status are driven by the same doc-existence test, so the line printed and the status returned cannot drift apart.

**Settings carry across a `set assistant`, and cannot across a `set tracker`.** claude and kiro render the same template shape per tracker, so `owner` / `repo` / `project` move over cleanly on a `gh` repo. Different *trackers* share no fields at all, so there is nothing to carry and `task-init` prompts for the new ones exactly as on a first install. That asymmetry is correct rather than a gap.

**Notion carries too (#225).** Carry-over works by handing `task-init` the old values as flags, so the notion loadouts take `--tasks` / `--projects` / `--board`, the same shape as jira's `--site` / `--key` / `--board`. A `claude-notion ↔ kiro-notion` switch reads the three IDs out of the old doc and passes them forward, so you never re-paste them. That matters most on notion: the IDs are opaque strings that cannot be derived from a URL, which is why `task-init claude-notion --help-ids` exists. `--tasks` and `--projects` take the data-source URL `task-config show` prints (`collection://<id>`) or the bare id, and `task-init` adds the prefix.

`kiro-jira` is refused by name, because the assistant × tracker grid has exactly one hole (#92):

```
$ task-config set tracker jira          # in a kiro-gh repo
Error: there is no 'kiro-jira' loadout.
       The assistant × tracker grid has one hole: jira is not
       available on kiro (#92). Everything else exists.
```

### Both assistants, one active: `task-config add` / `use` / `sync` (#293)

Some repos move back and forth between claude and kiro. Before this, each move was a `set assistant`, which removes one assistant's files and installs the other's, so every switch dirtied the repo for a choice that is really per person and per moment. The two assistants' files never collide (`.claude/…` against `.kiro/…`). Only detection kept them apart, because two workflow docs read as an ambiguous repo. So now both can be installed and committed once, and the choice between them lives in local, untracked state:

```bash
task-config add assistant kiro   # install kiro-<tracker> beside claude-<tracker>, settings carried
task-config use kiro             # git config task-force.assistant kiro: no tracked file changes
task-config use claude           # and back
task-config sync                 # make the two docs' tracker settings agree again
task-config remove assistant kiro  # drop one again: the mirror of add, the kept one goes active
```

`add` keeps the assistant you are on active, so nothing changes until you `use` the other. Both change only the main checkout. A live worktree keeps the files it was forked with, so `add` and `use` end by listing every worker worktree that has no radio hooks for the new assistant, each with the `git -C <worktree> merge <base>` it needs, and say so when the new loadout is not committed yet, since a merge brings only what is (#304). It is a warning, not a refusal. `task-recreate-worker` refuses to launch there, and `task-work --from` refuses to fork from such a ref. A clone that has both committed but no local choice yet is refused by every dispatcher, with a pointer to `task-config use`. Linked worktrees share the repo's git config, so a worker's worktree resolves the same way its main checkout does.

**Detection precedence**, highest first:

1. `--impl <name>`
2. `$AW_IMPL`
3. a launcher's `--agent <claude|kiro>`: `task-work`, `task-pm`, `task-reviewer`, `task-recreate-worker`
4. the active assistant, which resolves a multi-match **only** when the matches share one tracker and differ by assistant
5. a single match

Two loadouts on different trackers stay refused, whatever the active assistant says. `--agent` is a per-launch override: it puts one worker, PM or reviewer on the other assistant without flipping the repo. `--agent` that contradicts `--impl` / `$AW_IMPL` is refused rather than dropped. Mixed workers in one repo work because radio records the agent per role (`<role>.agent`), and that is what wakes and `task-monitor` read. `task-done` has no agent axis. `task-work` also writes `AGENT=` into the worktree's `.<slug>.info` sidecar, so `task-recreate-worker` without `--agent` relaunches a worker on the assistant it was launched on, not on whichever one is active now. It falls back to the repo's answer when that assistant is no longer installed.

**Drift.** The tracker settings are written into both workflow docs. `add` and `set` keep them identical, but a hand edit to one leaves the two assistants pointed at different boards. `task-config show` compares them on a dual repo, names every field that differs with both values, and exits non-zero. There is one way to resolve it: `task-config sync`. The active assistant's doc wins, or `sync --from <assistant>` picks the other one. Only the other doc is re-rendered, through its own `task-init --force --workflow` with the settings as flags.

**`set`, `remove` and `task-remove` on a dual repo.** `set assistant A` is refused and changes nothing, `--yes` or not (#303). A is already installed, so the command can only mean one of two things, and #293 guessed the destructive one: a user testing the dual setup ran `set assistant claude` expecting a switch and lost every kiro file. The refusal names both: `task-config use A` switches and keeps the other, and `task-config remove assistant <other>` drops the other. `remove assistant` is the mirror of `add`: it previews what it deletes, confirms on a TTY, and makes the kept assistant active. It refuses the only assistant installed, since that would leave no loadout (use `set assistant` or `task-remove`). `set loadout` onto the same tracker is refused like `set assistant`; onto another tracker it removes both and installs the one named. `task-config show` on a dual repo prints the switch in one line: `switch: task-config use <other> · launch one: task-work … --agent <other>`. In a single-assistant repo `set assistant` still swaps the one for the other. `set tracker` is refused with the two commands that do it (`set loadout <a>-<t>`, then `add assistant`), because it would have to reinstall both. `task-remove` removes both, as it removes every detected loadout, and clears the active-assistant setting. On the local tracker the pair shares the `tasks/` scaffolding and the `.gitignore` entry, so those stay while either loadout does and go with the last.

jira cannot be dual until a kiro-jira loadout exists (#92): `add assistant kiro` on a claude-jira repo is refused with the same message as `set`.

### What a switch removes, and what it leaves alone

Removal is the inverse of `task-init`'s idempotent merge (#183, #212): it takes out **only** task-init's own entries, and deletes a file only when nothing else was in it.

| Artifact | What removal does |
|---|---|
| `.claude/<t>-workflow.md` / `.kiro/steering/<t>-workflow.md` | deleted — it is the detection key, so leaving it is the multi-match state this exists to avoid. Repo-specific sections below the managed-region end marker (#183) are copied to `<doc>.bak` first, the way `task-init`'s own adoption path does it |
| `.claude/commands/{pm,planner,worker,reviewer}.md` | deleted only where the file still matches the copy your loadout ships. One you have edited is kept — and keeps its directory. A command of your own beside them is never touched |
| `.kiro/agents/{pm,planner,worker,reviewer}.json` | the radio hooks are stripped first, then the file is deleted only if what remains matches the shipped agent config. A customized one keeps your edits and loses only our hooks |
| `.claude/skills/<name>/SKILL.md` / `.kiro/skills/<name>/SKILL.md` | the on-demand skills (#398), handled like the role files: deleted only while the file matches the shipped copy; one you have edited is kept |
| `.kiro/hooks/radio-*.json` (inert, pre-#218) | deleted, and only the ones recognisably radio's |
| `CLAUDE.md` | the `@.claude/<t>-workflow.md` line is stripped; the file survives with your own content, and is deleted only if that line was all it held |
| `.claude/settings.json` | the radio hook entries (matched as `(.command // "") \| startswith("radio ")`, the same test task-init's merge uses on itself) and the seeded allow-list literals are stripped; your own hooks, allow entries, `deny`, `model` and everything else stay |
| `tasks/` (local loadouts) | the `README.md` / `_board.md` scaffolding goes; **your backlog stays**, and the run says how many files it kept |
| `.gitignore` (local loadouts) | only the `.git/task-force/` line is removed |
| `.claude/`, `.kiro/`, `.claude/commands/`, `.claude/skills/`, … | reclaimed only once removal has actually emptied them |

The role files get the most care because they are the likeliest place a switch could destroy work. `task-init` installs them through `install_file`, whose `keep` / `prompt` policies let an existing file survive a re-run — and on kiro it then merges the radio hooks *into* whatever survived (#218, #222), so an agent config can be your work carrying our entries. So removal never deletes a role file it cannot prove is `task-init`'s own, and errs toward keeping: a file that doesn't match the shipped copy — because you edited it, or because the checkout has moved on since you installed — is kept, with a line saying so rather than silently.

One accepted imprecision: the seeded allow-list is matched as a literal set, so a permission you independently wanted *and* task-init also seeds (`Read`, `Bash(ls *)`) goes away with a switch. `--dry-run` is the mitigation. A provenance manifest was weighed and rejected — `task-config` only ever removes one *named* loadout's artifacts, never "everything task-init ever did to this repo", so the set is derivable from the loadout name alone.

The removal engine lives in `lib/loadout-artifacts.sh` rather than inside `task-config`, because [`task-remove`](#task-remove--take-task-force-back-out-of-a-repo) is its second consumer.

### `task-config profile`

`task-config profile add|list|show|test|remove` writes and checks [agent profiles](#agent-profiles----profile-name) in `~/.task-force/profiles.toml` (#356). Profiles belong to the machine, not to a repo, so these work outside a repo too. The walkthrough is [Using another model provider](#using-another-model-provider).

---

## `task-remove` — take task-force back out of a repo

`task-remove` is that second consumer: the same removal walk with no install after it. Canonical rather than dispatching, for `task-config`'s reasons.

```bash
task-remove --dry-run              # the plan, changing nothing
task-remove                        # TTY: previews, then asks
task-remove --yes                  # no prompt
task-remove --purge --dry-run      # what the override would additionally take
task-remove --impl kiro-gh --yes   # in an ambiguous repo, just that one
```

Two situations want it. **The project is done** and the workflow config is dead weight. Or — the one that actually stings — **a PR against a repo that doesn't use task-force**: you `task-init`'d someone else's repo to work in it, and the diff would otherwise carry `.claude/commands/`, a `settings.json` hook merge, a `CLAUDE.md` import line and a workflow doc the upstream maintainer never asked for. The old workaround for that (commit `task-init`'s output as one commit, `git revert` it before opening the PR) is cheap and exact, and still works; it degrades once anything else has touched `.claude/settings.json` since that commit, or when the init was never isolated into a commit in the first place.

It removes exactly what [a switch removes](#what-a-switch-removes-and-what-it-leaves-alone) — same table, same keep-bias, same `<doc>.bak` — plus one artifact a switch has no business touching: the **`commit-msg` ci-guard hook** `task-work` installs (#194). Where the chain-install preserved a pre-existing hook as `commit-msg.local`, that name is put back. Only a hook carrying task-force's own marker is removed, so a `commit-msg` of yours — or husky's, via `core.hooksPath` — is named and left alone. Git shares one hooks directory across every worktree of a repo, so this is a repo-wide removal made from whichever worktree you are standing in, and the run says so.

On a [local-only install](#local-only-install-nothing-reaches-the-repos-branches-327) it also strips the import from `CLAUDE.local.md` and the radio entries from `.claude/settings.local.json` (each deleted only when nothing of yours is left in it), removes its block from `.git/info/exclude` and unsets `git config task-force.install`. Those last two go with the last loadout only.

With no `--impl`, **every** loadout detected in the repo is removed. "Take task-force out" means all of it, and leaving one behind is the multi-match state every dispatcher refuses on. An `--impl` / `$AW_IMPL` naming a loadout that is not configured here is refused: it would otherwise walk a loadout that isn't there, remove nothing, and still print `task-force removed from <root>` — and for the strip-before-a-PR case that success line is the only thing you would check before shipping every artifact you meant to take out (#227).

### What `task-remove` deliberately does not touch

| | Why |
|---|---|
| `~/.local/bin/task-*` symlinks, the shell-rc `PATH` line | That is the **global** install, shared by every repo on this machine. Removing it because one project ended would break every other project. A `--global` flag is a separate ask; until then, `rm` the symlinks and the rc line by hand |
| live worktrees, `~/.task-force` radio state | `task-done --remove-worktree` already owns worktree teardown and mailbox sweeping |
| your `CLAUDE.md`, `settings.json`, `.gitignore` and `tasks/` backlog | Only task-init's own entries come out of them; a file is deleted only when nothing else was in it. `--purge` does not change this — see below |

The run prints that boundary every time, because "it didn't happen" is not something you can see in the output otherwise.

### `--purge`

By default a role file that no longer matches the copy your loadout ships is **kept and reported**, because `task-init`'s `keep` policy means it may be your work. That bias is right, and it is also imprecise in one direction worth naming: it fires on a merely **stale install** too. A repo set up from an older checkout has role files that no longer byte-match what the current checkout ships, so they are kept even though you never touched them. For a `task-config set` that is cosmetic residue. For `task-remove` it is a file in the diff your reviewer reads.

`--purge` deletes what the default would keep: a role file that differs from the shipped copy, the `<doc>.bak` (the one this run would have written, and any an earlier run left), and the `tasks/` backlog — "the project is done" being a real reason to want that gone.

What it does **not** do is widen removal to files that are only partly ours. `CLAUDE.md` still loses only the import line, and a `settings.json` with your own hooks still keeps them. The override changes what counts as *task-force's*, not what counts as *yours*.

Run it without `--purge` first and read the list. That ordering is the whole safety argument — the default names every file it keeps, and the run points at `--purge` only when there is something it would actually take, so you act on a list you have seen rather than on the tool's guess. `--purge --dry-run` shows it before it happens.

---

## `task-recreate-worker` — get a worker back after its tab died

A machine restart kills every role on the box at once. On 2026-09-28 that was ten clean `unregister` lines in one second across four repos — and not one line of work lost, because the work was never in the tab. The worktree, its branch, `task-work`'s `<worktree-base>/.<slug>.info` sidecar, radio's `<role>.loadout` / `<role>.agent` (#188) and `<role>.auto-submit` (#246) sidecars and the role's mailbox all sit on disk and survive a reboot untouched. What dies with the zellij server is the tab, the radio session file, and `$TASK_FORCE_ROLE` (#229).

Nothing covered getting back in. `task-work <slug>` refuses, because the branch and worktree already exist — which is right, and #38 made it a hard stop on purpose. `task-done` is the opposite operation. So the recovery was a hand-rolled tab, a `cd`, a guess about resuming, and a session radio had no name for: the worker on #223 was rebuilt that way, finished the work, opened its PR, and could not deliver its report to PM.

```bash
task-recreate-worker issue-223           # fresh session; tab, role and mail rebound
task-recreate-worker issue-223 --auto    # hands-off: auto-submit (and auto permission mode on claude)
task-recreate-worker issue-223 --auto-submit   # auto-submit only; otherwise as recorded
task-recreate-worker add-auth --resume   # resume the old session (id recovered, else picker)
task-recreate-worker issue-223 --force   # a session still looks live; do it anyway
task-recreate-worker issue-223 --kill-stale   # agent processes still in the worktree: stop them, then recover
task-recreate-worker issue-223 --session rec   # open the tab in zellij session 'rec'
```

It opens a fresh tab on the **existing** worktree and launches the agent with the same role env `task-work` injects. That last part is the whole point: `SessionStart` registers the role, so the worker is wakeable again and its report goes out as itself instead of `from: unknown`. Before it launches, it reports what it found — the task reference (read under the tracker's own sidecar key, `GH_URL` / `NOTION_URL` / `JIRA_REF` / `TASK_FILE`, and relaunched with it), the base branch, unpushed commits, whether a PR already exists, and how much mail queued while the role was offline (plus, separately, anything gc already moved to `dead-letter/`, which a register will **not** redeliver).

**It never creates, reuses or removes a worktree.** If the worktree is gone, that is new work and it says so, naming `task-work`. The two commands must not overlap: silently recreating the tree would hand the rebuilt worker an empty checkout and lose whatever the branch was carrying.

**Fresh is the default; `--resume` is the opt-in.** A fresh start is the safer one — its register-time backlog drain (#168) puts the queued handoff in front of the agent on turn one, and its role env is right from the first turn. `--resume` is for uncommitted exploration worth keeping, and it is claude-only. It recovers the session id from the `SessionEnd` payload radio logged on the last unregister, pinned to this role *and* this worktree's own `cwd` *and* a transcript file that still exists — and when any of those three does not hold it hands over to Claude's picker and says which happened. It is a hint, not a mechanism: the radio log self-rotates past ~1MB, and a hard kill fires no `SessionEnd` at all. Resuming the wrong session silently would be far worse than a picker.

**It refuses when the role still looks live** — a zellij tab of that name is open, or the session file's heartbeat is newer than an hour, which it asks `radio orphans` rather than re-deriving. The first hour after a reboot looks exactly like a live session, so that refusal has a way through: read it (it names which signal fired), then `--force`.

**It refuses while agent processes are still running in the worktree** (#305). A closed tab does not reliably take its agent with it. In recommender-systems three kiro workers' processes (`kiro-cli-chat chat`, the bun `tui.js` front end and `kiro-cli-chat acp`) outlived their closed tabs for up to two days, one of them in a worktree git had already pruned. They were idle only because the kiro credits had run out, and they would have resumed beside the claude workers this command had since started in the same worktrees. The tab and the heartbeat could not see them. So the command also asks the kernel: it lists every process that is an agent, plus its children: the `claude` or `kiro-cli*` binary, a bun or node launcher whose script is one, or a shell `-c` wrapper that runs one, the way `task-work` launches agents. It judges by what runs, not by any word on the command line, so `less docs/claude` is not an agent. The processes it lists are those whose cwd is inside the worktree. It refuses with their pid, start time and command. `--force` does not get past this, because it overrides a judgement about bookkeeping, and these are processes. `--kill-stale` stops them first: TERM, then KILL whatever is left after 5 seconds, after a `[y/N]` on the terminal (`--yes` skips the prompt; with no terminal and no `--yes` it refuses and signals nothing). Just before signalling it scans again and signals only a pid that is still listed with the same start time, so a process that exited during the prompt, or a pid since recycled, is left alone. Whether a process is still running is decided by scanning again, not by `kill -0`, which fails alike for a process that is gone and for one it may not signal; a process that survives the KILL, or refuses the signal, stops the recovery. The scan is one `ps` over the process table, then a cwd lookup for the agent candidates only: `/proc/<pid>/cwd` on Linux, one batched `lsof -a -d cwd` elsewhere. It lives in `lib/worktree-procs.sh`. `TASK_FORCE_NO_PROC_SCAN=1` turns it off; the test suite sets it, so no test reads the machine's process table.

**A kiro tab takes its processes with it** (#388). Probed on kiro-cli 3.1.0, in a scratch zellij session: `zellij action close-tab-by-id`, closing the pane and `zellij kill-session` each HUP the pane's foreground group, `kiro-cli chat` and its bun `tui.js` front end, and none reaches the backend. That runs in a session of its own, with no controlling terminal (`Ss`, tty `??`). On the V3 engine it is `…/kiro-cli/node … acp-server.js`, which outlived all three closes, reparented to pid 1; idle, it exited by itself 35 to 90 seconds later. On V2 it is `kiro-cli acp`, which outlived the tab by 2 to 4 seconds. A backend busy on a turn was not probed, and #305's outlived its tab by two days. claude goes with its tab.

So the kiro launch lines of `task-work`, `task-recreate-worker` and `task-reviewer` start the agent under `bin/agent-supervise`, by absolute path. It runs kiro as its child, in the foreground. A tab close HUPs it and kiro alike, and bash runs a trapped signal only once the foreground child is done, so the supervisor outlives the agent. Then it scans the worktree with the same `aw_worktree_agent_procs` and stops what it lists with `--kill-stale`'s `aw_kill_worktree_procs`: TERM, KILL after 5 seconds, each pid re-checked against its start time first. The same happens when kiro exits on its own. Each process, and the outcome, is a `reap:` line in radio's log, never terminal output, since the pane may be gone. The worktree is the cwd taken physically at launch, because `task-done` removes the worktree before it closes the tab and the kernel still names a deleted cwd by that path. It reaps only in a linked worktree, never a main checkout, so the kiro PM (in the main checkout, `exec`'d in place) is not supervised. `TASK_FORCE_NO_REAP=1` turns it off. A SIGKILL to the supervisor stops nothing, which is what this command's refusal and `task-done`'s warning are still for.

The probe also showed the scan was blind to that orphan: on macOS kiro's bundled `bun` and `node` live under `~/Library/Application Support/kiro-cli/`, whose space split the path across `ps` fields, so neither read as an agent, and once reparented to pid 1 neither was any agent's child. The match now rejoins the path and takes a `…/kiro-cli/bun` or `…/kiro-cli/node` as an agent.

**`--session <name>` opens the tab in another zellij session** (#291). By default the tab opens in the session the command runs in. With `--session`, every zellij call it makes (the live-tab check, `new-tab`, the tab-id capture) goes to `zellij -s <name>` instead, through `aw_zellij` in `lib/zellij-tab.sh`. A session that is not running is refused before anything changes, because `zellij -s` against a missing session prints a session list rather than failing, and this command must never create a session. This is how task-monitor's `R` reaches a repo whose session is not the monitor's.

**The stale `TAB_ID` is the trap worth knowing about.** zellij's server restarted, so the id still sitting in the sidecar is either absent or now belongs to an unrelated tab, and since #218 `radio register` *recovers* `TAB_ID` from that file when its own name lookup misses — so a naive re-register adopts it. This strips it **before** the tab is spawned and writes the new one after: a register that beats us to the write then finds nothing to adopt and resolves the new tab by name, which by then is the right one.

**It refuses a worktree that has no radio hooks for its agent** (#304). Each assistant reads its hooks from a file in the directory it runs in: `.claude/settings.json` for claude, `.kiro/agents/worker.json` for kiro (or the global `~/.kiro/agents/worker.json`, which kiro-cli falls back to). A worktree holds what was committed when it was forked. So in a repo that gained a second assistant with `task-config add assistant`, a worker forked before that commit has no hooks for the new one. That is how #304 was found. kiro credits ran out, the in-flight workers were relaunched with `--agent claude`, and claude started in worktrees cut two days before the claude loadout was committed. No `SessionStart` register, no Stop drain, no prompt-hook; the session files still said `AGENT=kiro`. The check is a `radio register` hook in that file. When it is missing, the command refuses before it changes anything and names the fix: `git -C <worktree> merge <base>`, with the base from the sidecar. When the base does not carry the hooks either, it says to commit them there first. Merging the base adds nothing to the PR's diff, since the base already has the files. `--no-launch` skips the check, since it starts nothing.

**"Recovered" means the register landed.** Before #304 the line was printed on faith, so a hookless agent got it as readily as a working one, along with "will surface N queued message(s)". Now, after the launch, the command waits up to 30 seconds (`TASK_RECREATE_WORKER_REGISTER_WAIT`, else the shared `TASK_FORCE_REGISTER_WAIT`) for the role's session file to show a register newer than the launch, by the expected `AGENT`, with a `TAB_ID`, and matching the tab id it just captured when it captured one. A stale file left by the old agent fails the first test; a register with no tab binding fails the last. Only then does it print `Recovered`, the agent and tab id it registered with, and the queued-mail line. Otherwise it warns, on stderr, that the agent started but has not registered, says why the session file does not count, and names the likely causes. The usual one is a startup prompt in the new tab: claude's folder-trust question, kiro's upgrade dialog, or claude's session picker under `--resume`. The register follows once it is answered. It still exits 0, because the tab and the agent are up. task-monitor's `R` reads only a failure, so it does not show this warning; the board's own state for the worker does.

---

## Agent profiles — `--profile <name>`

A profile runs Claude Code through an Anthropic-compatible gateway: an open model on Fireworks, say. `task-work`, `task-reviewer`, `task-recreate-worker` and `task-pm` all take `--profile <name>`, and read it from `$TASK_FORCE_HOME/profiles.toml` (default `~/.task-force/profiles.toml`), one table per profile (#355). Which variables a profile must carry comes from the #354 spike, [`docs/agent-profiles-spike.md`](docs/agent-profiles-spike.md), which ran a real worker and reviewer this way:

```toml
[profiles.fireworks-glm]
agent   = "claude"
model   = "glm-latest"
env     = { ANTHROPIC_BASE_URL = "https://api.fireworks.ai/inference", ENABLE_TOOL_SEARCH = "true" }
key_env = { ANTHROPIC_API_KEY = "FIREWORKS_API_KEY" }
# pin = { sonnet = "…", haiku = "…", opus = "…", subagent = "…" }   # each defaults to model
# max_context_tokens = 200000                                       # becomes CLAUDE_CODE_MAX_CONTEXT_TOKENS
```

```bash
task-work https://github.com/you/repo/issues/42 --profile fireworks-glm
task-reviewer 57 --profile fireworks-glm
task-pm --profile fireworks-glm
task-recreate-worker issue-42              # relaunches on the profile it was started with
task-recreate-worker issue-42 --no-profile # or without it
```

**What reaches the agent.** A tab starts from the zellij server's environment, so a variable in front of `task-work` never reaches the agent (spike, section 7). The launcher splices the profile into the tab's env prefix instead, beside the radio role:

- `env`, as given, each value `printf %q`-quoted.
- `ANTHROPIC_DEFAULT_SONNET_MODEL`, `ANTHROPIC_DEFAULT_HAIKU_MODEL`, `ANTHROPIC_DEFAULT_OPUS_MODEL` and `CLAUDE_CODE_SUBAGENT_MODEL`, each from `pin`, else from `model`. A profile with no `pin` table still pins all four. The Sonnet pin is the one that matters most: unpinned, the auto-mode classifier asks the gateway for `claude-sonnet-5`. `CLAUDE_CODE_AUTO_MODE_MODEL` is not set, since on its own it did not move the classifier.
- `ANTHROPIC_MODEL` and `--model` on the `claude` line, both from `model`. On `task-reviewer` the profile's model wins over its `claude-sonnet-5-5` default and over a pre-set `ANTHROPIC_MODEL`.
- `CLAUDE_CODE_MAX_CONTEXT_TOKENS` from `max_context_tokens`. Without it Claude Code assumes a 200k window for a model it does not know.
- `TASK_FORCE_PROFILE=<name>`, which radio records.

`task-pm` runs the agent in place, so it exports the same set instead. A profile is never inherited: a `task-reviewer` dispatched by a profiled PM without `--profile` runs on its Sonnet default, not on the `ANTHROPIC_MODEL` the PM's profile exported, and says so.

**The key is never on a command line or in a file.** `key_env` names the variable that holds the key, and the prefix carries a reference to it, `ANTHROPIC_API_KEY="${FIREWORKS_API_KEY:?…}"`, quoted so the launcher does not expand it. The tab's `bash -ic` sources your rc and expands it there, so `ps` never shows the value, and no sidecar, session file, log line or queue entry ever holds it. Export the variable from your shell rc. The launcher checks that it is set in its own environment before it creates anything, and the `:?` stops the agent from starting in a tab whose rc does not export it, where Claude Code would otherwise send the machine's saved key to the gateway.

**`ANTHROPIC_API_KEY` only.** `ANTHROPIC_AUTH_TOKEN` is refused as a `key_env` target: with it, Claude Code also sent the machine's saved Anthropic Console key as `x-api-key`, so the gateway received the user's Anthropic key, and every request failed with 401 (spike, section 6). A credential in `env` is refused too, since its value would sit on the launch line. `apiKeyHelper` is not supported here.

**Refusals.** Each launcher refuses, before it creates a worktree, opens a tab or renames one, and says why:

- an unknown profile (it lists the ones defined), or no `profiles.toml` at all
- a profile with no `model`: every tier and `--model` default to it, and without one a launcher's own Claude default (the reviewer's Sonnet) would go to the gateway
- a profile whose `agent` is not the agent being launched (`--agent` switches the launch). Profiles are claude-only for now: the variables are Claude Code's
- a `key_env` source variable that is unset or empty
- a file that does not parse, with the line. task-force reads a TOML subset, with no python or toml tool needed: tables, `key = value` with one-line basic or literal strings, integers, booleans and one-line inline tables, and comments
- a schema error: an unknown field or `pin` tier, `ANTHROPIC_AUTH_TOKEN` or another target in `key_env`, a key in `env`, an `env` that sets `TASK_FORCE_*`

**Recorded by name.** `task-work` writes `PROFILE=<name>` into the worker's `.<slug>.info` sidecar. radio writes `<role>.profile` beside `<role>.agent`, and `PROFILE=` into the session file, from `TASK_FORCE_PROFILE` at register; a register without one removes it, and a hand repair (`radio register --role …`) keeps it. `task-recreate-worker` relaunches on the recorded profile unless `--profile` names another or `--no-profile` drops it, and refuses if it no longer resolves. `task-monitor-snapshot` reports `profile` on the PM, on each in-flight worker and on every session object, and task-monitor shows it beside the agent (`claude·fireworks-glm`).

**Without `--profile` nothing changes**, unless a workflow doc names a default (#357):

- **Reviewer profile** (every loadout's doc): `task-reviewer` with no `--profile` reviews on it, and says so; `--no-profile` skips it for one review. claude only, so a kiro reviewer ignores it. A name that does not resolve refuses the review and names the setting.
- **Worker profile for auto tickets** (claude-jira): the profile a `task-watch` ticket's first run is dispatched on. A retry after a failed run goes to the default instead (see [Auto intake](#auto-intake-task-watch)). Manual dispatches never use it.

Both are `none` by default, which changes nothing, and both can be written with `task-init --set "<setting>=<name>"` (#346), so a config tool can set them per repo.

**What still needs a human, or the gateway:**

- The first auto-mode session through a gateway on a machine shows Claude Code's classifier billing notice and waits for `y`. That holds a hands-off worker until someone answers it, once.
- Claude Code's cost display and `modelUsage` miss the classifier's calls, and price an unknown model with a guessed rate. Verify routing and cost on the gateway's side: its logs, or its billing page.

### Using another model provider

`task-config profile` (#356) writes and checks a profile for you, so you do not need to know the variable names above. Four steps, with Fireworks as the example:

**1. Export the key from your shell rc.** A worker's tab sources your rc, and that is the only place the key comes from:

```bash
echo 'export FIREWORKS_API_KEY=fw_…' >> ~/.zshrc   # or ~/.bashrc
exec $SHELL
```

**2. Add a profile from a preset.** The profile names the variable, never its value:

```bash
task-config profile add fireworks-glm --preset fireworks --model glm-latest --key-env FIREWORKS_API_KEY
```

`add` checks the profile with the same reader the launchers use before it writes anything, so it never writes one a launch would refuse, and it warns when the key's variable is unset. It appends one `[profiles.<name>]` table to `profiles.toml` and leaves your other profiles and comments as they were. The written profile stands alone: a preset is only where its values came from. The options:

- `--preset <name>`: a starting point from `lib/profile-presets.toml`. `fireworks` is the spike's verdict: base URL `https://api.fireworks.ai/inference`, `ENABLE_TOOL_SEARCH=true`, every tier on `--model`. `anthropic` is Anthropic's API with a key of its own.
- `--base-url <url>`: instead of a preset, or over its base URL, for any gateway that takes the key as `x-api-key`.
- `--model <id>`, required: the gateway's model id. Every tier defaults to it.
- `--key-env <VAR>`, required: the variable holding the key. It is sent as `ANTHROPIC_API_KEY`.
- `--pin <tier>=<id>` (repeatable): `sonnet`, `haiku`, `opus` or `subagent` on another model.
- `--env <K>=<V>` (repeatable): another variable, or a preset's with another value.
- `--force`: replace a profile of that name where it stands in the file.

There is no `--auth`. Profiles send the key as `x-api-key` only, since `ANTHROPIC_AUTH_TOKEN` leaked the machine's Anthropic key to the gateway (spike, section 6). That is why OpenRouter and LiteLLM have no preset: both document Claude Code only through `ANTHROPIC_AUTH_TOKEN` (the `Authorization: Bearer` header). A gateway that also accepts `x-api-key` works with `--base-url`.

**3. Test it.** One short, non-interactive `claude -p` run through the profile, with the variables a launch sets, in a throwaway directory, registering no radio role:

```console
$ task-config profile test fireworks-glm
profile test: fireworks-glm (model glm-latest, ~/.task-force/profiles.toml)
  auth      : ok
  answered  : accounts/fireworks/models/glm-5p3
  tool use  : ok (Read)
  elapsed   : 13s
OK
```

It asks the model to read a file with the `Read` tool and answer with its contents. Any failure exits non-zero and prints the gateway's error. A gateway that never answers is given 60 seconds: then `claude` is stopped and the test fails with `timed out after 60s`. `--timeout <secs>` or `$TASK_CONFIG_PROFILE_TEST_TIMEOUT` changes that. The key never appears in the output, even when the gateway echoes it back.

**4. Launch on it:**

```bash
task-work https://github.com/you/repo/issues/42 --auto --profile fireworks-glm
```

The rest:

```bash
task-config profile list                  # name, agent, model, base URL
task-config profile show fireworks-glm    # every variable a launch sets; the key's variable as set or unset
task-config profile remove fireworks-glm  # cut it out, leaving the rest of the file alone
```

`profiles.toml` stays yours to edit by hand. `remove` refuses a profile it cannot cut out cleanly, one written as dotted keys under another table, rather than touch other lines.

---

## `task-monitor-snapshot` — the board as JSON

With task-force a ticket takes minutes, and a session runs ten or more of them, all referred to by number. The PM and the workers keep up; the human driving the PM loses track of what `#262` was. `task-monitor-snapshot` is the data layer of task-monitor (epic #272): it prints one JSON document saying what is **in flight**, what is **next** and what is **done** in a repo, each as a title plus a plain one-paragraph description, and whether the repo **needs you**.

```bash
task-monitor-snapshot --json            # this repo
task-monitor-snapshot --all             # every repo radio knows about, one entry each
task-monitor-snapshot --portfolio work  # only portfolio work's repos, each one even before it has a PM
task-monitor-snapshot --portfolio work --brief  # the portfolio digest: per repo PM, counts, delivery signals, trend, handoff note
task-monitor-snapshot --local           # disk only: no forge calls, merged with the last full run
task-monitor-snapshot --local --brief   # the same board as at most 40 lines of text: what a fresh PM start prints
```

**No model writes any of it.** Every value is read from radio's state, task-work's sidecars, the tracker or the forge. A gh or local item is described by its issue or task-file title and the first paragraph of its body; a jira or notion item is `PROJ-42 · <slug>` until its PR exists, because the shell cannot read those trackers. Once a PR exists, its title and `## Summary` take over on every tracker, with a leading `PROJ-42:` dropped from the title since the label already shows it. A PR with no `## Summary` falls back to its first prose paragraph, skipping a `JIRA: <url>` or `Closes …` line.

**In flight** is every live worktree whose `.<slug>.info` sidecar exists — not every fresh heartbeat, so a resumed or roleless worker still shows, but only while git still lists the worktree; a sidecar whose worktree was removed behind `task-done`'s back is reported under `orphans` instead (#286) — with its session state, its PR and a status word (`implementing`, `pr-open`, `under-review`, `changes-requested`, `re-review`, `waiting-merge`, `merged`) derived from the latest review intent. **Next** is the PM's queue, written with [`task-monitor-queue`](#task-monitor-queue--the-pms-queue), else the tracker's backlog. **Done** is the merged PRs that delivered an item in the last 24 hours, or the last 10, whichever is more; merged PRs are fetched once and cached for good.

**Attention** fires on exactly three signals and nothing else: an unread PM inbox (`--also` aliases count toward the primary), a finished review on a still-open PR the PM has not answered, and a worker in `awaiting`. The third is claude-only: only the claude loadouts wire `radio awaiting`, and kiro-cli has no hook to wire it to (see [no awaiting state on kiro](#no-awaiting-state-on-kiro)).

`--local` exists so a front end can refresh on every filesystem event without waiting on GitHub: it shadows `gh` with a function that fails, so every forge read falls back to the cache under `$TASK_FORCE_HOME/monitor/<repo>/`. The schema (`"schema": 1`) is documented in [`docs/task-monitor-schema.md`](docs/task-monitor-schema.md), with a full example beside it.

### `task-monitor-queue` — the PM's queue

**Next** is a short ordered list the PM writes when it and the user agree on what comes next (#275). Writing it is the PM's only board cost, so each call answers with one line and the PM never reads it back:

```bash
task-monitor-queue set 267 266 180 --note 267="kiro hooks first"   # replace, in order
task-monitor-queue set PROJ-7 --title PROJ-7="Rotate the keys"     # a title the tracker cannot give
task-monitor-queue add 290                                         # append
task-monitor-queue rm 266                                          # drop
task-monitor-queue clear                                           # empty
task-monitor-queue                                                 # show it
```

A ref is whatever the tracker uses: an issue number, a Jira key, a Notion page URL, a task file name. Refs are compared by their last path segment, ignoring a URL's query string and fragment, so `267`, `#267` and `…/issues/267` are one item, and so are a Notion page URL with and without `?pvs=4`. That is what lets `task-work` drop the ref it dispatches from the queue whatever form the PM queued it in, so a dispatched item never comes back as "next" after it lands. `set` keeps the note of a ref that stays queued; `--note <ref>=` clears it. `--note` splits on the first `=`, so a ref containing `=` cannot take a note, and `--` goes before a ref that starts with `-`. The file is `$TASK_FORCE_HOME/monitor/<repo>/queue`, one ref per line with an optional tab-separated note and, after a second tab, an optional title, and `task-monitor-queue` owns that format.

`--title <ref>=<text>` is for trackers the shell cannot read (#306). task-force holds no Jira or Notion credentials, so on those boards a queued row has no title of its own. The PM knows the item's short name from the conversation where it was agreed, and gives it once. `--title` works on `set` and `add` and is repeatable, like `--note`. `set` keeps the title of a ref that stays queued, `--title <ref>=` clears it, and it splits on the first `=` the same way. The snapshot uses the PM's title only where the tracker has no real one: gh and local keep the issue's or task file's own title. With no title at all, a Notion page reads `notion:…589b5b1c` (the tail of its page id) and a Jira browse URL reads as its key. The full URL stays the item's `url`, so `o` still opens it.

### Handing the PM off — digest, note, one live PM

Once a repo has both assistants installed (see [`task-config use`](#task-config--which-loadout-is-this-repo-on-and-switching-it)), the PM role goes from claude to kiro and back (#301). The address is `pm-<reponame>` either way, so the inbox carries over. Three things carry the rest.

**The board digest.** A fresh PM register, on claude's `SessionStart` and on kiro's `agentSpawn`, prints `task-monitor-snapshot --local --brief` under the offline-backlog summary: what needs attention, then in flight (ref, title, PR, review state), the queue in order with its notes, and what merged in the last 24 hours with the first sentence of each PR summary. It is read from disk and the last full run's cache, so it never calls the forge and costs no tokens to produce, and it is capped at 40 lines, the last one saying how much was cut. Hook stdout reaches the model on both assistants, so one path serves both. Like the backlog summary, it prints only on a fresh start, never on the re-register that `/compact` or `/clear` triggers, and never for a worker. `TASK_FORCE_NO_PM_DIGEST=1` turns it off.

**The handoff note.** The digest shows the board, not the reasons behind it. When you tell the PM to hand off, it writes 5–10 lines, on decisions taken, questions waiting on you, what is parked and why, and what its successor must not redo:

```bash
task-monitor-queue handoff write <<'NOTE'    # replace the note (on stdin)
task-monitor-queue handoff show              # print it
task-monitor-queue handoff clear             # remove it
```

It lives at `$TASK_FORCE_HOME/monitor/<repo>/handoff.md`, with the time, the PM role and its agent in a frontmatter block. The next fresh PM start prints it under the digest with its age, and it stays until the next write replaces it. task-monitor shows it as the last row of the repo view, collapsed to its first line; `⏎` expands it. It costs tokens only when you ask for one.

**One live PM per repo.** `task-pm` refuses while the repo's PM session is live in another tab, meaning a session file with a heartbeat under an hour old (`radio orphans` does not list it) whose tab is not the one `task-pm` runs in (resolved from `$ZELLIJ_PANE_ID`, not from focus, #358). The refusal names the agent radio recorded for it and says to close that PM first; `--force` overrides. Otherwise a claude PM and a kiro PM would split one inbox's wakes. A session that is live in *this* tab is let through, because that is the handoff itself: kiro has no exit hook, so a kiro PM quit a moment ago still looks live. Whenever `task-pm` goes ahead over an earlier session file, stale, in this tab or forced, it retires that file first (`radio unregister --manual`), so the new PM's register counts as a fresh start and prints the backlog and the digest. The inbox and the sidecars are left alone.

**One repo per folder name.** A repo's identity is its main checkout's folder name, so two clones of one repo in different parent folders (`~/gits/work/etl`, `/srv/work/etl`) would share `pm-etl`, its inbox, queue and handoff note. `task-pm` refuses in one while the PM's session file registered from the other (its `REPO=`), naming both paths (`--force` takes the address over); `task-init`, `task-portfolio` and `task-director` warn, and the portfolio digest shows the PM's state only on the clone the session names, marking both `name clash` (#427). Rename one of the folders, or remove the stale clone.

### Two workstreams in one repo — `task-pm --stream <name>`

One PM per repo is the default, but two unrelated workstreams in the same repo need not share one PM's context (#415). `task-pm --stream <name>` starts a second PM on the repo as `pm-<reponame>-<name>`, beside the default `pm-<reponame>`; start one tab per stream. Each stream PM has its own inbox, its own Next queue and handoff note (`task-monitor-queue` files them under `monitor/<repo>/streams/<name>/` when the stream PM runs it), and one live PM per stream is enforced as above. The workers and reviewers it dispatches report to it, and `task-recreate-worker` keeps that from the worktree's sidecar. Its start digest shows only its own workers and queue and names the repo's other PMs; the tracker backlog is not split, and the digest says every PM shares it. task-monitor shows each PM as its own row under the repo, with its workers beneath it, and a portfolio digest lists each stream PM by role. A stream name is `[a-z0-9]` with no `-`, and one that would be another repo's PM address (a repo named `<reponame>-<name>`) is refused, as is the default PM of a repo `<p>-<s>` while repo `<p>` has a stream `<s>`.

The alternative is a second clone in a folder of its own (`<repo>-b`, whose PM is `pm-<repo>-b`): it works without `--stream`, but costs a full clone and a second install, and task-monitor shows the stream as a separate repo. `task-pm --help` and `docs/shell-commands.md` have the details.

### `task-portfolio` — named sets of repos

Running several unrelated projects at once, a work set and a personal one say, `task-portfolio` names each set so the board can show one at a time (#411, phase 1 of the director epic #410):

```bash
task-portfolio add work ~/gits/api ~/gits/web       # create or extend
task-portfolio add personal "~/gits/personal/*"     # a glob, resolved each time it is read
task-portfolio show work                            # entries, their repos and loadouts, missing paths
task-portfolio list
task-portfolio rm work ~/gits/web                   # an entry; with no entry, the whole portfolio
task-monitor --portfolio work                       # the overview, that portfolio only
```

A portfolio lives outside every repo, in `$TASK_FORCE_HOME/portfolios/<name>.toml`. Entries resolve to each repo's main checkout when read, so a worktree path names its repo and a glob picks up a repo cloned later; a glob skips anything that is not a repo, linked worktrees included, and `show` flags paths that are missing. A repo may be in several portfolios. Unlike `--all`, `--portfolio` lists every member, including one that has no PM yet. Details in [`docs/shell-commands.md`](docs/shell-commands.md#task-portfolio).

**The portfolio digest** (#412, phase 2 of #410). `task-monitor-snapshot --portfolio work --brief` answers "how is everything going, what is slipping?" in at most 10 lines per repo: whether its PM is live, how much is in flight and next, how many PRs merged in the last 24 hours and 7 days, its **delivery signals**, a trend line, and then its PM's handoff note in at most 6 lines. The whole digest is capped at 200 lines, so a ten-repo portfolio still fits one context. "Behind" means activity only, never a due date. A signal fires for a PR in review over 3 days, an in-flight worker idle or awaiting over 24 hours (or gone: a stale heartbeat cannot tell), a non-empty queue or backlog with no live PM, nothing merged in 7 days while work is in flight or queued, a PR merged in the last 7 days whose `Closes #N` issue is still open (gh only), and a queue item waiting over 7 days and never dispatched. A `[signals]` table in the portfolio's toml overrides any of those thresholds (`task-portfolio --help`). Each full run records the day's counts and signals in `$TASK_FORCE_HOME/portfolios/<name>/history/<date>.json`, and the trend line compares with the oldest day of the last week, for example `merged 7d: 5 → 1 · stale PRs: 0 → 3`. `--local` reads that history but never writes it. Without `--brief`, the same data is in the JSON, under each repo's `delivery` ([schema](docs/task-monitor-schema.md#delivery)).

## Running several projects: the director

One PM per repo works well, and `task-pm --also` covers two related repos. Someone running several *unrelated* projects needs a seat above them that answers "how is everything going, what is slipping, was X delivered?" without loading every project's detail into one context. That is the **director** (#413, phase 3 of #410): one agent per [portfolio](#task-portfolio--named-sets-of-repos), which reads the portfolio digest and nothing more unless you ask.

```bash
task-portfolio add work ~/gits/api ~/gits/web
task-director work            # this tab becomes director-work
```

- **It reads, it does not act.** The `/director` prompt answers from the digest, ranks priorities across the repos, and drills into one repo (`task-monitor-snapshot --repo`, `gh` reads) only when asked. It never edits a repo, dispatches a worker, starts or stops a PM, merges, or changes tracker state: when something needs doing it tells you which PM should do it, and its one channel to that PM is radio (below).
- **Its own workspace.** It runs in `$TASK_FORCE_HOME/portfolios/<portfolio>/`, not in a repo. `task-director` refreshes the prompt and the radio hooks there on every launch (claude: `.claude/commands/director.md` and `.claude/settings.json`; kiro: `.kiro/agents/director.json`), and writes a `CLAUDE.md` importing the prompt once, then leaves it to you.
- **A start like the PM's.** A fresh start prints the portfolio digest (`--local`, no forge call) and under it the previous director's handoff note. Asked to hand off, the director writes one with `task-monitor-queue handoff write --portfolio <portfolio>`.
- **`task-pm`'s conventions.** Radio role `director-<portfolio>`, the tab renamed by its own id, one live director per portfolio (`--force` to take over), `--auto-submit`, `--profile`, `--agent`.
- **On the board.** `task-monitor`'s overview lists directors above the repos, and `t` jumps to one's tab.

**Director ↔ PM radio** (#414, phase 4 of #410). A repo PM learns its directors at launch: `task-pm` looks up every portfolio holding its repo (or an `--also` repo) and exports `TASK_FORCE_DIRECTOR_ROLES`, `director-<portfolio>` space-separated, and the PM's register prints a `[director]` line naming them. In no portfolio the variable is unset and nothing about directors reaches the PM. Four intents, bodies on stdin as always:

| From     | When                           | Command                                                          |
|----------|--------------------------------|------------------------------------------------------------------|
| Director | instruction for a repo PM      | `radio send --to pm-<reponame> --intent directive`               |
| Director | question for a repo PM         | `radio send --to pm-<reponame> --intent status-request`          |
| PM       | answer to a `status-request`   | `radio send --to director-<portfolio> --intent status-report`    |
| PM       | blocked, or cross-project call | `radio send --to director --intent escalation`                   |

The PM takes a `directive` as the user's delegate speaking, and confirms anything destructive with the user as for any instruction. `--to director` fans out: one message to every director in `TASK_FORCE_DIRECTOR_ROLES`, so a repo in two portfolios escalates to both; with none set, it refuses. The director surfaces an escalation to you and does not decide it on your behalf unless you told it to. It sends a directive when you tell it to, or agree to one it proposed.

Details in [`docs/shell-commands.md`](docs/shell-commands.md#task-director).

## `task-monitor` — the board, live

`task-monitor` is the terminal front end over that JSON (Rust + ratatui, in [`monitor/`](monitor/)). Inside a repo it opens on that repo's view; outside one, or with `--all`, on the overview of every repo radio knows about. With `--portfolio <name>` the overview holds only that [portfolio](#task-portfolio--named-sets-of-repos)'s repos.

```
 task-force · PM claude · ✉ 1 unread                         12:04 · live
─────────────────────────────────────────────────────────────────────────────
 IN FLIGHT (2)
 ▸ #267   kiro upgraded agent-config breaks task-init/remove   PR #270 re-review
          Teach the hook merge and strip the new array hook shape         ▶ 14m
 …
 ↑↓ move  ⏎ expand  o open PR/issue  t jump to tab  a all repos  q quit
```

The overview lists every agent under its repo, so one screen shows who is doing what across projects and who is waiting on you:

```
 task-monitor · all repos                                            12:04 · live
─────────────────────────────────────────────────────────────────────────────────
▸● task-force           ✉ 1 unread · ❓ home-env is asking  2 in flight · zellij task-force
     PM         claude  ⏸  idle            ✉ 1 unread                        ← you
     #267       claude  ▶  re-review       kiro upgraded agent-config breaks…
       ↳ review claude  ▶  reviewing       PR #270
     #262       claude  ❓ waiting on you  Launched tabs ignore TASK_FORCE_HOME ← you
 ○ other-repo                                              idle · zellij other
     PM         kiro    ⏸  idle
 ↑↓ move  ⏎ open repo  t jump to tab  ! needs you  a back  q quit
```

Each agent line gives its agent (`claude` / `kiro`), its state icon (`▶` busy, `⏸` idle, `❓` asking, and `▶?` for a kiro agent left `busy` with no hook for 600s, whose turn likely died on an API error, #322) and its status, and a reviewer nests under the item whose PR it reviews. `← you` marks the agent behind each attention signal rather than just the repo: the PM for unread mail or a review waiting on merge, the asking worker for `awaiting`. A kiro worker never shows `❓` ([#278](#no-awaiting-state-on-kiro)). `!` keeps only the marked agents, under their repo's row. `t` on an agent line goes to that agent's tab, `⏎` opens the repo view on that agent's item, and a narrow terminal cuts the title rather than wrapping or dropping `← you`.

- **Real time without waiting on GitHub.** A change under `$TASK_FORCE_HOME/radio` (sessions, mailboxes), `$TASK_FORCE_HOME/monitor` (the PM queue that `task-monitor-queue` writes, the forge cache) or a repo's worktree base (a `.<slug>.info` sidecar appearing or going) triggers a `--local` snapshot, debounced. Forge state comes from a full snapshot every 45 seconds (`--poll SECS`, 30-600).
- **Never blank.** A snapshot that fails or times out leaves the last good one on screen; the header says `stale <age>` and the footer says why. `forge <age>` means disk state is current but PR state is from the last full run.
- **Keys.** `↑↓` move, `⏎` expand a done item to its full PR body (scrollable), or the handoff note to all of it, or enter a repo from the overview, `o` open the PR or issue, `t` jump to the item's zellij tab (the worker's; the PM's for a queued or done item; on the overview, the selected agent's, and the PM's for a repo row), `R` recreate a worker whose tab is gone, `!` on the overview show only the agents that need you, `a` toggle the overview, `q` quit.
- **`t` crosses zellij sessions.** Each overview row names its repo's zellij session. `t` goes to the recorded `TAB_ID` only while that tab still bears the item's name, the check `task-done` makes before it closes a tab (#260). For a tab in another session, it lists that session's tabs (`zellij -s <session> action list-tabs --json`), makes the same check, then runs `zellij action switch-session <session> --tab-position <n>`. That moves your client, and the monitor keeps running in its own session: come back through zellij's session manager. A failed check (the session is not running, or the id now holds another tab) switches nothing, and the status line says why (#287). `--tab-position` is used rather than `go-to-tab-by-id`, because a session with no client attached has no active tab and ignores it. `switch-session` is never pointed at a session that did not answer `list-tabs`, because it creates a session that does not exist.
- **`R` recreates a worker whose tab is gone, and only `R` does** (#291). Parked or blocked work, a restart or a killed zellij server all leave a worktree and a PR with no tab. `t` on such a worker says `tab gone · R to recreate` and stops there. `R` on a worker row runs [`task-recreate-worker`](#task-recreate-worker--get-a-worker-back-after-its-tab-died) `<slug> --session <session> --impl <loadout>` from the repo's main checkout, then goes to the new tab the way `t` does. The session is the repo's, which is its PM's (else the one the worker last ran in), not the monitor's. With no session recorded, or one that is not running, `R` refuses and says so; it never creates a session. The command keeps its own defaults (a fresh session, the recorded auto-submit setting) and its own refusals (a live tab, a fresh heartbeat), and its refusal is what the status line shows. `t` never recreates, because a fresh agent costs tokens and parked work is often parked on purpose. Reviewers are not recreated: a reviewer is single-shot.
- **No task-force logic in Rust.** Every word comes from the snapshot; status words are a lookup of its `status` field.

**Installing.** Every loadout's `install.sh` builds it (`cargo build --release --locked`, so exactly the committed `Cargo.lock`) and links `~/.local/bin/task-monitor` when `cargo` is on `PATH`. Without cargo it prints one line saying so and skips the monitor; `task-monitor-snapshot` and the rest of the bash commands install either way. A failed build warns, leaves the monitor unlinked and lets the install finish. It needs Rust 1.88 or newer ([rustup.rs](https://rustup.rs)); install Rust and re-run the installer to add the monitor later. Re-running the installer is also how to pick up a newer monitor after a `git pull`, since the link points at the built binary, not at source. There are no prebuilt binaries yet.

The binary finds `bin/task-monitor-snapshot` beside its real path in the checkout, and `$TASK_MONITOR_SNAPSHOT` overrides that. A `CARGO_TARGET_DIR` (or `build.target-dir`) outside the checkout breaks that lookup, so the installer reads the binary's path from cargo and, when it lands elsewhere, says to export `TASK_MONITOR_SNAPSHOT`. To build by hand: `cargo build --release --manifest-path monitor/Cargo.toml`, then run `monitor/target/release/task-monitor`. CI builds, tests and lints it on Linux and macOS.

---

## Per-combo setup

Pick the section that matches what you installed.

### claude-jira — Claude Code + Jira

**Need:** Claude Code with the [Atlassian Remote MCP](https://developer.atlassian.com/cloud/jira/platform/remote-mcp-server/) added (verify with `claude mcp list`).

```bash
./install.sh claude-jira
cd ~/my-project
task-init claude-jira --site https://acme.atlassian.net --key PROJ --board "My Board"
```

This writes `.claude/jira-workflow.md` and references it from `CLAUDE.md` so every session loads it. See [Re-running `task-init`](#re-running-task-init) for the `--force` / `--restore` / `--workflow` / `--commands` flags.

| Role | How to invoke |
|------|---------------|
| `/pm`      | typed in Claude Code |
| `/planner` | typed in Claude Code |
| `/worker`  | auto-launched by `task-work PROJ-123` |

#### Auto intake: `task-watch`

A labelled Jira bug can reach the PM without anyone typing (#328). Run `task-watch` in a tab of its own, from the repo. It is shell and costs no model tokens: every poll (300s by default) it searches Jira through [`acli`](docs/jira-acli-vs-mcp.md) for bugs labelled `ai-auto`, claims each one with a single label swap to `ai-auto:claimed`, and only then sends the PM `radio send --to pm --intent ticket-filed --issue PROJ-42` with the summary. The PM's intake section in `/pm` triages it: if it is actionable and small, the PM writes the spec into the ticket and runs `task-work <url> --auto`; otherwise it comments on what is missing, adds `ai-auto:needs-info`, and stops. It never dispatches on a guess.

```bash
acli jira auth login --web   # once
task-watch                   # poll until stopped
task-watch --once            # one poll
```

- **Bounded.** It claims nothing while **Watch max in flight** (2) tickets are claimed and unfinished: waiting on the PM, or worked on by a live `task-work` worktree. A claimed ticket never seen with a worktree is resolved from Jira (status done, `needs-info`, `failed`, or no longer claimed), and one still pending after **Watch pending timeout minutes** (120) counts as a failed run and goes back into the queue, so no slot is held forever.
- **Failure cap.** A ticket re-queued after a dispatched run counts as a failed run; after **Watch failure cap** (2) it is labelled `ai-auto:failed` and never claimed again.
- **Profiles** (#357). With **Worker profile for auto tickets** set, a ticket's first run goes to that profile: the `ticket-filed` body ends in `Dispatch: task-work <url> --auto --profile <name>`, which the PM runs as written. After a failed run (a pending timeout included) the retry runs on the default, logged as `watch: retry <KEY> on default profile`, and counts toward the failure cap as usual, so a model too weak for a ticket does not spend the cap on retries that cannot succeed. The merge gate is unchanged.
- **Requeue on a reply** (#338). A bounced reporter only has to answer. The watcher records when it saw the bounce, and once a comment arrives after it from anyone but the account `acli` posts as, or the description is edited, it requeues the ticket in one edit (`ai-auto` back, `ai-auto:claimed` and `ai-auto:needs-info` off) and claims it again for a fresh triage: `watch: requeued <KEY> (reporter replied)`. A ticket left on `claimed` after someone removed only `needs-info` is requeued too. A requeue is not a failed run; after **Watch bounce cap** (3) bounces the ticket stays on `needs-info`. "After the bounce" means after the PM's bounce comment (the newest by the `acli` account since the claim), or, before that comment is posted, after the poll that saw the label; a description edit counts only once the watcher has seen the bounce. A reporter on the same Jira account as `acli`, such as a solo user, cannot reply by comment, since that comment looks like the PM's: edit the description instead.
- **Loud failures.** `acli` reads exit 1 on a lapsed login, where a REST search would return 200 and nothing. Any non-zero `acli` exit stops the watcher and radios the PM `watch-stopped`: a re-login only for an auth failure (`unauthorized`, or `acli jira auth status` failing), otherwise `acli error: <first line>` (#351). Writes exit 0 when they fail, so every claim checks `successCount`, and a failed claim is never pinged.
- **Opt-in auto merge** (#329). After a clean review the PM runs `task-merge-gate <pr> <KEY>` and obeys it. For a ticket `task-watch` claimed (it carries `ai-auto:claimed`, or the watch ledger has its key) it prints `merge` only when the ticket carries the `ai-auto-merge` label, the latest review is `review-complete-clean` from its reviewer, with no re-review request after it and naming the head SHA it reviewed (`reviewed <sha>`, #348; a verdict naming none falls back to being newer than the head commit, and logs it), the PR targets the base `task-work` recorded for the worker, CI ran and passed for the PR's exact head SHA, and the diff is within **Merge max changed lines** (200) and **Merge max files** (10). Otherwise it prints `ask: <reason>`, and the PM tells you and waits; that is the default for every auto ticket. A ticket that never came through the watcher gets `manual:` and the usual flow. The gate comments its outcome on the ticket.
- **PM rotation** (#334). An autonomous PM accumulates every triage, spec and verdict; past a point a fresh one is better. The watcher rotates it, at a quiet point (PM idle, inbox empty, no review running), when its context passes **Watch rotate context tokens** (150000, read from the last assistant turn in the transcript radio records at register), it has taken **Watch rotate tickets** (6), or it is older than **Watch rotate age minutes** (480). It also rotates before filing a ticket from another group than the PM's: the parent epic (read once per ticket through `acli jira workitem view`, since search refuses `parent`), else a label matching **Watch group labels**. While any ticket handed to this PM is still in flight, whatever its group, a rotation waits, and so does a ticket from another group; only the context cap does not wait, and it ignores the old transcript until the `/clear` re-register lands. The sequence: `handoff-requested` to the PM, which writes `task-monitor-queue handoff write` and answers `handoff-done`; then `radio clear` sets a one-shot rotation marker and types `/clear` into the PM's pane, so the re-register prints the board digest and the handoff note (a marker older than **Watch rotation marker minutes**, 5, is dropped instead). No note within **Watch handoff timeout minutes** (15), no rotation: it retries at the next quiet point. claude PMs launched with `task-pm --auto-submit` only. Log: `watch: rotate pm-<repo> reason=<context|tickets|age|group>` and `watch: rotation deferred (<why>)`.
- **Settings** are bullets in `.claude/jira-workflow.md` (label, issue type, JQL, poll seconds, max in flight, failure cap, pending timeout, bounce cap, the rotation caps and group labels, and the merge label and caps). The last matching bullet wins, so an override below the managed-region end marker survives `task-init` re-runs. Its state lives in `~/.task-force/watch/<repo>/`, outside the repo, so it works on a `--local-only` install. Log lines carry a `watch:` prefix in the radio log.

### claude-notion — Claude Code + Notion

**Need:** Claude Code with the Notion MCP added:

```bash
claude mcp add --transport http notion https://mcp.notion.com/mcp
```

```bash
./install.sh claude-notion
cd ~/my-project
task-init claude-notion --tasks <id> --projects <id> --board <id>
# or run it bare and paste the IDs at the prompt (task-init claude-notion --help-ids)
```

Spawn workers with `task-work <notion-url>`. Same `/pm`, `/planner`, `/worker` roles as `claude-jira`.

### claude-gh — Claude Code + GitHub Projects

**Need:** the [`gh` CLI](https://cli.github.com) authenticated (`gh auth status`; `gh auth login` if not — needs `repo` + `project` scopes).

```bash
./install.sh claude-gh
cd ~/my-project
task-init claude-gh           # auto-detects owner/repo from your git remote
```

`task-init claude-gh` seeds a read-only `gh` allow-list into `.claude/settings.json` so the PM / planner / worker can read freely:

- `gh issue view *` / `gh issue list *` / `gh issue comment *`
- `gh project view *` / `gh project item-list *` / `gh project field-list *` / `gh project list *`
- `gh search issues *`
- `gh pr view *` / `gh pr diff *` / `gh pr list *`
- `gh label list *` / `gh repo view *` / `gh auth status`

Mutations (`gh issue edit`, `gh pr merge`, `gh project item-edit`, …) are deliberately excluded and stay confirmation-gated.

Spawn workers with `task-work <github-issue-url>`. The issue number becomes the worktree slug (`issue-42`).

**Optional add-on:** if you frequently mutate Projects v2 iteration / number fields, add the GitHub MCP:

```bash
claude mcp add --transport stdio github -- npx -y @github/github-mcp-server
```

(requires `GITHUB_PERSONAL_ACCESS_TOKEN` in your environment)

### claude-local — Claude Code + local markdown task tracking

**Need:** nothing extra — no MCP, no remote tracker. Tasks live as files committed inside the repo.

```bash
./install.sh claude-local
cd ~/my-project
task-init claude-local         # creates tasks/, .claude/local-workflow.md, and slash commands
```

`task-init` writes `.claude/local-workflow.md` and references it from `CLAUDE.md`, plus drops a `tasks/` directory. `task-board` is a single root copy installed by every loadout — on this one it renders the board, where on the tracker-backed loadouts it refuses (#215, #238).

**What "local tracking" means** — there is no Jira, Notion, or GitHub board. The markdown files in `tasks/` *are* the database, and `tasks/_board.md` is an auto-generated kanban view. Everything renders cleanly in Obsidian, so you can plan and read tasks from your editor of choice.

**Layout** under `<repo>/tasks/`:

- One `NNN-slug.md` per task (e.g. `001-add-login-flow.md`). `NNN` is the zero-padded id the PM allocates; `slug` is a kebab-case short title.
- Each file opens with YAML frontmatter (`id`, `title`, `status`, `priority`, `tags`, `created`, `branch`, `pr`) followed by `## Problem`, `## Solution`, `## Files to Create/Modify`, `## Verification`.
- `tasks/_board.md` is the **auto-generated** board — never hand-edit. It has four columns: Todo / In Progress / In Review / Done. Every open task is listed; Done shows only the 10 newest (highest id first) and then one `+ N older done tasks` line, so the board stays the same size however many tasks you finish (#294).

**Lifecycle** — `todo` → `in-progress` → `in-review` → `done`. The worker bumps `status` in the task file's frontmatter on its first commit (`in-progress`), again right after opening the PR (`in-review`), and to `done` once the PM has merged it. The board files each status under its own section; a task with a live worker stays under In Progress whatever its frontmatter says (#364). The PM is the only role that creates new task files and allocates ids.

**`task-board`** — regenerates `tasks/_board.md` from `tasks/*.md` frontmatter, overlaying live worktree state. It runs automatically after `task-work` and `task-done` (and whenever the PM mutates a task), but you can also run it manually to refresh the view:

```bash
task-board                    # uses $(git rev-parse --show-toplevel)
task-board --repo ~/other     # explicit repo
task-board --done-limit 25    # list 25 done tasks instead of 10
```

The cap on done tasks defaults to 10; `--done-limit N` or `TASK_BOARD_DONE_LIMIT=N` changes it, the flag winning over the variable, and `0` lists none but still counts them.

**The PM reads the board, not the backlog** (#294). To show the backlog, the PM runs `task-board` and reads `tasks/_board.md` — one file whose size does not grow with finished work — rather than the frontmatter of every `tasks/*.md`, which cost context in proportion to the whole backlog, done tasks included. It opens a task file only when the work is about that task. Running `task-board` first is how it knows the board is current: the render is cheap, answers in one line, and is always right, where comparing timestamps would miss a change to `state.json`'s live overlay.

**Live state** — `.git/task-force/state.json` is a gitignored, per-clone sidecar that tracks which worktrees are currently active. `task-work` writes a row; `task-done` removes it. Frontmatter is the durable, committed state; the sidecar is the live overlay. If a task appears in the sidecar, the board forces it into the In Progress column regardless of frontmatter.

Spawn workers with `task-work tasks/NNN-slug.md`. The slug (filename minus the `NNN-` prefix and `.md` suffix) becomes the worktree name — `001-add-login-flow.md` → worktree `add-login-flow` on branch `task/add-login-flow`.

| Role | How to invoke |
|------|---------------|
| `/pm`      | typed in Claude Code |
| `/planner` | typed in Claude Code |
| `/worker`  | auto-launched by `task-work tasks/NNN-slug.md` |

### kiro-notion — Kiro CLI + Notion

**Need:** Kiro CLI with Notion MCP configured.

```bash
./install.sh kiro-notion
cd ~/my-project
task-init kiro-notion --tasks <id> --projects <id> --board <id>
# or run it bare and paste the IDs at the prompt (task-init kiro-notion --help-ids)
```

Agents are bound to Kiro shortcuts:

| Agent     | Shortcut         |
|-----------|------------------|
| `pm`      | `ctrl+shift+p`   |
| `planner` | `ctrl+shift+l`   |
| `worker`  | `ctrl+shift+w`   |

### kiro-gh — Kiro CLI + GitHub Projects

**Need:** the [`gh` CLI](https://cli.github.com) authenticated (`gh auth status`; `gh auth login` if not — needs `repo` + `project` scopes). The bundled Kiro agents shell out to `gh` via `execute_bash`.

```bash
./install.sh kiro-gh
cd ~/my-project
task-init kiro-gh
```

Same Kiro shortcuts as `kiro-notion`.

**Optional add-on:** if you frequently mutate Projects v2 iteration / number fields, add the GitHub MCP to each agent's `mcpServers` block in `.kiro/agents/*.json` and set `GITHUB_PERSONAL_ACCESS_TOKEN` in your environment.

### kiro-local — Kiro CLI + local markdown task tracking

**Need:** nothing extra — no MCP, no remote tracker. Same model as `claude-local`, just driven by Kiro instead of Claude Code.

```bash
./install.sh kiro-local
cd ~/my-project
task-init kiro-local           # creates tasks/, .kiro/steering/local-workflow.md, and agents
```

Tasks live in `<repo>/tasks/*.md` with the same NNN-slug filenames, frontmatter schema (`id`, `title`, `status`, `priority`, `tags`, `created`, `branch`, `pr`), and four-section body (`## Problem`, `## Solution`, `## Files to Create/Modify`, `## Verification`) as `claude-local`. `tasks/_board.md` is auto-generated by `task-board`.

**Lifecycle** — `todo` → `in-progress` → `in-review` → `done`, with the worker mutating frontmatter on first commit, after opening the PR, and after the merge. The PM allocates ids and creates new task files. The board script triggers automatically from `task-work` / `task-done` / PM mutations, and can be run by hand:

```bash
task-board
```

**Live state** — `.git/task-force/state.json` is the gitignored, per-clone sidecar that overlays live worktree state on top of the committed frontmatter. Same model as `claude-local`.

Spawn workers with `task-work tasks/NNN-slug.md`. Same Kiro shortcuts as `kiro-notion`.

---

## PM ↔ worker messaging (radio)

Once you've installed a Claude loadout, `task-init` auto-installs **radio** — a low-latency mailbox CLI under `~/.task-force/radio/` that lets the PM agent and worker agents ping each other directly. No human courier, seconds-level wake-up when the recipient tab is idle, queue-and-defer when busy. The `kiro-*` loadouts merge the corresponding hooks into each `.kiro/agents/*.json` instead — with weaker delivery guarantees; see [kiro delivery](#kiro-delivery-pull-first-with-one-backstop).

Radio is the **canonical** coordination channel between the planner, PM, and workers — every role transition in the workflow runs through it. The PM / planner / worker prompts shell out to `radio send` at every documented handoff point.

**What each agent carries** (#399). This section is the long form. The installed workflow doc, which every role loads on every turn, keeps only the core: the intents each role sends, the `radio send` form and the stdin rule. The PM's side — reviewer dispatch, `task-pm --also`, auto-submit and the `reviewed <sha>` verdict — is in the PM prompt, under a `pm-radio-protocol` region shared by all eight PM prompts. The reviewer's contract was already in the reviewer prompt. How radio keeps, recovers and cleans up sessions (resumed sessions, the register repair, sidecars, `gc`, `$TASK_FORCE_HOME`) is in the `radio-troubleshooting` skill, under a shared `radio-internals` region.

### The handoff cycle

These are the five transitions that make up a full PR cycle. Each one is a single `radio send` call, baked into the corresponding agent's prompt:

| From    | When                            | Command                                                                |
|---------|---------------------------------|------------------------------------------------------------------------|
| Planner | spec written into the issue     | `radio send --to pm --intent spec-ready --issue <N>`                   |
| Worker  | PR opened                       | `radio send --to pm --intent review-requested --pr <N>`                |
| Worker  | new commits pushed after review | `radio send --to pm --intent re-review-requested --pr <N>`             |
| PM      | review requested changes        | `radio send --to <worker-role> --intent changes-requested --pr <N>`    |
| PM      | PR merged                       | `radio send --to <worker-role> --intent approved-and-merged --pr <N>`  |

On claude-jira, [`task-watch`](#auto-intake-task-watch) adds three more, all to the PM: `ticket-filed --issue <KEY-N>` for a labelled bug it has claimed, `watch-stopped` when an `acli` call failed and it stopped, and `handoff-requested` when it rotates the PM (#334), which the PM answers with `radio send --to watch-<reponame> --intent handoff-done` once its handoff note is written.

A repo in a [portfolio](#running-several-projects-the-director) adds four more between its PM and the director: `directive` and `status-request` down, `status-report` and `escalation` up (#414).

PR review *content* still lives in `gh pr comment` / `gh pr review` (or the equivalent on Jira / Notion / local); radio only carries the routing ping.

**Agent-authored prose goes in on stdin, never through a double-quoted shell string** (#234). Inside `"…"` the shell command-substitutes every backticked token, so a review that quotes `pwd -P` posts that command's *output* where the code should be, and a backticked identifier naming no command — `$WORKTREE_DIR`, `_helper()` — posts as **nothing at all**: the finding's subject is deleted and the sentence reads as if a word were missing, with nothing to signal that anything was removed. It is also arbitrary execution driven by prose, in a worktree, and review prose routinely quotes `rm`, `git reset` and `gh pr merge` while discussing a diff. So every prompt that authors prose — reviewer, PM, planner, worker — feeds `gh` its body with `--body-file -`, `radio send` its body on stdin, and `git commit` its message with `-F -`, all from a **quote-delimited** heredoc (`<<'BODY'` … `BODY`, never `<<BODY`):

```bash
gh pr comment 42 --body-file - <<'REVIEW'
## Spec compliance
… `backticks`, $vars, $(subshells) and don't-style apostrophes all reach GitHub verbatim …
REVIEW
```

Single-quoting `-b '…'` is not the fix — prose contains apostrophes, and the first one ends the string. The reviewer's PR comment is the failure that named this: the reviewer self-destructs by design, so its comment is the only surviving artifact and a mangled one is an unrecoverable loss of the analysis.

**A hook enforces it (#400), so the prompts say it in one line.** `radio bash-guard` runs as a `PreToolUse` hook on claude's `Bash` tool and as a `preToolUse` hook on kiro's `shell` tool. It refuses, with exit 2, a `git commit -m` / `-am` / `--message`, a `gh … --body` / `-b` / `--body=`, or a `radio send --body` whose double-quoted argument holds an unescaped backtick. Both assistants hand its stderr back to the model, and that stderr names the stdin form to use instead. These pass: a backtick-free literal like `--body "merged"`, backticks in single quotes, a heredoc body (even one that quotes the refused shape), a `"$(cat <<'EOF' … EOF)"` inside the quotes, and any command it does not guard. A payload it cannot read, or a host without `jq`, fails open. It guards only those flags: `gh … --title "…"` and `gh api -f body="…"` / `-F body="…"` go unchecked, and so does a command nested inside `$(…)` or backticks. It does not catch an unquoted `<<BODY` heredoc, which substitutes just the same, so the one line each prompt keeps is about quoting the delimiter. On kiro it was verified against kiro-cli 3.3.0, which blocks on exit 2 and sends the same `.tool_input.command` payload as claude. The guard is not role-gated, so a plain session in the repo is guarded too, and it touches no radio state.

Role names are addressable strings, not free-form: the PM is `pm-<reponame>` (per-repo since #165, so two repos' PMs never collide), and each worker is `worker-<reponame>-<slug>` (e.g. `worker-task-force-issue-42`). List live ones with `ls ~/.task-force/radio/sessions/`. Workers always send `--to pm`; radio resolves it to the right `pm-<reponame>` using the injected `$TASK_FORCE_PM_ROLE` (or the sender's own identity). One PM can oversee several repos with `task-pm --also <repo>`, which aliases `pm-<other>` into its single inbox.

All of radio's state (sessions, mailboxes, the log) lives under `$TASK_FORCE_HOME`, which defaults to `~/.task-force`. Point it at a scratch directory to probe or test without touching live roles. A new zellij tab starts from the zellij **server's** environment, not the shell that ran the launcher, so `task-work`, `task-reviewer` (claude and kiro) and `task-recreate-worker` put a set `TASK_FORCE_HOME` on the tab's command (`aw_radio_home_env_prefix` in `lib/zellij-tab.sh`). Before #262 they did not: the launcher logged to the scratch home while the agent it started registered in the real one, and a probe whose role name matched a live worker would have overwritten that worker's session file. `task-pm` execs in place and inherits the variable. When it is unset, nothing is added and the default applies.

### Command surface

| Command | What it does |
|---------|--------------|
| `radio send --to <role> --intent <kind> [--pr N] [--issue N] [--body TEXT]` | Send a message (e.g. `--to pm --intent review-requested --pr 42`); body can come from stdin |
| `radio check`                       | List unread messages addressed to this role. In a session with no `$TASK_FORCE_ROLE` (a resume — see [Roleless sessions](#roleless-sessions-a-resume-registers-nothing)) it derives the role from disk, or fails loudly; it never exits 0 in silence while mail waits (#229) |
| `radio read <id>`                   | Print one message AND mark it acknowledged (moves `inbox/` → `processed/`) |
| `radio read --peek <id>`            | Print without acknowledging — for inspection / debugging |
| `radio ack <id>`                    | Mark it acknowledged (idempotent — no-op if already processed by a prior `read`) |
| `radio register` / `radio unregister [--manual]` | Add/remove this tab's session file (`~/.task-force/radio/sessions/<role>.info`). `unregister` defaults to **not** removing anything, whatever its stdin looks like: it wipes only when a piped `SessionEnd` payload names a real-exit `reason` (`logout` / `prompt_input_exit` / `other`), and logs a skip for `clear` / `resume`, an unparseable payload, an empty one, or any payload at all on a host without `jq` (where no `reason` can be read, so none can be trusted). A terminal on stdin does **not** authorize a wipe (it did until #198) — so bare `radio unregister` typed by hand is a no-op that prints `refusing to wipe <role> … re-run with --manual` on stderr and explains itself, rather than silently tearing down the session. `--manual` (alias `--force`) is the explicit opt-in for deliberate cleanup — it bypasses the stdin inspection entirely, works from any stdin shape, and is what `task-done` passes. A wipe removes the `.info` (and any `--also` aliases pointing at it); the `.loadout` / `.agent` sidecars beside it deliberately survive — see [Session state and self-heal](#session-state-and-self-heal). `register` is gated on the resolved `--role` rather than on `$TASK_FORCE_ROLE`, so it is the way out of a roleless session (#229) — run it from the tab that role owns |
| `radio ready` / `radio busy`        | Toggle this session's `STATE` field — drives the wake-up vs. queue decision on the sender side |
| `radio stop-hook`                   | Stop-hook entrypoint: empty inbox → mark idle; unread messages → mark busy and emit Stop-hook block JSON so the agent continues and drains them. On the forced continuation it re-blocks only for ids that weren't in the block it caused |
| `radio bash-guard`                  | PreToolUse-hook entrypoint on the shell tool: exit 2 (block) when `git commit -m`, `gh --body` / `-b` or `radio send --body` gets a double-quoted argument holding a backtick, exit 0 otherwise. Reads the hook payload on stdin (#400) |
| `radio prompt-hook`                 | UserPromptSubmit-hook entrypoint: mark busy; if the inbox has unread messages, print a one-line summary that Claude Code injects into the model's context |
| `radio auto-submit on [--for D \| --until T] [--note TEXT \| --note -]` / `off` / `status` | Switch this role's wakes between auto-submitted (CR) and Enter-gated (LF) without a relaunch (#385): a PM the user leaves running while away. Rewrites `AUTO_SUBMIT` in the session file and the sidecar; `--for 8h` / `--until 07:30` (or an ISO time) sets an expiry, `--note` the away mandate that every `radio check` repeats while it is on. `status` prints the setting, its expiry and the note. See [Away mode](#away-mode--switching-a-running-pm-to-auto-submit) |
| `radio orphans`                     | List session files whose heartbeat is >1h stale |
| `radio gc [--dry-run] [--max-age-days N]` | Prune the radio home: archive a dead role's still-unread mail to `dead-letter/<role>/`, drop that role's mailbox (no session file or a >1h-stale heartbeat, + newest entry older than N days, default 14) along with its sidecars, reclaim the `.loadout` / `.agent` / `.auto-submit` / `.profile` / `.away` / `.away-note` sidecars of any role with no session file and no mailbox once they are older than N days (#375), expire old `processed/` messages, and rotate an oversized `log`. Runs automatically (quietly) on a fresh `register`, so it usually needs no manual invocation; `--dry-run` reports without touching anything |

### How wake-up works

`radio send` reads the recipient's session file. If `STATE=idle`, it resolves the recipient's tab/pane id via `zellij action list-tabs --json` / `list-panes --json --tab` and writes `radio check\n` straight into that pane with `zellij action write-chars --pane-id` — no focus switch, so the sender's tab stays put. A persisted `TAB_ID` is only meaningful within one zellij server lifetime, so before driving a wake by id, `send` **verifies the tab still at that id still bears the recipient's own tab name** (one `list-tabs` call, emoji prefix stripped from both sides). A `.info` that outlived a zellij restart carries a `TAB_ID` that now addresses an unrelated tab — the name won't match, so `send` re-resolves by tab name and repairs the file on a hit, or queues on a miss, never blindly writing into whatever tab inherited the id. `ZELLIJ_SESSION=` (the server name at register time) is a diagnostic and drives one extra guard: if it names a *different but still-live* server (`zellij list-sessions`), the real owner is unreachable from here, so `send` queues rather than misdeliver into this server's same-named look-alike tab. If `STATE=busy`, the message is queued with no wake attempt — no interrupting the recipient mid-turn. Delivery then happens at the end of the recipient's current turn: its `Stop` hook (`radio stop-hook`) sees the non-empty inbox and emits Stop-hook block JSON, which makes Claude Code continue the agent so it drains the queue immediately (`radio check`, then `radio read` each message). A `stop_hook_active` payload — this `Stop` was itself caused by the previous block — only re-blocks when the inbox has grown since: the hook records the ids each block was about in `BLOCKED_IDS=` and compares the unread set against them, so a message that lands mid-drain earns its own continuation while the same ids ignored twice still stop (#197).

**The wake goes to the agent's own pane, not the focused one (#336).** A tab can hold more than its agent: a `task-watch` pane, a `task-monitor` pane, a shell. Writing to the tab's focused pane typed `radio check` into whichever of those had focus, and the idle agent was never woken. So `register` records the pane it runs in as `PANE_ID=`, off the `$ZELLIJ_PANE_ID` zellij exports into every terminal pane and the agent's hooks inherit; the `busy` / `ready` re-seed does the same. `send` writes to that pane once `list-panes --json` confirms it still exists, is a terminal pane and sits on the role's verified `TAB_ID`; pane ids are reused after a zellij restart, and the tab check catches that. Otherwise it falls back to the focused pane, as before. The log says which: `send: woke <role> via tab_id=N pane=M (src=recorded|focused)`, and a recorded pane that failed the check leaves a `recorded PANE_ID=… falling back` line. A hand repair (`radio register --role …` with no `$TASK_FORCE_ROLE`) records its pane only when it runs beneath an agent process, so one typed in a shell pane beside the agent keeps the pane already on file instead of naming the shell. Checked on claude, whose hooks see `ZELLIJ_PANE_ID`; kiro's hooks are children of the same pane's process and inherit it the same way, and a kiro role without it falls back to the focused pane.

**The wake-up's last byte decides whether the agent acts on it.** `write-chars` types into the recipient's TUI input buffer, so terminating with LF leaves `radio check` sitting in the prompt box until a human presses Enter, while CR is the Enter. The recipient picks: a session file carrying `AUTO_SUBMIT=1` gets CR, everything else gets LF. `task-work` and `task-reviewer` export `TASK_FORCE_AUTO_SUBMIT=1` by default for their `radio register` to persist (#254) — nobody types in a worker's or a reviewer's tab, so an LF wake there is a `radio check` nobody will ever submit. `task-pm` is the other way round: off by default since #254, because the PM's box is the one the user types in and a CR wake submits whatever is half-typed there; `task-pm --auto-submit` opts in for a PM left to run unattended (#189 had it on by default). `--no-auto-submit` restores LF on any launcher — use it for a worker you mean to step into and steer by hand, since the human gate is what stops an incoming wake from submitting a half-typed prompt. The choice is read off the *recipient's* session file, after the `--also` alias hop, so aliases inherit their primary PM's setting.

**Auto-submit survives a hand repair (#246).** `register` also records the setting in a `<role>.auto-submit` sidecar beside `<role>.loadout` / `<role>.agent`, and treats the env as tri-state: `1` is on, any other non-empty value (launchers say `0`) is an explicit off, and **unset** means "restore what this role had". Every launcher states its choice, so inheritance only ever applies to a session nobody launched with an opinion — which is exactly the documented #229 repair, `radio register --role … --tab …` typed from a shell that never had the launch env. Before this, that repair brought a role back without `AUTO_SUBMIT`, silently costing a keypress per wake for the rest of its life. gc sweeps the sidecar with its siblings.

#### Away mode — switching a running PM to auto-submit

A PM's wakes wait for an Enter, and that is right while you are at the keyboard. Walk away for the night and worker reports sit unsubmitted until morning. `radio auto-submit` switches a running PM over without a relaunch (#385):

```bash
! radio auto-submit on --for 8h --note 'finish #377 and #384, review but do not merge'
! radio auto-submit status
! radio auto-submit off
```

Type it at the PM's prompt with the `!` shell escape (claude, and kiro-cli 3.x, whose bundled docs list `!command`), or tell the PM you are leaving: its prompt says to run it with your expiry and your instructions as the note, on stdin through `--note -`. It acts on the caller's own role, resolved as `check` and `send` resolve it, with #229's recovery, and refuses when there is none.

- **What it writes.** `AUTO_SUBMIT` in the session file and the `<role>.auto-submit` sidecar, so the next `radio send` types CR (or LF after an `off`). The setting itself is kept in a `<role>.away` sidecar and outranks the launch env on every re-register. An `on` survives a `/compact`, a `/clear` and a fresh PM start (a rotation, or a handoff to the other assistant), and lasts until its expiry or an `off`. An `off` survives a `/compact` too, and gives way to a fresh launch that states its own setting.
- **Expiry.** `--for 30m` / `8h` / `1h30m` / `2d`, or `--until 07:30` (the next 07:30, local) or an ISO time (`2026-11-09T07:00`, with `Z` for UTC). None given means none. Stored as `AUTO_SUBMIT_UNTIL=` (UTC). The first send, `check` or `status` after it treats the setting as off, logs `auto-submit: expired role=…` once and clears it. A plain `off` clears both.
- **The away note.** `--note <text>`, or `--note -` for stdin. While auto-submit is on, every `radio check` starts with it as `[away]` lines, and so does every register of the role. A wake types `radio check`, so each auto-submitted wake brings the mandate with it, after a `/compact`, a `/clear` or a rotation too. An Enter-gated wake does not, because the note shows only while auto-submit is on. The wake itself is still the literal `radio check`: nothing a caller wrote is ever typed into a pane. Conditions such as "until these are in review" or "no merges" are instructions to the PM, not radio logic. The PM judges them and runs `radio auto-submit off` itself.
- **On the board.** task-monitor shows `auto-submit`, with its expiry, beside the PM in both views, so a PM left on is visible (`pm.auto_submit` / `pm.auto_submit_until` in the snapshot).


**`radio send` tells you which of those happened, on stdout** (always exit 0 — queuing is legitimate; only usage errors exit 2). The sending agent reads the line and acts on it instead of assuming delivery:

| Outcome line | Meaning |
|--------------|---------|
| `delivered — woke <role> (tab_id=N)` | The recipient was idle and reachable; `radio check` was written to its pane. |
| `queued — <role> is busy; it will drain on its next Stop` | Recipient mid-turn; the stop-hook flush picks it up. (`awaiting` recipients get their own line — drain is via prompt-hook on the next prompt.) |
| `queued — <role> is idle but wake failed (<reason>); …surface on its next prompt/register` | Idle but unreachable (no zellij / no tab / not zellij-registered / stale or unreachable tab / no pane / write failed); no auto-redelivery until the recipient is next prompted or re-registers. |
| `queued — <role> …; it polls its own inbox — the message surfaces when it next runs radio check` | The recipient is a **kiro** agent. It has no Stop drain and no prompt-hook inbox summary (see [kiro delivery](#kiro-delivery-pull-first-with-one-backstop)), so every queued outcome — busy, awaiting, wake-failed — ends in this clause instead of naming a hook it doesn't have. |
| `WARNING — no session for <role>; …nobody is listening` | No session file — the role isn't running. Also `WARNING — <role> looks dead …` when a non-idle session's heartbeat is >1h stale (see `radio orphans`). |

Because `radio send` now writes to stdout, anything **capturing** its output must discard it (`radio send … >/dev/null`).

### The hooks that make it work

`task-init claude-*` writes these into your project's `.claude/settings.json` automatically:

| Hook              | Command                       | Why                                            |
|-------------------|-------------------------------|------------------------------------------------|
| `SessionStart`    | `radio register`              | Claims the role's session file — or no-ops, logging one line, when the session has no role to claim (it fires on `startup` / `resume` / `compact` / `clear`, but a *resumed* process carries no identity env: [Roleless sessions](#roleless-sessions-a-resume-registers-nothing)) — and on a *fresh* start injects a summary of any inbox that queued while the role was offline (its stdout is injected into context, like `UserPromptSubmit`; claude loadouts only). A fresh `pm-<repo>` register also adopts any orphaned literal-`pm` backlog (write-only post-#165) into its own inbox, provenance-stamped, and surfaces it in that summary — only the messages whose `from:` names **this** repo, so another repo's backlog is left for its own PM (#210) |
| `UserPromptSubmit`| `radio prompt-hook`           | Marks the session busy — and surfaces any unread inbox into the model's context (its stdout is injected, unlike Stop's) |
| `Stop`            | `radio stop-hook`             | Marks idle — or blocks the stop so the agent drains queued messages first |
| `PreToolUse` (`Bash`) | `radio bash-guard`        | Refuses a double-quoted commit message or `--body` that holds a backtick — see [above](#pm--worker-messaging-radio) (#400). The other two `PreToolUse` matchers (`AskUserQuestion`, `ExitPlanMode`) run `radio awaiting` |
| `PostToolUse`     | `radio busy`                  | State flip only — deliberately NOT `prompt-hook`; it fires after every tool call, and the inbox summary belongs at prompt time, not sprayed mid-turn |

For the kiro loadouts the equivalent wiring is merged into the `hooks` field of each `.kiro/agents/*.json` and runs off kiro-cli's triggers — but it is **not** equivalent in effect. See below.

### kiro delivery: pull-first, with one backstop

Until #218 this section described something stricter, and for the wrong reason. The
three kiro hooks were written to `<repo>/.kiro/hooks/*.json` — the **Kiro IDE**'s
agent-hooks directory, not a path `kiro-cli` reads — so *none of them had ever run*.
No kiro role registered, no state ever flipped, and every `radio send` to one
degraded to `no session … message queued`. What looked like a weak delivery
guarantee was no wiring at all.

They now live in the `hooks` field of each `.kiro/agents/*.json`, which is where
kiro-cli actually looks:

| kiro hook | Command | What happens |
|-----------|---------|--------------|
| `agentSpawn` | `radio register …` | Claims the session file — and its #168 offline-backlog summary **does** reach the model: kiro injects hook stdout. |
| `userPromptSubmit` | `radio busy` | State flip only. Not `prompt-hook` — that is a deliberate hold, not a limitation (#221). |
| `stop` | `radio ready` | State flip back to idle, once per turn. No block-and-drain: whether kiro honours Stop-hook block JSON is a separate contract from stdout injection and is untested (#221). |
| `postToolUse` | `radio heartbeat` | Refreshes `LAST_HEARTBEAT` on every tool call, leaving the state and the tab alone, and prints nothing. A turn that dies on an API error fires no `stop` (#322), so this is what tells a working `busy` from a dead one: `send` wakes a kiro `busy` no hook has touched for `TASK_FORCE_KIRO_BUSY_STALE_SECS` (600s) when its tab is open. |
| `preToolUse` (`shell`) | `radio bash-guard` | The same guard as claude's: kiro-cli 3.3.0 blocks the shell call on exit 2 and returns stderr to the model (#400). |
| — | *(no session-end trigger)* | Unchanged: nothing unregisters on tab close except `task-done`. `radio orphans` is the cleanup (#98). |
| — | *(no waiting-on-user trigger)* | No `radio awaiting`, so a kiro tab never shows `❓`. See [below](#no-awaiting-state-on-kiro) (#278). |

**kiro does inject hook stdout into the model's context.** This README asserted the
opposite for months, citing an issue that was about something else entirely. The
claim came from never observing injection — which had the same single cause as
everything above. Verified on kiro-cli 2.24.0 with a nonce control: a
`userPromptSubmit` hook echoed a random value never present in the prompt, and the
model reproduced it exactly.

So kiro has **one** of claude's three context-injecting backstops today — the
register report — and the other two are open questions rather than dead ends:

- **Kiro agents still pull.** Every prompt in `kiro-*/agents/*.json` carries a
  standing instruction to run `radio check` at the top of each turn. With no
  prompt-hook summary and no Stop drain, that poll is still what closes the gap for
  an idle role, and it is still the honest primary mechanism.
- **The zellij wake works.** It always did — the logs show `send: woke … via tab_id=N`
  for kiro roles on the rare occasions a session file existed. Registration, not the
  wake, was the defect.
- **Kiro workers auto-submit by default, so the push path can finish.** A plain
  `task-work` opts the worker into the CR (auto-submit) wake-up (#254; before that it took
  `--auto` or `--auto-submit`, #206), so a wake that lands is acted on instead of sitting
  in the prompt box for a human Enter. It does not touch kiro's permission model — that
  is still `-a/--trust-all`.

#### No awaiting state on kiro

On claude, `radio awaiting` paints the tab `❓` and trips the monitor's
`worker-awaiting` signal. Three hooks call it: `PermissionRequest`, and a
`PreToolUse` matcher on each of `AskUserQuestion` and `ExitPlanMode`. kiro-cli
offers none of the three, so the kiro loadouts don't wire `radio awaiting` at
all (#278). Checked against kiro-cli 2.32.0:

- **No trigger.** An agent config's `hooks` field accepts exactly `agentSpawn`,
  `userPromptSubmit`, `preToolUse`, `postToolUse` and `stop`. There is no
  permission or notification trigger.
- **No tool to match.** kiro has no ask-the-user tool, so a question is plain
  prose that ends the turn. Its one confirm-before-proceeding tool,
  `switch_to_execution` (the "Ready to exit [plan] agent" prompt), belongs to
  kiro's built-in `kiro_planner` agent. No task-force kiro agent lists it in
  `tools`, and inside `kiro_planner` none of radio's hooks run, so a
  `preToolUse` matcher on it would never fire for a task-force role.
- **No payload field.** A hook receives `hook_event_name`, `cwd`, `session_id`,
  `tool_name`, `tool_input`, `tool_response` and `assistant_response`. Nothing
  says a tool is waiting for approval, so `preToolUse` can't tell an approval
  prompt from a tool that is about to run.

So a kiro worker that is waiting on you shows one of the states it already has.
A question asked in prose ends the turn, so `stop` marks it `idle` (`⏸️`). A
tool-approval prompt comes mid-turn, so the tab should stay `busy` (`▶️`). That
one is unverified: whether kiro fires `stop` before an approval prompt could not
be observed, because the live probe hit the account's monthly usage limit before
the model replied. Either way, neither trips `worker-awaiting`. A worker launched
with `--trust-all` never sees an approval prompt, which leaves only the question
case.

No file is a substitute either. The `sessions/cli/` log the live kiro sessions on
this machine write holds only finished prompts, replies and tool results. kiro's
V3 engine does keep an `awaiting_approval` status on a tool call in its own
session files, but whether that is written while the prompt is still up is
unverified, and reading it would mean polling files instead of running a hook.
Re-check when kiro-cli adds a trigger.

Re-deriving what kiro can now support — prompt-hook, the Stop drain, and whether
#190's "declare kiro best-effort" decision still holds — is tracked in **#221**.
A heartbeat-driven unregister for the missing session-end trigger is #127.

> **Upgrading:** this wiring is installer-written. An existing kiro project must
> re-run `task-init kiro-<tracker>` to get it; nothing self-applies. The re-run also
> removes the inert `.kiro/hooks/radio-*.json` files, leaving any hook of your own
> in that directory alone.

### Idle workers don't auto-act

A queued message arriving at an idle worker won't kick it into motion on its own — the worker only sees the message on its **next turn** (a human keystroke or its own next prompt). When that turn comes, the `UserPromptSubmit` hook (`radio prompt-hook`) injects a summary of the pending inbox into the model's context, so the backlog surfaces even if every send-time wake attempt failed. This is deliberate for workers: radio is **notification + queue**, not auto-action. If you want fully autonomous handoffs, dispatch the worker with `task-work --auto` and bake all the instructions into the issue body — that also opts the worker into the CR (auto-submit) wake-up, so a live ping drains without a keystroke. A PM launched with `task-pm` has that opt-in on by default (#189).

On kiro the `userPromptSubmit` hook is a plain `radio busy` with no inbox summary, so the worker's *own* `radio check` at the top of its next turn is what surfaces the backlog — same "next turn" latency, one less safety net. Its `agentSpawn` register report *does* land (kiro injects hook stdout), so a backlog that accumulated while the role was offline surfaces on the next fresh start. `task-work --auto` works there too (#206), buying the auto-submit.

### Session state and self-heal

`~/.task-force/radio/sessions/<role>.info` is a **soft cache, not a lock**. Hooks wipe it more often than anyone intends — that is the whole reason `busy` / `ready` re-seed a missing one instead of failing — so the durable identity lives in two ~10-byte sidecars next to it:

| File | Holds | Why it can't live in `.info` |
|------|-------|------------------------------|
| `<role>.loadout` | `claude-gh`, `kiro-local`, … | A re-seed rebuilds the `.info` it is replacing, so it can't read the old `LOADOUT=` line — and `$TASK_FORCE_LOADOUT` isn't in a hook subshell's environment |
| `<role>.agent`   | `claude` / `kiro`            | Same story for `$TASK_FORCE_AGENT`: without the sidecar every re-seed writes `AGENT=claude`, silently mislabelling kiro workers |

**The sidecars survive `unregister`** — hook-invoked or `--manual`. They exist precisely to outlive the session file, and deleting them alongside it defeated the point: 78 of 79 observed re-seeds wrote `LOADOUT=unknown` because the sidecar was already gone by the time they ran (#188). A genuine `register` overwrites them. `task-done --remove-worktree` removes its own role's set, and `radio gc` reclaims any others of a role with no session file: with its mailbox when it reclaims one, else on their own once they are older than the cutoff. Before #375 gc swept them only with a mailbox, and `task-done` deletes the mailbox first, so nearly every retired role's sidecars stayed forever.

The Stop hook's `BLOCKED_IDS=` field is the mirror image, and lives in the `.info` **because** that file is disposable. It records the message ids a Stop-hook block was about so the next `Stop` can tell a new arrival from the same unread message (#197) — state whose only correct lifetime is this session's. A sidecar would outlive `unregister` like the two above and could suppress a legitimate block for a later, unrelated session of the same role; wiped with the `.info`, it degrades to "no recorded set", which simply falls back to the old flag-only behavior.

`TAB_ID` gets the same treatment from the other direction. A re-seed resolves it by asking zellij for the tab id behind `$ZELLIJ_TAB`; when that lookup misses (no zellij, no `jq`, a repainted tab), it falls back to the `TAB_ID=` line `task-work` / `task-reviewer` wrote into their own `<worktree-base>/.<slug>.info` at tab creation — a file radio never writes, so it stays authoritative however many times the session file is wiped. This matters because an empty `TAB_ID` is not a small degradation: `radio send` reports the recipient as "not zellij-registered" and queues **with no wake attempt**, for the rest of that role's life. A re-seed now writes an empty `TAB_ID` only when there is genuinely no binding anywhere (non-zellij / CI paths), and logs that case on its own line:

```
ensure_session: re-seeded worker-foo … tab_id=41 tab_id_src=info-file loadout=claude-gh agent=claude
ensure_session: no tab binding for worker-foo (zellij lookup miss, no TAB_ID in $INFO_FILE) — TAB_ID left empty; sends to it will queue with no wake
```

### Roleless sessions: a resume registers nothing

The role name itself gets the same from-disk recovery as `TAB_ID`, for the same
reason — and the reason is not a hook that failed to fire. `SessionStart` fires on
all four sources (`startup`, `resume`, `compact`, `clear`; verified with a canary
hook). But a resume is a **new process**, and the identity env is a command prefix
on the one `task-work` launched — `bash -ic "TASK_FORCE_ROLE=… ZELLIJ_TAB=… claude
…"` — so it lives in no shell and nothing can hand it back. `/compact` and
`/clear` keep the same process and really do re-register; a resume runs the hook
with an empty environment, and `--role $TASK_FORCE_ROLE` (unquoted, in the hook
command) collapses to nothing.

Before #229 every beat keyed off that variable then degraded **silently**: `send`
wrote `from: unknown` into the machine-wide literal-`pm` inbox that #210 makes
adoptable first-come, `check` exited 0 with no output while mail sat in the inbox,
the role was unwakeable, and `register` — the documented repair — no-opped,
because the dispatcher gated it on the very variable it exists to restore, before
ever reading `--role`. All four left no log line, so "the hook never fired" and
"the hook fired and no-opped" were indistinguishable.

Now:

| Invocation | With no `$TASK_FORCE_ROLE` |
|---|---|
| `check` / `read` / `ack` / `send` | Derive the role from disk, announce it on stderr, and **refuse loudly** if it can't be derived. In a worktree, `<worktree-base>/.<slug>.info` + the main repo name rebuild `worker-<reponame>-<slug>` (or `reviewer-<reponame>-pr<N>`, tab slug `review-pr<N>`); in a main checkout the repo name gives `pm-<reponame>`, but only if that role already has radio state on disk — otherwise a plain `claude` in the repo root would claim the PM's address. No candidate is claimed while its session file has a *fresh* heartbeat: only a process holding the role env can write one, so that means someone else is it. |
| `busy` / `ready` / `awaiting` / `stop-hook` / `prompt-hook` / `unregister` | Unchanged silent no-ops (#93). Recovery is for commands typed on purpose; these fire automatically in every plain `claude` session and must stay quiet. |
| `register --role <role> …` | Runs. This is the repair, and it is why it had to be fixed first. It reports on stderr whether the role came back **wakeable**, and warns explicitly when the tab lookup missed and left `TAB_ID` empty — a state strictly worse than no session, because senders then get a cheerful `queued` instead of `WARNING — no session`. Run it from the tab that role owns. |

Recovery deliberately stops at identity: it does not write a session file, because
a register whose tab lookup misses is the empty-`TAB_ID` trap above. That lookup is
by tab *name* within the zellij session, so it can resolve from another tab — the
role's own tab is simply the one place it is guaranteed to. `grep 'recover-role:'
~/.task-force/radio/log` shows every recovery and refusal.

That repair is for a **resumed** session, whose tab ids are still the live
server's. After a zellij **restart**, reach for [`task-recreate-worker`](#task-recreate-worker--get-a-worker-back-after-its-tab-died)
instead: the restart renumbered every tab, and the `<worktree-base>/.<slug>.info`
sidecar `task-done` closes the tab by still names the old id — which, by teardown
time, can be another worker's tab. `task-recreate-worker` strips and rewrites that
id (#218). Two backstops since #260: a hand `register` that resolves the tab live
from zellij also replaces a stale sidecar `TAB_ID`, and `task-done` closes a tab
only when the tab at that id still bears its slug (`⏸️ <slug>` / `▶️ <slug>`
included). On a mismatch it leaves the tab open and logs
`tab-close: id N is now <name>, not <slug>`; on 2026-10-18 the same mismatch
closed a freshly launched worker's tab instead.

### Cleanup

If a tab dies unexpectedly (or Claude resumes — the hook fires, but a resumed process has no role to register: [Roleless sessions](#roleless-sessions-a-resume-registers-nothing)), the session file's `LAST_HEARTBEAT` will go stale. Run `radio orphans` to list any session older than an hour. Safe to `rm ~/.task-force/radio/sessions/<role>.info` or just leave it — the next legitimate `radio register` overwrites it.

On kiro this is the *routine* cleanup step, not just the crash path: `agentStop` fires per turn, not on session close, so there is no kiro analogue of claude's `SessionEnd` → `radio unregister`. `task-done` covers the worker happy path (it unregisters before removing the worktree), but any kiro tab closed without it leaves a session file still advertising `STATE=idle` — which makes `radio send` try to wake a tab that's gone. Run `radio orphans` periodically and delete what it lists. Heartbeat-driven auto-unregister is #127.

### When radio misbehaves

Agents don't carry this section: since #398 it ships as the on-demand
`radio-troubleshooting` skill, which `task-init` installs at
`.claude/skills/radio-troubleshooting/SKILL.md` (claude) or
`.kiro/skills/radio-troubleshooting/SKILL.md` (kiro; kiro-cli's V3 engine lists
`.kiro/skills/` the same way). The workflow doc keeps one rule, under
`### Radio troubleshooting`: read `radio send`'s stdout, and anything but
`delivered` or `queued — … busy` / `awaiting` means load the skill. The skill's
description is keyed to the strings an agent actually sees
(`WARNING — no session for`, `wake failed`, `looks dead`, `no tab id captured`,
`timed out after 30s`).

Every radio defect found so far has been a **notification** failure, not a delivery
failure: a session file wiped out from under a live role, a wake-up that typed text
nobody submitted, a stop-hook that let an unread message sit. In none of them was the
message lost — the inbox had it the whole time; what broke was the signal that something
needed attention. So when radio looks broken, start at the **log**
(`~/.task-force/radio/log`), not at the mailbox.

#### Symptom → cause → check

| Symptom | Likely cause | What to check |
|---------|--------------|---------------|
| **"I pinged the worker and nothing happened."** | The send never had a live, wakeable recipient — no session file, a stale one, or an empty/unresolvable `TAB_ID`. | 1. Re-read the sender's own outcome line (see [the outcome table](#how-wake-up-works)) — only `delivered` means a keystroke landed; every other line names its own reason. 2. `ls ~/.task-force/radio/sessions/` — is the role there at all, spelled exactly? 3. `radio orphans` — a >1h-stale heartbeat means the tab is gone. 4. `grep 'to=<role>' ~/.task-force/radio/log \| tail` and read the `send:` line right after each `send id=`. 5. In the recipient's own tab, `radio check`: if the message is listed, delivery worked and the agent simply didn't act on it. |
| **"`send` says `wake failed (sender is not in a zellij session)`, from a tab that is in zellij."** | The sender's environment kept `ZELLIJ_SESSION_NAME` but lost `ZELLIJ`, as a Claude Code session restarted inside its tab can. Before #419 radio judged "inside zellij" on `$ZELLIJ` alone, so the wake was skipped and an idle recipient never woke. Since #419 a `ZELLIJ_SESSION_NAME` naming a live session counts (logged once per run as `zellij-env:`); `task-done` and `task-pm` use the same check. | `env \| grep ZELLIJ` in the sender's pane; `grep 'zellij-env:' ~/.task-force/radio/log`. On a pre-#419 binary, re-send as `ZELLIJ=0 radio send --to <role> …` — the value is never read; the first copy stays queued, so the recipient reads both. |
| **"The agent has `radio check` sitting unsubmitted in its prompt box."** | The wake was delivered but not submitted: the recipient's session file has no `AUTO_SUBMIT=1`, so the wake ended with LF instead of CR (#189). | `grep AUTO_SUBMIT ~/.task-force/radio/sessions/<role>.info` — no line means LF. Pressing Enter completes that delivery by hand. On a **PM** this is the default since #254 — the box is yours, and a submitting wake would send whatever you had half-typed; relaunch with `task-pm --auto-submit` only for a PM meant to run unattended, or switch the running one with `radio auto-submit on` (#385). A PM that auto-submitted until some hour and now waits again had an expiry: `radio auto-submit status` says `expired`. On a **worker** it is not: it was launched with `--no-auto-submit`, or registered before #254 without `--auto` / `--auto-submit`. Relaunch it with plain `task-work` (or `task-recreate-worker --auto-submit`) for good. The flag is read off the **recipient's** file, after any `--also` alias hop. A role that lost it to a hand `radio register` before #246 regains it on its next register, as long as it had been recorded once. |
| **"A role keeps disappearing from `sessions/`."** | Session flapping — something fires `SessionEnd` → `radio unregister` on intra-session events (`/clear`, `/compact`, resume, or an unexplained cascade) and the wipe takes `TAB_ID` with it. #187 / #198 made `unregister` refuse unless a wipe is explicitly authorized. | Compare the three counters below. Post-#187, `skipping` should carry the bulk of the traffic and `unregister role=` should be close to `proceeding` plus however many `--manual` calls were made. A gap has two causes, and `--manual` is the likelier: it short-circuits the block that emits *both* other lines, so it writes only `role=` — anything calling it in a loop inflates that counter alone, notably a test suite that hasn't isolated `$TASK_FORCE_HOME` and is unregistering your live role (#205). Otherwise an **old `radio` binary** is running, since every non-`--manual` call now logs one or the other; `radio` on `PATH` is a symlink into a checkout, so run `ls -l "$(command -v radio)"` and confirm that tree is current. |
| **"I ran `radio unregister` and nothing happened."** | Expected behaviour since #198, not a bug. A bare `unregister` has no `SessionEnd` payload naming a real exit, so it refuses. | It printed `refusing to wipe <role> … re-run with --manual` on stderr, and logged a `skipping` line. Pass `--manual` if you actually meant to tear the session down. |
| **"The PM merged, but the worker never cleaned up its worktree."** | The `approved-and-merged` ping arrived after that worker had exited, so it was never delivered — and the worker never heard to run `task-done`. Since #201 gc archives such mail rather than keeping a mailbox nobody will open alive forever. | `ls ~/.task-force/radio/dead-letter/<role>/` — the message is there, id and frontmatter intact. `grep 'gc: dead-lettered' ~/.task-force/radio/log` lists every message gc has archived and when. Remove the stranded worktree by hand (`task-done --remove-worktree` from inside it). See [Undelivered mail is never deleted](#undelivered-mail-is-never-deleted). |
| **"`radio check` says nothing, but mail is in the inbox"** — or a report arrives `from: unknown`. | The session has no `$TASK_FORCE_ROLE`: it never registered, which is what every resumed session looks like. Fixed in #229 — see [Roleless sessions](#roleless-sessions-a-resume-registers-nothing). | `grep 'recover-role:' ~/.task-force/radio/log` — what was recovered, and what was refused and why. `grep 'register: no-op' ~/.task-force/radio/log` — a hook that fired with an empty environment (before #229 this left no trace at all). Repair it with `radio register --role <role> --tab <tab> --repo "$(git rev-parse --show-toplevel)" --agent claude`, **from that role's own tab, in the agent's pane** (so it records the pane wakes go to, #336), and check the stderr line says wakeable rather than `EMPTY TAB_ID`. |
| **"`task-done` says `no tab id captured` and the tab stays open."** | The tab's id was never recorded at launch. Before #242 that capture failed silently; now `task-work` (and `task-reviewer` / `task-recreate-worker`) says so on stderr the moment it happens and logs why — `no-zellij-bin`, `not-in-zellij`, `no-jq`, `list-tabs-empty`, `race`, or `no-match` together with the tab names zellij reported. `task-done`'s skip line now also says which source was empty. | `grep 'tab-id:' ~/.task-force/radio/log` — one line per missed capture, with the slug and the reason. A sidecar written before the capture existed (#117) has no `TAB_ID=` at all. Close the tab by hand; an unscoped `close-tab` closes whichever tab is focused (#107). |
| **"`task-done` says `Not closing zellij tab id=N: it is now '<name>'` and leaves the tab open."** | The id in the worker's `.info` sidecar is stale: zellij restarted since it was captured, and that id now belongs to a different tab. Before #260 `task-done` closed it anyway — on 2026-10-18 that killed a freshly launched worker. A resume in place keeps the old id; `task-recreate-worker` is the command that rewrites it. | `grep 'tab-close:' ~/.task-force/radio/log` — one line per refusal, naming the tab that holds the id now. Close your own tab by hand. After a restart, recover workers with `task-recreate-worker`, or re-run `radio register --tab …` from the tab, which since #260 also rewrites a stale sidecar id. |
| **"A wake typed `radio check` into a shell, `task-watch` or `task-monitor` pane beside the agent."** | The wake went to the tab's focused pane, not the agent's. Since #336 `send` writes to the `PANE_ID` register recorded, and falls back to the focused pane only when there is none or it no longer checks out (gone, a plugin pane, on another tab). | `grep 'send: woke' ~/.task-force/radio/log` — each line ends in `(src=recorded)` or `(src=focused)`; `grep 'recorded PANE_ID' ~/.task-force/radio/log` names a recorded pane that went stale. A session registered before #336 has no `PANE_ID` until its next register: a `/clear` in the agent, or the hand `radio register` run in the agent's pane. |
| **"A launch left me on the new worker's tab instead of my own."** | zellij opens a tab asynchronously and always focuses it, so the launcher's snap-back `go-to-tab` can land before the new tab has finished opening; the new tab then takes focus anyway. More frequent on a loaded machine. Since #311 the launcher re-checks the active tab for about 1.5s and issues `go-to-tab` again until yours is active, and never fails the launch over focus. | `grep 'tab-focus:' ~/.task-force/radio/log` — `snap-back needed N go-to-tab(s)` is a race that was corrected, `snap-back failed after N go-to-tab(s)` one that was not, with `active_position=` naming the tab that kept focus, and `new tab never appeared` a launch whose tab zellij never listed within that time. Since #343 the check waits for the new tab to be listed and wants your tab active on two checks in a row: before that, a `list-tabs` answered before zellij had opened the new tab reported your tab active, the check ended, and the new tab took focus right after with nothing watching (planner launches hit it most). Since #384 it looks once more about a second after your tab settles (`AW_TAB_FOCUS_LATE`, 0 skips it), and a steal it catches carries `late_steal=1`. `list-tabs unusable after N check(s)` is a tab list that answered nothing usable: before #384 that ended the check with no log line and no warning, so a lost focus left no trace. A `zellij-timeout:` line beside it means zellij stalled (next row). Switch back by hand. `--focus` launches skip the snap-back entirely. |
| **"A hook timed out after 30s, and the radio summary was lost."** `UserPromptSubmit hook [radio prompt-hook] timed out after 30s — output discarded`, or a launch that lost focus with no `tab-focus:` line. | A zellij server that stalls, busy opening a tab or loaded with agents across sessions, held every radio call that talked to it, and Claude Code kills a hook at 30s along with its output. prompt-hook repainted the tab before printing the summary, so both went (#384). Every zellij call radio and the snap-back make is now bounded by `TASK_FORCE_ZELLIJ_TIMEOUT` seconds (default 3), and the first one that runs out makes the rest of that radio run skip zellij. The state write, the heartbeat and the summary never wait on zellij, and prompt-hook prints the summary before the repaint. What a stall costs is the tab repaint, or a wake, which queues like any failed wake. | `grep 'zellij-timeout:' ~/.task-force/radio/log` — `zellij-timeout: <action> <secs>s role=<role>`, or `caller=snap-back slug=<slug>` from a launch. Time `zellij action list-tabs --json` while it recurs. One line is a busy moment; many in a row are a zellij server worth restarting, then `task-recreate-worker`. |
| **"An agent is still running in a worktree whose tab was closed."** | Closing a tab does not reliably stop its agent: kiro's three processes have outlived a closed tab by days (#305). A tab close never reaches kiro's backend, which runs in a session of its own with no terminal: on kiro-cli 3.1.0 the V3 engine's `acp-server.js` outlived `close-tab`, a closed pane and a killed session (#388). Radio cannot see it, since the session file and the tab are gone. | Since #388 a kiro worker or reviewer runs under `bin/agent-supervise`, which stops what the agent left in the worktree once it has exited, and logs each process: `grep 'reap:' ~/.task-force/radio/log`. `reap: nothing left` is a close with nothing to stop, `reap: failed` one it could not finish, `reap: skipped` a launch outside a linked worktree. No `reap:` line for the slug means a tab launched before #388, a claude agent, or a supervisor that was itself SIGKILLed. For those: `task-recreate-worker <slug>` refuses while one is running and lists the pids; `--kill-stale` stops them and recovers. `task-done --remove-worktree` warns and lists them, leaving them running for you to judge, and logs `stray-procs:`, because its own tab closes and takes the warning with it: `grep 'stray-procs:' ~/.task-force/radio/log`. Run from the worker's own tab, the worker itself is not listed: its whole process tree goes with the tab. Run from anywhere else, the PM's tab included, a worker that is still up is listed too, and is not necessarily stray. |
| **"`task-done` says `this session is pm-…, not this worktree's worker-…`" or "`no $TASK_FORCE_ROLE in this session`".** | It was run from a tab other than the worker's (the PM's, after a `cd`), or from a resumed session with no role env (#229). Before #377 it unregistered whichever role `$TASK_FORCE_ROLE` named, so from the PM's tab it took out the PM's session and mailbox, unread mail included, and a roleless run cleaned up nobody's (#232). | Nothing to do when it goes on to say `cleaning up <role>`: it derived the worktree's role from `.<slug>.info` and left yours alone. When it refuses, it names why: the role's session names another worktree (another checkout's role of the same name), or agent processes are still running in the worktree (the role is alive, not yours to wipe; `task-done` lists them, and once they are stopped, `TASK_FORCE_ROLE=<role> radio unregister --manual`). With `TASK_FORCE_NO_PROC_SCAN=1` a heartbeat under an hour old decides instead. With no `.<slug>.info` it derives nothing, and `radio orphans` is the fallback. `grep 'task-done-role:' ~/.task-force/radio/log` |
| **"A worker's tab is gone, but its worktree is still there."** | A restart (machine, or the zellij server) took the tab, the session file and `$TASK_FORCE_ROLE` with it. The work is untouched — this is a re-binding problem, not a lost-work one. | `task-recreate-worker <slug>` opens a fresh tab on that worktree with the role env injected, so it registers and drains its inbox. It reports what it found first — unpushed commits, an existing PR, queued mail. If it says the role still looks live, read which signal fired, then `--force`. See [`task-recreate-worker`](#task-recreate-worker--get-a-worker-back-after-its-tab-died). |
| **"The worker says it's idling for a message that's in its own inbox."** | Fixed in #197. Pre-#197 the stop-hook gave up on the `stop_hook_active` flag alone, so a message that landed *during* a forced drain turn got no continuation of its own — terminal for an idle `--auto` worker nobody was going to prompt again. | `grep BLOCKED_IDS ~/.task-force/radio/sessions/<role>.info` — the ids the last block was about. In the log, `arrived during the drain turn` is a correct re-block; `no new message since the block` is the loop-breaker firing because the agent ignored the same ids twice. |
| **"A kiro worker's heartbeat froze at its register, and `send` says it `looks dead` while its tab is plainly open."** | kiro-cli's V3 engine stopped firing the agent's hooks (#370). It hot-reloads `.kiro/agents/<agent>.json` when the file changes, and a reload that finds task-init's object-shaped `hooks` drops every hook for the rest of the session, even once the universal file is back (probed on kiro-cli 3.1.0). The usual way in is a `git stash`, `checkout` or `reset` that puts the committed object-shaped copy back over the one kiro rewrote at launch: the 2026-11-06 worker that found it had run `git stash` twice, ten minutes into its first turn. | `grep -c ContextualHookInvoked ~/.kiro/logs/<start>-<pid>/kiro.log` stops growing at that reload, and the session file's `LAST_HEARTBEAT` stops with it. `send` now wakes a kiro role that looks dead while the tab at its `TAB_ID` still bears its name, and logs `but its tab is still open — kiro, waking anyway`; claude is unchanged. For good, commit the configs in universal shape: `kiro-cli agent upgrade .kiro/agents`, commit, then `git merge <base>` in each live worktree. The kiro launchers warn on V3 while a config is still object-shaped; see [kiro-cli's V3 engine and the agent configs](#kiro-clis-v3-engine-and-the-agent-configs-370). A hook that runs with no `$TASK_FORCE_ROLE` now logs `hook-noop: <entrypoint>`, at most hourly. |
| **"A kiro worker sits at `▶️` after its turn ended on an error, and every `send` to it says `queued — … is busy`."** | A kiro turn whose request fails at the API fires `userPromptSubmit` and never `stop` (#322). Probed on kiro-cli 3.1.0 with the network cut after startup: kiro retried for 1m41s, printed `A network error occurred` and went back to its prompt, with `agentSpawn` and `userPromptSubmit` fired and no `stop` two minutes on. #278's probe saw the same on a monthly usage limit. So `radio busy` ran and `radio ready` never will, and the worker never hears `changes-requested` or `approved-and-merged`. | Every kiro tool call now runs `radio heartbeat`, the `postToolUse` hook, so a turn that is really working keeps its heartbeat fresh. A kiro `busy` that no hook has touched for `TASK_FORCE_KIRO_BUSY_STALE_SECS` (default 600) is taken for a dead turn: `send` wakes it when the tab at its `TAB_ID` still bears its name, by #370's rule, and logs `no hook for <N>s) but its tab is still open — kiro, waking anyway`. The wake's `radio check` starts a new turn, whose `stop` clears the state. task-monitor shows such a role as `▶? busy?`, from the snapshot's `busy_stale`. Claude is unchanged. Re-run `task-init` to get the hook: an agent launched without it can be woken mid-turn after 600s of tool calls. |

#### Reading the log

`~/.task-force/radio/log` is the single best diagnostic and the only place several of
these states are distinguishable at all. It is append-only, one UTC-stamped line per
event, **shared by every repo and role on the machine**, and rotated by `radio gc` once
it passes ~1MB. Read timestamps, not just counts: a log spans radio versions, so a field
missing from an old line means "written by an older binary", not "unset".

```bash
L=~/.task-force/radio/log

# Delivery rate — how many sends actually woke someone vs. queued
grep -c 'send id='   "$L"      # messages sent
grep -c 'send: woke' "$L"      # …that landed as a keystroke in a live pane

# Wake failures bucketed by reason (role names stripped)
grep -oE 'is busy|is awaiting|looks dead|no session for|has no TAB_ID|tab id unresolved|no writable pane|write-chars failed' "$L" \
  | sort | uniq -c | sort -rn

# Wipes vs. refusals (#187 / #198). `role=` counts every actual wipe and is
# the ONLY line a --manual wipe writes, so role= minus proceeding is the
# --manual traffic — deliberate (task-done) or not (#205).
grep -c 'unregister role='       "$L"
grep -c 'unregister: proceeding' "$L"
grep -c 'unregister: skipping'   "$L"

# A refusal records the stdin shape it came from (#198) — `tty` was a human typing it
grep -oE 'skipping \(empty payload on [a-z-]+ stdin' "$L" | sort | uniq -c

# Re-seed losses (#188): where a rebuilt session got its tab binding.
# `none` is the bad one — that role is unwakeable until a real `register`.
grep -oE 'tab_id_src=[a-z-]+' "$L" | sort | uniq -c
grep -c 'no tab binding for' "$L"

# Which pane a wake went to (#336): `focused` means no usable PANE_ID.
grep -oE '\(src=[a-z]+\)' "$L" | sort | uniq -c
grep -c 'loadout=unknown'    "$L"   # sidecar was missing at re-seed time

# Stop-hook (#197): a re-block is now distinct from a give-up
grep 'arrived during the drain turn'  "$L"   # re-blocked — correct, new mail mid-drain
grep 'no new message since the block' "$L"   # gave up — same ids ignored twice
```

#### What `radio unregister` does, and doesn't

`unregister` is **not** a cleanup command you reach for by hand. It wipes only when a
piped `SessionEnd` payload names a real-exit `reason` (`logout` / `prompt_input_exit` /
`other`), and logs a `skipping` line for everything else: `clear` / `resume`, a payload
with no parseable `reason`, an empty payload, and any payload at all on a host without
`jq` (where no reason can be read, so none can be trusted). A terminal on stdin does not
authorize a wipe either — it only adds the stderr hint (#198).

`--manual` (alias `--force`) is the explicit opt-in. It bypasses the stdin inspection
entirely, works from any stdin shape, and is what `task-done` passes. A wipe removes the
`.info` and any `--also` aliases pointing at it; the `.loadout` / `.agent` sidecars
beside it deliberately survive, so the next `busy` / `ready` re-seed rebuilds a session
that still knows what it is (see [Session state and self-heal](#session-state-and-self-heal)).

#### Undelivered mail is never deleted

Nothing in radio deletes a message you haven't read. A message is written to
`~/.task-force/radio/mailbox/<role>/inbox/` **before** any wake is attempted, so every
outcome other than `delivered` means "on disk, waiting" — not "gone". `radio read <id>`
(or `radio ack <id>`) is the only thing that moves it to `processed/`.

`radio gc` respects that. It expires `processed/` messages past the cutoff, and it
**never touches a live role's `inbox/`** at any age — nor a dead role's, while that mail
is still inside the cutoff (the role may yet come back).

What it no longer does is protect a mailbox forever. Mail addressed to a role that has
**exited** is never delivered and never read, and before #201 the empty-inbox reclaim
gate made every such mailbox immortal — the sweep meant to clean them up was the one
thing keeping them alive (342 messages across 171 dead roles, on the machine that filed
the ticket). Once a role is dead (no session file, or a >1h-stale heartbeat) **and** its
mail has aged past the cutoff, gc moves that mail to
`~/.task-force/radio/dead-letter/<role>/` — original filename, id and frontmatter
untouched — and then reclaims the emptied mailbox.

**That is an archive, not a delete.** Nothing unread is ever `rm`'d, the dead-letter
directory has no TTL of its own, and the files stay readable as plain markdown. It is
where a merge ping that outlived its worker ends up, and it is usually the explanation
for a leaked worktree: the worker exited before `approved-and-merged` arrived, so it
never heard to run `task-done`. A fresh PM `register` reports what it finds, once:

```
[radio] 7 message(s) addressed to 3 role(s) that had already exited were never
delivered, and have been archived to /Users/you/.task-force/radio/dead-letter/
(worker-repo-a, worker-repo-b, worker-repo-c). Nothing was deleted — read them as
plain files, and re-send anything whose handoff still matters.
```

That report is routed, not global — `~/.task-force/radio` is shared by every repo on
the machine, so a single report would be consumed by whichever PM happened to boot
first. Each archived message is attributed to the PM that owns it: its `repo:` field if
it has one, otherwise the `pm-…` that sent it (the stranded mail is overwhelmingly
PM→worker, so this is the signal that usually fires), otherwise the dead role itself
when *that* was a PM. A message matching none of those lands in an unscoped report any
PM may claim — and since the role names are always listed, a PM reading someone else's
entry can tell. A PM also claims the reports of any `--also` aliases it answers for,
which never fresh-register on their own.

So there are two places to look, and which one holds the message tells you which
problem you have:

```bash
ls ~/.task-force/radio/mailbox/<role>/inbox/  # waiting — the role may still read it
ls ~/.task-force/radio/dead-letter/           # never delivered — the role is gone
grep -c 'gc: dead-lettered' ~/.task-force/radio/log
radio gc --dry-run   # what a sweep would archive and reclaim, without doing either
```

If the role comes back before the cutoff, its `SessionStart` register surfaces the whole
backlog in the summary it injects.

#### Delivery is not symmetric between claude and kiro

Every backstop in the list above — the Stop-hook drain, the prompt-hook injection, the
register backlog report — works by putting hook stdout into the model's context, which
kiro does not do. For a kiro recipient the zellij keystroke is the **only** push path,
and a missed wake to an *idle* role has only the agent's own `radio check` poll behind
it. Diagnose a kiro role by its `AGENT=` line
(`grep AGENT ~/.task-force/radio/sessions/<role>.info`) and read
[kiro delivery](#kiro-delivery-pull-first-with-one-backstop) before concluding anything
is broken — a queued message with no drain is the documented behaviour there, not a
failure. Note that a kiro role with **no session file at all** is a different thing and
*is* a bug post-#218: its `agentSpawn` hook should have registered it.

---

## The normal workflow

Here's what an end-to-end PR cycle looks like once everything is wired up. Eight beats, each handed off via radio:

**1. Spin up the PM.** In any zellij tab:

```bash
task-pm
```

Renames the tab it runs in to `pm-<reponame>` (by id, so switching tabs while it starts is safe, #358; when its own tab cannot be resolved it skips the rename and warns, never touching the focused tab), registers via the `SessionStart` hook, and starts the PM agent in-place. Radio wakes addressed to it type `radio check` and wait for your Enter, since this is the tab you type in (#254); `task-pm --auto-submit` makes them submit themselves, for a PM left to run unattended, and `radio auto-submit on|off` switches a running one ([Away mode](#away-mode--switching-a-running-pm-to-auto-submit), #385). A fresh start opens with the [board digest](#handing-the-pm-off--digest-note-one-live-pm) and the last PM's handoff note, and `task-pm` refuses while this repo's PM is live in another tab (`--force` overrides).

**2. PM grooms the backlog and dispatches a worker.** From the PM tab:

```text
/pm show me the backlog          # or: gh issue list --state open
/pm let's do issue 42
```

PM picks one and spawns a worker:

```bash
task-work issue-42 https://github.com/<owner>/<repo>/issues/42 --auto
```

This creates a worktree, opens a new zellij tab, and launches the worker agent. Focus stays on the PM's tab (`--focus` jumps to the new one), and radio wakes into the worker submit themselves, so the PM's pings reach it without anyone pressing Enter there (#254; `--no-auto-submit` if you plan to type in the worker's tab). `--auto` is the recommended permission mode — it runs the worker under auto-approve since PM-filed specs should be self-contained.

**3. Planner (optional).** If the issue needs a design pass first, the PM dispatches a planner instead (`task-work … --plan`). The planner reads the code, writes the spec into the issue body, and ends with:

```bash
radio send --to pm --intent spec-ready --issue 42
```

PM's tab gets focused; on the next turn the PM picks it up and dispatches a worker for the same issue.

**4. Worker implements.** In the worker tab the agent reads the spec, edits files, runs tests, and commits with the issue title as a prefix. The `commit-msg` hook `task-work` installed checks that message for a literal CI-skip marker first — see [CI-skip markers and the `ci-guard` hook](#ci-skip-markers-and-the-ci-guard-hook).

**5. Worker opens the PR, bumps Status, pings PM.** Once the implementation is in, the worker opens the PR:

```bash
gh pr create --base main --head task/issue-42 --fill --body-file - <<'BODY'
## Summary
Two or three plain sentences for you, not for a reviewer: what changed and why.

Closes #42

…the rest of the description…
BODY
```

The body always opens with `## Summary`, on every loadout. It is the part of a PR you read when "#42" no longer tells you what the work was, so it is written for you rather than for the reviewer, and the reviewer flags a PR without one as a nit. `Closes …` and the rest of the description follow it.

Then bumps the project Status field to `In Review` (or keeps it at `In Progress` if the project has no In Review column — the worker reads the mapping from `.claude/gh-workflow.md`), and pings the PM:

```bash
radio send --to pm --intent review-requested --pr 42
```

If PM is idle, its pane is woken with a `radio check`; if PM is mid-turn, the message queues and PM's `Stop` hook (`radio stop-hook`) forces it to drain the ping at the end of that turn.

**6. Worker idles.** The worker stops here. It does **not** run `task-done` yet — cleanup waits for PM's explicit go-ahead in step 8.

**7. PM reviews. Round-trip if needed.** From the PM tab:

```bash
gh pr view 42
gh pr diff 42
gh pr review 42 --comment --body-file - <<'REVIEW'   # or: gh pr comment 42 --body-file -
… the review, with `backticks` intact — see the stdin rule above …
REVIEW
```

If requesting changes (worker roles are `worker-<reponame>-<slug>`; see `ls ~/.task-force/radio/sessions/`):

```bash
radio send --to worker-task-force-issue-42 --intent changes-requested --pr 42
```

The worker picks up the comments, pushes fixes, and pings back:

```bash
radio send --to pm --intent re-review-requested --pr 42
```

Loop until the PR is clean.

**8. PM merges and signals cleanup.** PM squash-merges, deletes the remote branch, then radios the worker:

```bash
gh pr merge 42 --squash
git push origin --delete task/issue-42
radio send --to worker-task-force-issue-42 --intent approved-and-merged --pr 42
```

On its next turn the worker sees the ping, sets the project Status field to `Done`, and runs `task-done --remove-worktree` itself — removing the worktree and the local branch, and closing its own zellij tab. Done.

Not `gh pr merge --delete-branch` (#271): since gh 2.101 it deletes the local branch as well as the remote one, and when the worker's worktree has that branch checked out gh removes the worktree with it. The worker then drains `approved-and-merged` in a directory that no longer exists. `task-done` copes with that now — run from the vanished directory, or from the main checkout in a tab whose `$TASK_FORCE_ROLE` names the worker, it skips the diff and PR steps and still unregisters the radio session, sweeps the mailbox, removes the sidecar, prunes git's worktree registration and closes the tab (with the #260 name check) — but the remote-only delete keeps it from ever being needed.

### CI-skip markers and the `ci-guard` hook

GitHub scans the **entire** head-commit message for its CI-skip markers, not
just the subject line. An agent that merely *quotes* one while describing
another commit suppresses its own workflow run — and the failure is the worst
kind of quiet:

```
$ gh run list --branch task/kiro-radio-best-effort --json headSha,conclusion
  00b91232  success     <- final head, merged
  48b88ee9  success     <- amended, marker removed
  76861921  failure     <- pre-amend head
```

`06afcf15`, the commit carrying three literal markers, **does not appear at
all.** Not queued, not skipped-with-a-record, not cancelled. It was the PR head
for nine minutes and GitHub never created a run for it. There is no artifact in
the CI record, and absence is indistinguishable from "not looked at yet" when
you're scanning a PR. Both workers this happened to reported "CI green" in good
faith, off an empty check list.

Awareness is not the fix — the second occurrence was written by an agent that
was correctly *explaining* the first, in the commit message that suppressed its
own run. So the guard is mechanical. Every `task-work` run installs a
`commit-msg` git hook that refuses the commit:

```
$ git commit -m 'describe the [skip ci] commit'

✗ ci-guard: CI-skip marker found in the commit message (.git/COMMIT_EDITMSG)
    line 1: [skip ci]

  GitHub reads the WHOLE commit message, not just the subject line, so
  this commit would get ZERO workflow runs — no failing checks, no checks
  at all. That is invisible in 'gh pr view'.

  Writing *about* a marker? Break it, e.g.  skip-ci  (or drop the brackets).
  Genuinely want to skip CI?                git commit --no-verify
  Disable this guard entirely?              TASK_FORCE_NO_CI_GUARD=1
```

Git shares one hooks directory across a repo's worktrees, so the hook covers
every commit in the repo, not only the worktree it was installed from — which
matters, because the sync commit that triggered both occurrences was made on
`main`. A pre-existing `commit-msg` hook is never clobbered: it's preserved as
`commit-msg.local` and chained from the stub. Installation is idempotent, and
the hook no-ops if `ci-guard` isn't on `PATH`, so uninstalling task-force never
locks you out of committing.

The guard is also a command in its own right:

```bash
ci-guard check [<rev|range>]   # scan committed messages (default: HEAD)
ci-guard scan <file>|-         # scan a message file or stdin
ci-guard install-hook [<dir>]  # (re)install the hook by hand
```

**The companion habit** — the worker and reviewer prompts now both carry it —
is that verifying CI means confirming a run **exists and passed** for the exact
SHA. "Did CI pass" cannot catch a suppressed run, because there is nothing to
check:

```bash
gh run list -c "$(git rev-parse HEAD)" --limit 1 --json databaseId --jq 'length'
# 0 => no run for this commit; "green" is not a claim you can make
```

An empty check list is a red flag, not a pass.

### Optional: dispatch a reviewer worker

To shift PR review off the PM's (Opus) tab and onto a cheaper Sonnet model, dispatch a one-shot reviewer worker per PR:

```bash
task-reviewer <pr-url-or-number> [<spec-identifier>]
```

`task-reviewer` spawns a fresh zellij tab + git worktree on the PR's head ref, then runs the `/reviewer` slash command (or the kiro `reviewer` agent) inside it on Sonnet 5.5 — `ANTHROPIC_MODEL=claude-sonnet-5-5` by default on claude (pre-set the env var to override), `--model claude-sonnet-5.5` on kiro (`-m` to override). The kiro reviewer also reads `$TASK_WORK_MODEL` ahead of that default, so a worker override exported in your shell dispatches reviewers on the same model, at its price (`claude-opus-5.5` is 2.00x kiro credits, Sonnet 1.30x); unset it or pass `-m` to keep reviewers on Sonnet. Claude Code and kiro-cli spell the same model differently, hyphens versus dots. The PM's tab stays focused. Add `Bash(task-reviewer *)` to the project's `.claude/settings.json` `permissions.allow` so the PM can dispatch a reviewer without a permission prompt.

The reviewer:
1. Reads the spec (passed as the second arg — issue number / URL for `claude-gh` / `kiro-gh`; Jira key for `claude-jira`; Notion page URL for `claude-notion` / `kiro-notion`; local task slug or path for `claude-local` / `kiro-local`). On `claude-gh` / `kiro-gh` only, the wrapper also auto-detects from the PR body's first `Closes #N` / `Fixes #N` / `Resolves #N` line (case-insensitive); non-gh loadouts require the spec identifier explicitly because PR bodies don't carry their tracker's linking convention.
2. Reads the PR diff + comments.
3. Cross-checks the diff against the spec, then runs the `code-review` skill on top (claude variants — kiro stays prompt-driven). The kiro-notion reviewer reads its spec page through the Notion MCP, as its worker does; the kiro-local one reads the task file from disk.
4. Posts **one** thorough PR comment with spec-compliance findings, code-review findings, and a verdict (`clean`, `clean-with-nits`, or `changes-requested`) — via `gh pr comment --body-file -` off a quoted heredoc, so the backticked code its findings are made of survives the shell.
5. Radios PM back with `review-complete-clean` or `review-complete-with-findings`.
6. **Auto-destructs** — on every loadout, claude and kiro, the reviewer's final action is `task-done --remove-worktree`, which removes the review worktree and closes its own tab. It is single-shot and self-cleaning: the analysis is durable in the PR comment, so nothing is lost when the tab goes. Until #320 the kiro reviewer idled with its tab open instead. Posting on stdin, the radio verdict and the self-destruct are one block of prose in all eight reviewer prompts, drift-checked by `tools/check-drift.sh` (the `reviewer-contract` group), so the two assistants cannot part ways on it again.

PM still decides whether to merge or request changes — the reviewer never approves, merges, closes, or mutates Status. Re-read a review with `gh pr view <N> --comments` rather than hunting for a tab that cleaned itself up. The one case a reviewer keeps its tab is a failed radio delivery: the verdict never reached PM, and that outcome is the one thing its PR comment does not record, so it holds open to say so.

**Tight-PR norm.** The reviewer frames every finding as fix-in-this-PR rather than "defer to a follow-up", and the PM forwards all in-scope findings — blockers *and* nits — in a single `changes-requested` round. Only work genuinely out of the PR's scope gets deferred, and the PM grooms that into a ticket during the session instead of leaving it as a loose "later."

```bash
task-reviewer 42                                              # claude-gh / kiro-gh: PR by number, auto-detect issue
task-reviewer https://github.com/owner/repo/pull/42           # PR by URL
task-reviewer 42 38                                           # claude-gh / kiro-gh: PR + GitHub issue explicit
task-reviewer 42 PROJ-123                                     # claude-jira: PR + Jira key explicit (no auto-detect)
task-reviewer 42 https://notion.so/page-id                    # claude-notion / kiro-notion: PR + Notion page URL explicit
task-reviewer 42 042-add-login                                # claude-local / kiro-local: PR + local task slug explicit
task-reviewer 42 --no-auto                                    # opt out of auto-permission (interactive review)
```

`--auto` is the default — the reviewer's authority list rules out merge / push / approve / close / Status, so auto-permission is safe for the review flow, and matches the "dispatch and walk away" intent of the command. Pass `--no-auto` to drop into the interactive permission-prompt mode. Radio auto-submit is a separate setting, also on by default, and `--no-auto` no longer switches it off (#246): clicking through a reviewer's tool calls says nothing about whether PM's pings into it should need an Enter. `--no-auto-submit` is its own opt-out. Kiro reviewers default to `--trust-all-tools` for the same reason; opt out with `--no-trust-all`, which likewise leaves auto-submit on (#146). Both agents run the one canonical `bin/task-reviewer`, so a kiro reviewer resolves its spec exactly as the claude one on the same tracker does. Every loadout but the missing kiro-jira (#92) ships a reviewer; kiro-notion and kiro-local gained theirs in #320, and before that `task-reviewer` refused there (on a dual repo, `--agent claude` was the way round).

---

## `task-work` flags

Common to every combo:

- `-b, --base BRANCH` — branch the PR will target (default: branch you're on when `task-work` runs)
- `-f, --from REF` — git ref to fork the new worktree's branch from (default: current HEAD). Accepts any ref `git` accepts (branches, tags, SHAs, `origin/foo`). Use this to stack a PR on an in-flight branch (`--from task/issue-46 --base main`) or to spike off `origin/main` without checking it out first. Refused when `REF` lacks the agent's radio hooks and `HEAD` has them (#304): a branch cut before `task-config add assistant` would give the worker a worktree its agent never registers from. Merge the base into it first. A repo whose `HEAD` has no hooks either is not refused, since merging would not help; `--no-launch` is not refused, since it starts nothing.
- `--no-launch` — create the worktree and open the tab at that directory, but don't auto-start the agent (you pick the model/command yourself)
- `--no-task` — launch with no task ref on purpose. On gh, notion and jira a bare slug is refused without it, since the worker would start with no spec (#371). `--no-launch` needs no ref, since it starts nothing, and neither does claude's `--plan`, which runs the planner that writes the spec. local needs no flag: its slug is the task file. `--no-task` with a ref is refused as contradictory.
- `--impl <name>` — force a specific combo, bypassing auto-detection
- `--profile <name>` — launch the agent with an agent profile from `~/.task-force/profiles.toml` (claude only; see [Agent profiles](#agent-profiles----profile-name))

The slug argument is checked before anything is created (#371). One that holds whitespace, `://`, or a GitHub / Notion / Jira URL the tracker does not read is refused (a local task file whose name has a space is fine). That catches `"<slug> <url>"` passed as one argument, which is what an unquoted variable in a zsh `for` loop passes: before, the URL was sanitized into a 50-character slug, the sidecar got an empty ref, and the agent started with no spec. The refusal names the split, `did you mean: task-work <slug> <url>?`. A slug over 50 characters is still truncated, now with a warning.

Radio auto-submit and focus, on every combo (#246, #254):

- `--auto-submit` — radio wakes submit themselves (CR) instead of waiting in the prompt box for an Enter. **The default** since #254, `--plan` included: nobody types in a worker's tab. The flag only makes a launch line explicit.
- `--no-auto-submit` — keep the Enter gate. Use it for a worker you mean to step into and steer by hand: an incoming wake would otherwise submit whatever is half-typed in its box.
- `--focus` — switch to the new tab. By default focus stays on the tab you ran `task-work` from, so the PM can dispatch without being pulled away (#254; before that only `--auto` kept it).

`claude-*` combos also accept `-p/--plan` and `--auto`. On claude, `--auto` is `--permission-mode auto` and nothing else since #254 — auto-submit and stay-on-your-tab, which it used to imply, are now every launch's defaults. #246 had already split the halves: a worker can answer a wake hands-off without auto-accepting edits (`--auto-submit`, which also composes with `--plan`), and a worker kept off auto mode because its task is destructive — a release cut that tags and publishes — no longer loses auto-submit as a side effect. Before #246 permission policy and radio delivery were one flag, so the worker you supervised most carefully was also the one whose handoffs stalled.

`kiro-*` combos also accept `-m/--model MODEL`, `-a/--trust-all`, and `--auto`. The model defaults to `$TASK_WORK_MODEL`, else `claude-opus-5.5`, and `task-pm` and `task-recreate-worker` launch on the same default (#259). It always goes on the launch line as `--model`, because kiro-cli ranks that flag above an agent config's `model` field and both above your `chat.defaultModel` setting, so a task-force launch no longer runs on whatever `chat.defaultModel` says. `claude-opus-5.5` is an experimental preview in kiro-cli; if kiro withdraws it, set `TASK_WORK_MODEL`. On kiro, `--auto` is accepted and does nothing since #254 — the permission model is `-a/--trust-all` (#206), and the auto-submit and focus it once governed are now the defaults. Before #206 kiro had no `--auto` case at all, so the flag aborted the launch and a kiro worker could never be woken without a keypress.

A kiro worker's first turn is the task reference, passed as `kiro-cli chat`'s positional `[INPUT]`. kiro-cli runs it as soon as it starts, unless a startup prompt gets there first, and in a dispatched tab nobody answers one, so the worker shows its welcome message and sits idle as if it had never been given a ref (#157). Two such prompts are within reach. The classic UI's deprecation dialog is avoided by pinning `--tui` on the launch line when the installed kiro-cli accepts it, which also overrides a `chat.ui = legacy` setting. kiro-cli also documents a trust-all confirmation at startup for `-a/--trust-all`. That one was not observed here, and it is not ours to skip, so `task-work` and the kiro `task-reviewer`, which is trust-all by default, warn on stderr unless `chat.disableTrustAllConfirmation` is true. Set it with `kiro-cli settings chat.disableTrustAllConfirmation true`, or answer the prompt in the worker's tab.

A third prompt comes with kiro-cli's V3 engine (#257): "Your agent configs are still in the V2 format. Upgrade them to run on V3?" It was observed on kiro-cli 2.32.0 holding the first turn on the exact launch line `task-work` builds, `--tui` included, whenever the launch runs on V3: today that means `chat.agentEngine = v3`. kiro-cli's own help calls v2 "the pre-3.0 default", so V3 is expected to become the default with 3.0, and then every kiro launch is exposed. The dialog is the `chat.enableAutoAgentUpgrade` setting. When the setting is unset it prompts, `true` rewrites the configs without asking, and `false` never asks. kiro-cli has no flag or env var that sets it for one launch. So `task-work`, `task-recreate-worker` and the kiro `task-reviewer` warn on stderr when the launch would run on V3 and the setting is unset. None of them warns under `--no-launch`. Set it once with `kiro-cli settings chat.enableAutoAgentUpgrade true`. This used to say `false`, under which V3 loads the agent configs `task-init` wrote as they are: the radio hooks fired that way on 2.32.0, but on 3.1.0 V3 fires none of them, so the role never registers (#370). `true` skips the dialog by rewriting `.kiro/agents/*.json` into kiro-cli's universal format, where `hooks` is an array of `{name, trigger, action: {type, command}, timeout}` entries. The same rewrite happens when you answer "Enable auto-upgrade" in the dialog or run `kiro-cli agent upgrade` yourself. The radio hooks survive it. Since #267, `task-init` and `task-remove` handle that format too. A re-run of `task-init` recognises radio's entries by their command and adds any that are missing in the array shape, with the name `radio-<trigger>` and the 10-second timeout the upgrade itself gives an entry. `task-remove` and `task-config set` strip only those entries. Neither one converts a config from one format to the other.

A fourth comes with V3 too (#378): "Trust this workspace?", asked the first time V3 opens a folder. V3 stores trust per folder (`~/.kiro/workspace-roots/<hash>/permissions.yaml`), and every worktree `task-work` creates is a new path, so every dispatched worker stopped there. `task-work`, `task-recreate-worker` and the kiro `task-reviewer` now pass `--trust-workspace`, which skips the prompt for that launch only and saves nothing. As with `--tui`, the flag goes on only when `kiro-cli chat --help` lists it, so an older kiro-cli gets the same launch line as before. It does not depend on the engine: probed on kiro-cli 3.1.0, a `--v2` run with the flag answered exactly as one without it, and `--agent-engine v1` parses it too. Unlike the trust-all confirmation, this prompt is one task-force can skip for you. task-force created the folder from your own repo, and what the prompt guards (the folder's hooks, agents and MCP servers) is that repo's committed `.kiro/` config, radio hooks included. `task-pm` does not pass it. The PM runs in your main checkout, a folder you opened yourself, in the tab you type in, and V3 saves the answer you give there. `TASK_WORK_NO_TRUST_WORKSPACE=1` brings the prompt back on dispatched launches.

### kiro-cli's V3 engine and the agent configs (#370)

A rewrite at launch leaves the committed config in the old shape, and that is a trap. V3 hot-reloads an agent's config when the file changes. When the reload finds `hooks` in task-init's object shape, it drops every hook for the rest of the session, and putting the universal file back does not restore them. A reload of a universal file, edited or not, keeps them. That was probed on kiro-cli 3.1.0 in a scratch HOME, two turns per run. The way in is ordinary git: a `git stash`, `checkout`, `reset --hard`, branch switch or merge in the worktree briefly restores the committed object-shaped copy under the running agent. The worker that found this ran `git stash` twice, ten minutes into its first turn, and popped both. Its `busy` / `ready` hooks never fired again, its heartbeat froze at its register, and an hour later every `radio send` to it said `looks dead` while it went on working in an open tab.

Three things follow:

- **The fix is a committed universal config.** Run `kiro-cli agent upgrade .kiro/agents` in the main checkout, commit `.kiro/agents`, and `git merge <base>` in any live worktree. Then nothing is rewritten at launch, and a stash has nothing to put back. `task-init` keeps that shape on a re-run (#267). Shipping the configs that way from `task-init` is #350. Until then a fresh install writes the old shape, and `task-work`, `task-reviewer`, `task-recreate-worker` and `task-pm` warn on V3 when the agent's config is still in it. With `chat.enableAutoAgentUpgrade` false, the warning says the hooks will not fire at all.
- **`radio send` wakes a kiro role it would otherwise call dead** when the tab at its recorded `TAB_ID` is still listed under its name. The heartbeat cannot tell a stopped hook from a closed tab, but zellij can. It prints `delivered … although its heartbeat is Ns stale` and logs `but its tab is still open — kiro, waking anyway`. A tab that is gone, or a same-named tab at another id, still gets the `looks dead` warning, and a claude role is never woken this way.
- **A hook that runs with no role leaves a trace.** `busy`, `ready`, `awaiting`, `stop-hook`, `prompt-hook` and `unregister` used to exit 0 silently on an empty `$TASK_FORCE_ROLE`. Now each logs `hook-noop: <entrypoint> … cwd=<dir>`, at most once an hour per entrypoint, and still prints nothing, since hook stdout lands in the agent's context. In #370 the hooks never ran at all, so this line was not the missing evidence there. kiro's own engine log is: `grep -c ContextualHookInvoked ~/.kiro/logs/<start>-<pid>/kiro.log` counts the hook runs.

---

## Testing

Tests live in `tests/` and use [bats-core](https://github.com/bats-core/bats-core).

```bash
git submodule update --init --recursive   # first time only
./run_tests.sh                            # run everything
./run_tests.sh task_done                  # run a single suite
```

**Radio-home isolation.** The suite drives destructive radio commands —
`task-done` calls `radio unregister --manual`, which wipes a session file
unconditionally. `tests/setup_suite.bash` therefore points every run at a
throwaway `$TASK_FORCE_HOME`, so no test can reach the `~/.task-force` of
whoever ran it (#203; before the fix a full run wiped the runner's own live
session 57 times, which made an agent worker unaddressable mid-run). You get
that for free from `./run_tests.sh` *and* from a bare `bats tests/foo.bats`.
If `$TASK_FORCE_HOME` is missing or aimed back at the real home, loading
`tests/helpers/common.bash` aborts the run with an explanation rather than
writing to the live mailbox.

**PATH isolation.** The same shape, a different variable (#223). `task-work` and
`task-done` resolve `task-board` from `$PATH` in preference to this checkout's own
root copy, and `install.sh` plants `~/.local/bin/task-board` as a symlink into
whichever checkout ran the installer last — so on any machine that has ever
installed task-force, the suite was rendering its fixtures' boards with **another
clone's** code. That copy is the root `bin/task-board`, which refuses on a fixture repo
carrying no workflow doc, and a `|| true` swallowed the refusal whole: the only
symptom was a missing `tasks/_board.md` two assertions later. CI installs
nothing, so CI stayed green — the suite was red for exactly the people most
likely to run it. `tests/setup_suite.bash` now rewrites `$PATH` once per run so no
task-force command is reachable by name, mirroring each holding directory as
symlinks minus our own commands so everything *else* it provides (`jq`, `gh`, …)
still resolves. Loading `tests/helpers/common.bash` aborts the run if one is
reachable anyway. A test that wants a `task-board` on `$PATH` plants its own —
`tests/board_regen.bats` covers both resolution branches on purpose, since a
branch that only fires by accident of the developer's environment is how this
bug survived.

<details>
<summary><b>Test suites</b> (click to expand)</summary>

| Suite | Covers |
|-------|--------|
| `install.bats`                    | Root `install.sh` — direct args, fzf/gum TUI, numbered-menu fallback |
| `task_init_dispatcher.bats`       | Root `task-init` — impl dispatch, passthrough flags, TUI selector |
| `task_work_dispatcher.bats`       | Root `bin/task-work` — auto-detect impl, `--impl`/`AW_IMPL` overrides, passthrough |
| `task_work.bats`                  | Canonical `bin/task-work`'s shared body, run as `claude-gh` — slugs, worktree + `--from` / auto-refresh, `.info` + `TAB_ID`, launch quoting |
| `task_work_impls.bats`            | The per-impl table — one row per `aw_all_impls` entry: its tracker's `.info` key, its agent's launch line, both axes in `--help`, `--auto` → `TASK_FORCE_AUTO_SUBMIT=1` |
| `task_work_trackers.bats`         | `task-work`'s tracker axis — notion / jira / local ref parsing, payloads, local's `state.json` + board |
| `task_work_agents.bats`           | `task-work`'s agent axis — claude `--plan` / `--auto` / auto-submit, kiro `-m` / `-a`, shared flags identical under both |
| `task_done_dispatcher.bats`       | Root `bin/task-done` — same detection + worktree-aware fallback |
| `loadout_modules.bats`            | `lib/trackers/` + `lib/agents/` — every axis name in `aw_all_impls` has a module, no orphan modules, every hook resolves for all seven impls, and removing any module fails loudly |
| `jira_task_init.bats`             | `claude-jira/bin/task-init` — placeholder substitution, CLAUDE.md, `--force` |
| `claude_notion_task_init.bats`    | `claude-notion/bin/task-init` — template copy, CLAUDE.md, `--force` |
| `claude_gh_task_init.bats`        | `claude-gh/bin/task-init` — owner/repo/project substitution, remote auto-detect |
| `claude_local_task_init.bats`     | `claude-local/bin/task-init` — `tasks/` scaffolding, `.claude/local-workflow.md`, slash commands |
| `kiro_notion_task_init.bats`      | `kiro-notion/bin/task-init` — template copy, `--force` |
| `kiro_gh_task_init.bats`          | `kiro-gh/bin/task-init` — owner/repo/project substitution |
| `kiro_local_task_init.bats`       | `kiro-local/bin/task-init` — `tasks/` scaffolding, `.kiro/steering/local-workflow.md`, agents |
| `task_board.bats`                 | `bin/task-board` rendering — frontmatter parsing, sidecar overlay, `_board.md` regen |
| `task_board_dispatcher.bats`      | `bin/task-board` detection — local-loadout render, `--repo`-driven detection, refusal on gh/jira/notion |
| `task_config.bats`                | `bin/task-config` — `show` on all seven loadouts + the zero/ambiguous states, `set` round trips, user-content survival, `--dry-run` inertness |
| `dual_assistant.bats`             | both assistants on one tracker (#293) — `task-config add` / `use` / `sync`, detection precedence, drift, `set` / `task-remove` on a dual repo, the launchers' `--agent` |
| `task_remove.bats`                | `bin/task-remove` — zero artifacts left on all seven loadouts (asserted against `la_owned_paths`), user-content survival, `--purge`, the ci-guard hook and its `commit-msg.local` restore, the global install left alone, `--dry-run` inertness |
| `task_done.bats`                  | Canonical `bin/task-done` — cleanup, PR section, guards; pinned per loadout with `AW_IMPL` so each tracker module is proven to have actually *run* |
| `bash_guard.bats`                 | `radio bash-guard` (#400) — the shapes it blocks and passes, fail-open, install on all seven loadouts, the installed command run end to end, removal by `task-remove` |
| `radio_home_isolation.bats`       | The suite's own radio-home isolation — nothing lands under `$HOME/.task-force` |
| `path_isolation.bats`             | The suite's own `$PATH` isolation — no task-force command is reachable by name, and the board tests survive a foreign `task-board` on `$PATH` |
| `board_regen.bats`                | `lib/board-regen.sh` — both `task-board` resolution branches (`$PATH` copy, sibling copy), and a failed render warning instead of aborting |

</details>

Infrastructure:

- `tests/helpers/common.bash` — `setup_repo`, `setup_stubs`, `setup_worktree`, `teardown_all`, `assert_stub_called`
- `tests/setup_suite.bash` — runs once per bats invocation; exports the run-scoped `$TASK_FORCE_HOME`
- `tests/helpers/radio_home.bash` — `task_force_home_is_isolated`, `require_isolated_task_force_home`
- `tests/helpers/path_isolation.bash` — `sanitize_path_of_task_force`, `require_task_force_free_path`, `task_force_commands_on_path`
- `tests/helpers/stubs/` — fakes for `zellij`, `gh`, `kiro-cli`, `claude`; every call lands in `$STUB_CALLS_DIR/*.calls`
- `tests/libs/` — bats-core, bats-support, bats-assert as git submodules

---

## Contributing

### Add a new combo

1. Create `<impl-name>/` with `install.sh`, `bin/task-init`, and a `steering/*.example.md`. **No `bin/task-work` and no `bin/task-done`** — both are composed from `lib/trackers/<tracker>.sh` and `lib/agents/<agent>.sh` (#236, #237), so a combo reusing an existing tracker and an existing agent needs no new module file at all.
2. Add `<impl-name>` to the picker and `case` statement in the root `install.sh`.
3. Add `<impl-name>` to the picker and `case` statement in the root `task-init`.
4. Add `<impl-name>` to `aw_all_impls` in `lib/detect-impl.sh`, and the workflow doc filename to `aw_impl_workflow_doc`, so dispatchers can route to it. If the combo introduces a *new* tracker or agent (rather than a new pairing of existing ones), add `lib/trackers/<tracker>.sh` or `lib/agents/<agent>.sh` — `tests/loadout_modules.bats` derives from `aw_all_impls` and will fail until you do.
5. Add a row to the loadout table and a per-combo section in this README.
6. Write tests — one `.bats` file per script, and a row's expectations in `tests/task_work_impls.bats` if the combo brings a new tracker or agent (the table fails on an axis value it has no expectation for).

### Test pattern

```bash
#!/usr/bin/env bats
bats_load_library bats-support
bats_load_library bats-assert
load helpers/common

setup() { setup_repo; setup_stubs; cd "$MAIN_REPO"; }
teardown() { teardown_all; }

# Anything that shells out to radio or task-done also wants a per-test mailbox:
#   setup() { setup_repo; setup_stubs; setup_task_force_home; cd "$MAIN_REPO"; }

@test "description" {
  run "$MY_SCRIPT" arg
  assert_success
  assert_output --partial "expected text"
  assert_stub_called zellij "some-command"
}
```

Add script path variables to `tests/helpers/common.bash`. The runner picks up every `tests/*.bats` file automatically.

### Shell style

- `set -euo pipefail` in every script
- Quote every variable
- No package managers, no compiled code — pure shell
- 2-space indentation

---

## Maintaining task-force

`main` is protected via the GitHub API (not a YAML file), so the config lives off-repo. The current rules:

- Required status checks (all three must be green before merge): `ShellCheck`, `Bats tests (ubuntu-latest)`, `Loadout drift check`
- `Bats tests (macos-latest)` runs on every PR but is **not** required (#421): GitHub's macOS runner pool goes through shortages in which the job is cancelled in the queue with zero steps run. It also runs nightly on `main` (and on demand, `gh workflow run ci.yml`), and a nightly failure that ran steps opens or updates an issue labelled `ci-macos`. A macOS run that ran steps and failed still blocks a merge by convention; see the Green rule in `.claude/gh-workflow.md`.
- `strict=true` — PR branch must be up-to-date with `main`
- `enforce_admins=true` — the maintainer can't bypass either
- Force-pushes and branch deletion blocked

Re-apply (or restore after an accidental clear):

```bash
gh api -X PUT repos/martin-conur/task-force/branches/main/protection --input - <<'JSON'
{
  "required_status_checks": {
    "strict": true,
    "contexts": [
      "ShellCheck",
      "Bats tests (ubuntu-latest)",
      "Loadout drift check"
    ]
  },
  "enforce_admins": true,
  "required_pull_request_reviews": null,
  "restrictions": null
}
JSON
```

To drop only the macOS context from the existing rules (#421), leaving the rest as they are:

```bash
gh api -X DELETE repos/martin-conur/task-force/branches/main/protection/required_status_checks/contexts \
  --input - <<'JSON'
["Bats tests (macos-latest)"]
JSON
```

Inspect: `gh api repos/martin-conur/task-force/branches/main/protection | jq`.

---

## License

[MIT](LICENSE) © Martin Conur
