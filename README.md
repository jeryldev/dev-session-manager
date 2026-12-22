# Dev session manager

A lightweight zsh utility for quickly bootstrapping tmux development sessions with pre-configured windows.

## Features

- **Workspace grid**: `dev` inside a git repo opens one tab per worktree, so each branch gets its own window and its own AI popup
- **Agents per tab**: choose Claude, agy, Kimi or Codex for each tab and use `prefix + 1`–`9` inside a popup to reach another tab's agent
- **Coordinator and dashboard**: one agent per grid that briefs the others, and a live tree of every tab's agent state
- **Factory board** across open projects with task search, Git diffs, check results and agent dispatch
- **Portable task briefs** for building, coaching, teaching and reviewing, with local check history and project-specific practice
- **Quick session creation**: `dev myproject` creates a 4-window tmux session
- **Configurable windows**: editor, server, test, shell by default; set `DEV_WINDOWS` to change them
- **Session management**: list, attach, and kill sessions easily
- **Prerequisite checking**: shows checkmarks for installed dependencies
- **Built-in references**: tmux keybindings cheatsheet

## Requirements

- **zsh**: your shell (comes with macOS, install on Linux with your package manager)
- **tmux 3.3 or newer**: terminal multiplexer (the popups use `display-popup` options added in 3.3)
- **git**: for the workspace grid
- **Python 3.9+ with SQLite** for the optional `dev factory` commands

```bash
# macOS
brew install tmux

# Ubuntu/Debian
sudo apt install tmux

# Fedora
sudo dnf install tmux
```

### Optional tools (for popup features)

| Tool | Popup keybinding | Install |
|------|-----------------|---------|
| [Claude Code](https://github.com/anthropics/claude-code) | `prefix + a` (default) | `brew install claude-code` |
| Antigravity CLI (`agy`) | `prefix + a` / `prefix + A` | Antigravity CLI |
| [Kimi Code](https://www.kimi.com/code) (`kimi`) | `prefix + a` / `prefix + A` | Kimi Code CLI |
| [OpenAI Codex](https://github.com/openai/codex) (`codex`) | `prefix + a` / `prefix + A` | Codex CLI |
| [kb](https://github.com/jeryldev/kb) | `prefix + k` | `brew install jeryldev/tap/kb` |
| [lazygit](https://github.com/jesseduffield/lazygit) | `prefix + g` | `brew install lazygit` |

These are detected automatically. Run `dev help` to see which are installed.

## Installation

### Homebrew (recommended)

```bash
brew tap jeryldev/tap
brew install dev-session-manager
```

### Quick install

```bash
curl -fsSL https://raw.githubusercontent.com/jeryldev/dev-session-manager/main/install.sh | bash
source ~/.zshrc
```

### Manual install

```bash
git clone https://github.com/jeryldev/dev-session-manager.git
cd dev-session-manager
./install.sh
source ~/.zshrc
```

## Usage

`dev` works sourced from `.zshrc` (it is then a shell function) or executed as a command (the
Homebrew install, or `zsh dev.zsh ...`); both behave the same.

### Create a session

```bash
dev myproject
```

This creates a tmux session named `dev-myproject` with 4 windows and attaches to it.

### Work on several branches at once

```bash
cd ~/code/myrepo
dev                     # or: dev grid
```

Inside a git repo, `dev` on its own opens that repo's grid: a tmux session named `dev-myrepo-grid`
with one tab per git worktree, the main checkout first. Each tab starts in its worktree, and
`prefix + a` in a tab opens that tab's own AI session. Run it from any worktree of the repo and it
finds the same grid; run it in another repo and you get that repo's grid.

```bash
dev grid add fix-login  # new worktree for the branch, opened as the next tab
dev grid status         # each tab's branch and uncommitted changes
```

When you add or remove worktrees outside dev, re-entering the grid tells you; nothing changes until
you ask:

```bash
dev grid close 3        # close tab 3 and its popups; its worktree is kept
dev grid remove 3       # delete tab 3's worktree and close the tab (asks first; branch kept)
dev grid sync           # a tab for each new worktree; existing tab numbers never change
dev grid prune          # close the tabs (and popups) of worktrees that were removed
dev grid kill           # close the whole grid (asks first if an agent, or the coordinator, may be
                        # busy); each takes --dry-run
dev grid kill --fresh   # the same, and the next `dev` starts every tab's agent and the coordinator
                        # in a new conversation
```

`dev grid close` (with no tab: the one it is run in; `prefix + W` in the tab) is for a worktree you
are not using right now, and `dev grid sync` brings the tab back. An agent that is working or waiting
for an answer would stop mid-turn, so that tab needs a `y` first, or `--force` from a script. So does
one whose state dev cannot read. Closing a tab with tmux's
own `prefix + &` leaves its popups running; `dev clean` removes them.

### Run several projects from one terminal

Press **prefix + F** or run `dev board` from any directory. Each row belongs to a
workspace in an open grid on this tmux server. Press `/` to search, `!` to show issues,
and Enter to switch to the selected worktree. Press `n` and type one observable
goal. Choose `l` to work locally or `s` to send it to the displayed agent when
available. Use `N` for separate acceptance criteria, playbook, mode and risk.
Press `d` for changes, `b` for the compact brief, or `R` for recent tasks.
Press `?` for the [board controls](docs/factory.md#factory-board) and `q` to exit.

Browsing and queueing never launch models. In an Agent Grid project the existing
controller owns dispatch. Inspect detected integrations with `dev factory doctor`.
In a standalone repo, queue several goals with `dev factory queue 'Fix totals' 'Add export'`
and run `dev factory take 1` in a free worktree. Run `dev factory recent` even
after closing tmux.

### Inspect lanes and follow pull requests

In the factory board, `w` shows [local worktrees](docs/factory.md#inspect-worktrees-before-a-handoff)
even when they have no open tab. Press `f` and enter a GitHub PR number to
refresh it, or `P` to see cached PRs. The board never polls GitHub in the background.

```sh
dev factory lanes
dev factory follow 42 --refresh
dev factory retro --merges
```

[Follow a pull request](docs/factory.md#follow-a-pull-request) to reconcile
CI, ticket read-back, QA and existing review and retro receipts. Tracking is
optional. The project keeps control of merge, assignments and workspace reuse.

### Reuse a worktree for the next task

Press **prefix + F**, then **u** for a local preview. Use
`dev factory lanes` to find the branch, task and holds. In a standalone
project, [approve a dedicated linked worktree](docs/factory.md#reuse-a-dedicated-lane)
once with `dev factory reuse --enable` on GitHub or
`dev factory reuse --enable --git-only` for other Git repositories.

| From the lane | Result in the same directory |
|---|---|
| `dev factory reuse --reset` | After closeout, start the oldest queued goal on a fresh branch from the configured base. |
| `dev factory reuse --stack 2` | Start queued goal 2 from the current topic and record its parent. |
| `dev factory reuse --resume 1` | Switch back to task 1 in this stack with its history intact. |
| `dev factory reuse --park` | After closeout, wait at the verified base without taking a goal. |

Add `--dry-run` to preview any switch. None of these four commands starts a
local agent. For an automated build through review, use `--next` or
`--watch` with an automation profile. GitHub closeout requires a trusted
post-merge snapshot. Managed projects keep their existing controller and queue.

Compact builder briefs carry at most two applicable optional lessons. Reviewers
receive the task and evidence without the builder's handoff notes.

### Managed worktrees

Run `dev factory managed` in an Agent Grid clone to inspect the external
pool without contacting services or launching agents. The optional
[controller integration](docs/factory.md#automatic-agent-grid-handoffs)
uses the existing PR snapshot, Harness read-back, attested review and retro.
After one-time approval, `dev factory managed --watch` responds to new owner
receipts. The controller retains its own assignments and sessions. Numbered
slots and leased workers are excluded. Upgrading alone enables no automation.

In the Allocator One primary checkout, `dev factory managed --observe`
checks GitHub, Harness and the existing enforced RCL review once. Add
`--ledger FILE` to [inspect the last recorded closeout](docs/factory.md#observe-allocator-one)
after a lane changes tasks. No adapter or approval is needed.

### Run a local build through review

Press **prefix + F**, select a workspace and press `o` for [one-time setup](docs/factory.md#one-time-project-setup).
DSM detects project tools, test entry points and existing workflow owners locally.
Review the commands, then press `y` to save for this clone and its linked worktrees.
Press `m` first for manual checks only, `c` to add the delivery contract, or
Esc to cancel. The CLI equivalent is `dev factory onboard`. Saving never starts a job.

With an [automation profile](docs/factory.md#supervised-execution), press
`n`, enter the goal, choose `l`, then press `x` and confirm. A fresh builder
works in the selected checkout. Named checks run in order. Only a passing
result goes to a separate reviewer. Use `dev factory status` after a stop.

For concurrent work, queue one goal per line and select provisioned worktrees.
The following preview makes no agent calls. Remove `--dry-run` to start.

```sh
dev factory queue 'Fix totals' 'Add export' 'Repair handover'
dev factory run --lane ../totals --lane ../export --lane ../handover --dry-run
```

The profile limits concurrent lanes. No daemon, automatic paid retry, PR
submission or merge is involved. Agent Grid, Harness and RCL projects keep
their existing workflows.

### Carry a delivery practice to every project

Add `"contract": "standard"` to a clone's profile to opt in to a
[delivery contract](docs/factory.md#delivery-contract). Standalone build briefs
include the delivery steps, a bug-class checklist and a final report template.
Learning and project-managed workflows keep their own instructions.
Automated builds validate the report before starting a fresh review. If the
report is incomplete, run `dev factory report --check FILE` on the corrected
report, then `dev factory resume`. `dev factory status` and the
board then show changed lines since the task started and flag a lane past the
advisory size limit (600 by default). With `"account"` set in the contract,
`dev factory account` reads the signed-in GitHub login once and exits 0 only
when it matches, so a lane can run it as its own step right before each `gh`
write. Nothing is posted, merged or reviewed for you.

### Carry a task between tools

Start in the checkout where the work belongs. The [factory guide](docs/factory.md)
covers project profiles, review handoffs, practice and check history.

```bash
dev factory doctor
dev factory begin 'Keep busy tabs open' --accept 'Prune preserves an active agent' --risk medium
dev factory brief
dev factory check cleanup -- bats -f prune tests/lanes.bats
dev factory handoff 'Verify the case where the active pane is a shell split.'
dev factory retro
```

Use `--mode coach` to write the implementation yourself or `--mode teach` to request
a worked tutorial. A saved brief is ordinary Markdown, usable without tmux. In a grid,
`dev agent start 2 --factory --review` delivers a review brief for **tab 2's** task.
The command reads the selected workspace even if you run it elsewhere. Repeating
the same factory brief for the same tool skips the send. Inspect the agent before
using `--resend`. See [delivery and history](docs/factory.md#delivery-and-history).

### Agents in a grid

Each tab's `prefix + a` agent can also be driven from the command line — by you, or by another agent:

```bash
dev agent status              # every tab: branch, changes, and whether its agent is working, idle,
                              # waiting for an answer, dead, or not started, with when its conversation
                              # last changed and its title (--json for scripts)
dev agent status --lanes      # compare each workspace to its own upstream and see which tool is running
dev agent status --attention  # just the lanes that need a look
dev agent status --attention --json  # one JSON object per matching workspace
dev agent start 2             # start tab 2's agent: the same one prefix + a opens
dev agent start 2 --cmd agy   # start tab 2's agent using Antigravity CLI (other tabs stay on claude)
dev agent start 2 -- --model opus        # flags for tab 2's agent, kept for its later starts
dev agent send 2 "run the tests"         # typed, submitted, and confirmed to have arrived
dev agent send 2 --file brief.md         # long briefs go by file; one short line points at it
                              # never typed into a question the agent is asking, nor into a claude,
                              # agy, kimi or codex screen dev cannot read (--force to type anyway)
dev agent watch --notify      # one line per change (working → waiting, idle, dead, unknown), a
                              # heartbeat every 30 min, and a last line when it stops; --json too
dev agent reset 2             # tab 2's next agent starts a new conversation, without saved flags
dev agent reset coordinator   # ...or the coordinator's (prefix + S) next start
                              # (--cmd <tool> to also switch its AI tool; --force if it is running)
dev agent history 2           # every conversation tab 2 has had, newest first: when, title, last
                              # prompt, and the claude --resume that reopens it
dev agent resume 2            # tab 2 goes back to its previous conversation and keeps it
dev agent resume 2 <id>       # ...or to any id dev agent history 2 lists (--force if it is running)
dev agent switch 2 agy        # switch tab 2's AI tool (or press prefix + A in the tab)
dev agent dashboard           # the prefix + O dashboard, in this terminal
```

**Moving between agents.** Inside a tab's agent popup (or the coordinator), `prefix + 3` closes it and
opens tab 3's agent, starting it if needed — one key from agent to agent. In a tab itself the digits
select the tab, as tmux's own do.

**Closing an agent.** `prefix + d` hides the popup; the agent keeps running. `/exit` stops it; the next
`prefix + a` starts it again on the *same* conversation, because a tab's conversation id is derived
from its worktree path (Claude only; see [AI tool customization](#ai-tool-customization)).
`dev agent reset <tab>` gives the tab a new conversation; the old one stays in Claude's history, and
reset prints the `claude --resume <id>` that reopens it. `dev agent history <tab>` lists them all,
and `dev agent resume <tab> [id]` makes one of them the tab's conversation again: every later start,
a reboot and a rebuilt grid resume it, until the next reset or `dev grid kill --fresh` starts a new
one. Dev tracks conversation IDs for Claude only. An agy or Kimi tab resumes its last conversation.
Codex starts a new session after `/exit`. Use `prefix + d` to leave a Codex session running.

**Which conversation is which.** `dev agent status`, the dashboard, `dev grid kill --fresh` and
`dev agent history` show each conversation's title (one given with `/rename` first, else Claude's
own, else the first thing typed), the last thing typed in it, and when it last changed. They read
the end of the file Claude keeps the
conversation in, under `~/.claude/projects/` (or `$CLAUDE_CONFIG_DIR`). That format is Claude's, not a
published one: what dev cannot read there is left blank, never an error. Tabs using other tools leave these fields blank.

`watch` follows each tmux window when tabs move or get renumbered. It reads agent screens
without running Git status on each poll. At each heartbeat it runs `watch_cmd` (or
`DEV_WATCH_CMD`) and passes its output through so a repo can add CI or review checks.

`prefix + S` opens the grid's **coordinator**: one agent per grid, started in the repo root, whose job
is to brief and check on the tab agents with `dev agent ...` (it finds its grid through `DEV_GRID`).
`prefix + O` opens the **dashboard**: the grid drawn as a tree, with the coordinator at the root and
a branch for every tab showing its branch, uncommitted changes, and its agent's state (working, idle,
**waiting** with the question, dead, or none), refreshed every two seconds. Press a tab's number to
select it, Enter to go to it, `a` to open its agent, `s` to start one, `q`, `prefix + d` or Ctrl-C
to close. It never types into an agent.

```
 dev-myrepo-grid · 3 tabs · 2 agents running · 14:05

 ◆ coordinator · ● WORKING
 │
 ├─ 1 myrepo        main · clean
 │    ○ no agent
 ├─▶2 myrepo-feat   feat · 3 changed · +2/-1
 │    ● WAITING · ctx 42%
 │    "Allow edit to dev.zsh?"
 └─ 3 myrepo-keep   keep · clean
      ◐ IDLE
```

### Reviewing work across branches

`dev agent status --lanes` lists the tool, agent state, context usage when visible, HEAD and
upstream for each workspace. A running agent takes precedence over the tab's next launch setting.
In both the table and the dashboard, `+2/-1` means two commits ahead and one behind the
branch's configured upstream. Counts use local Git refs. The command never fetches or guesses
a base branch. A dash means the comparison is unavailable.

`--attention` includes the lane columns and keeps rows with a missing workspace, a Git error,
a dead, unreadable or waiting agent, context usage of at least 90%, or commits behind upstream.
The attention column shows the first applicable reason. With either flag, `--json` adds
`tool`, `head` (full commit ID), `upstream`, `ahead`, `behind` and `attention` to the usual
JSON lines. Unavailable values are `null`. Plain `dev agent status --json` keeps its original fields.

#### Optional LazyVim picker

With Neovim 0.10+, Snacks picker and a `dev` executable supporting `--lanes`, copy
[`contrib/dev-lanes.lua`](contrib/dev-lanes.lua) to `~/.config/nvim/after/plugin/dev-lanes.lua`.
Run `:DevLanes` from a file in an open grid, or `:DevLanes!` to filter for attention.
Choose a workspace to open its file picker. The command leaves the editor's current directory
and tmux selection alone.

To try it once from a source checkout while keeping an older `dev` on your PATH, run these
commands in Neovim from the checkout root, then open a file from a grid.

```vim
:lua vim.g.dev_lanes_cmd = { "zsh", vim.fn.fnamemodify("dev.zsh", ":p") }
:luafile contrib/dev-lanes.lua
```

### Choosing the workspaces

By default the grid has a tab for every git worktree. A grid holds 9 tabs; with more, `dev grid` on a
terminal asks which to open and saves the choice in `.dev-grid` (added to `.git/info/exclude`, so it
stays yours). You can also:

```bash
dev grid --filter io --limit 4     # matching workspaces, then the first 4
dev grid --session mygrid          # build under another session name
```

`.dev-grid` lists one workspace per line, `path` or `path<TAB>label`; relative paths are from the repo
root, and `#` lines are comments. It is only ever read, never run. To compute the list instead, set
`grid_cmd` (`DEV_GRID_CMD`) to a command that prints those lines; if it fails, `dev grid` stops rather
than falling back to git.

`dev grid remove` (or `prefix + X` in the tab itself) shows what it will delete and waits for a `y`.
It never removes the main checkout, refuses a worktree with uncommitted changes unless you pass
`--force`, and keeps the branch, so your commits stay. To remove through your own tool, one that also
drops a database for example, set `worktree_remove_cmd`; `{path}`, `{branch}` and `{force}` are filled in.
Scripts and agents must pass `--yes`. If a custom command reports success but leaves the
directory in place, the tab stays open.

`grid remove` and `grid prune` keep tabs whose agents are working, waiting for an answer, or
showing an unrecognized screen. Finish the turn first. Use `--force` only if interrupting the
agent is intentional. For `remove`, that flag also permits discarding uncommitted changes.
`--yes` alone skips the prompt. When the directory is already missing, removing its tab
leaves Git's worktree registrations alone.

`prefix + N` does the same as `dev grid add`, asking for the branch in a small popup. A grid holds up to
9 tabs, so `prefix + 1`-`9` always reaches them.

To create workspaces with your own tool instead of `git worktree add` — one that also sets up a
database or ports, for example — export a command; `{branch}` is replaced (quoted) with the branch name,
and the command's last line of output must be the new worktree's path:

```bash
export DEV_WORKTREE_CREATE_CMD='p="../$(basename "$PWD")-$(printf %s {branch} | tr / -)"; { git worktree add -q "$p" {branch} 2>/dev/null || git worktree add -q -b {branch} "$p"; } >&2 && ./scripts/setup-worktree "$p" >&2 && echo "$p"'
```

The first `git worktree add` checks out a branch that already exists, locally or only on a remote (then
tracking it); the second makes a new one. A command with only `-b` would cut a colleague's pushed
branch afresh from your HEAD, which is what dev itself avoids.

The command runs in the repo root; send everything but the path to stderr.

If that command fails, no tab is added and dev does not fall back to `git worktree add`.

### List sessions

```bash
dev ls
```

### Attach to an existing session

```bash
dev attach myproject
```

`dev attach dev-myproject` works too. Inside tmux, `dev attach` (and `dev <name>`) switches the current
client instead of nesting. A session named like a command (see `dev help` for the reserved names) is
still reachable with `dev attach`.

### Kill a session

```bash
dev kill myproject
```

`dev ls --all` also lists the popup sessions under each session, and `dev clean` removes popups whose
session is gone (a tmux window closed by hand, for example, leaves its running popups behind).

### Show help with prerequisite status

```bash
dev help
```

Output shows checkmarks for installed prerequisites:

```
╔════════════════════════════════════════════════════════╗
║                  Dev session manager                   ║
╚════════════════════════════════════════════════════════╝

Prerequisites:
  ✓ zsh (5.9)
  ✓ tmux (3.7c)

Commands:
  dev <name>          Create or attach to a dev session
  ...
```

### Show tmux reference

```bash
dev tmux
```

### Show version

```bash
dev version
```

## Session layout

When you create a session with `dev <name>`, it creates 4 windows:

| Window | Name   | Purpose                   |
|--------|--------|---------------------------|
| 1      | editor | Code editor (starts here) |
| 2      | server | Dev server                |
| 3      | test   | Running tests             |
| 4      | shell  | Anything else             |

All windows start in your `$DEV_HOME_DIR` (defaults to `~/code`). To use your own list, set
`DEV_WINDOWS` to comma-separated names (letters, numbers, `-` and `_`; at most 9):

```bash
export DEV_WINDOWS=code,logs,shell
```

Versions before 2.4 created 7 windows (frontend, backend, database, testing, editor, scratch, extra);
`export DEV_WINDOWS=frontend,backend,database,testing,editor,scratch,extra` brings that back, opening
on frontend.

## Popup windows

Persistent popup windows for AI coding, kanban boards, git management, and a scratch terminal. Each tmux window gets its own popup session, so you can have separate contexts per window.

### Keybindings

| Keybinding | Popup | Tool |
|------------|-------|------|
| `prefix + a` | AI coding assistant | claude (configurable per tab or globally) |
| `prefix + A` | Switch this tab's AI tool | `claude` → `agy` → `kimi` → `codex` → `claude`, or type a custom command name |
| `prefix + k` | Kanban board | kb |
| `prefix + g` | Git UI | lazygit |
| `prefix + j` | Terminal | `$SHELL` (zsh fallback) |
| `prefix + N` | New branch tab in the grid | `dev grid add` (skipped if you bound `N` yourself) |
| `prefix + X` | Remove this tab's worktree | asks first; never the main checkout |
| `prefix + W` | Close this tab and its popups | keeps the worktree; asks first if its agent may be busy |
| `prefix + S` | The grid's coordinator agent | one per grid |
| `prefix + O` | Dashboard: the grid as a tree of its agents | 1-9 select, Enter go, a open agent, s start, t switch tool, q close |
| `prefix + F` | Factory board | Search all open grids, inspect changes, run checks and dispatch tasks |
| `prefix + 1-9` | Tab N; inside an agent popup or the coordinator, tab N's agent | one key from agent to agent; a digit you bound yourself is left alone |

The dashboard and factory board use 95% of the terminal. Agent popups use 90%.

Every key is configurable (`dev config set key_agent V`; also `key_agent_switch`, `key_term`, `key_git`, `key_kb`,
`key_new`, `key_coordinator`, `key_overview`, `key_factory`, `key_remove`, `key_close`). dev never takes a key you bound yourself: it leaves your binding alone, says which of its
keys it skipped, and `dev help` marks them `not bound`.

Two of tmux's own defaults are replaced, since they are not yours: `prefix + 1`-`9` (dev's digits
still select the tab), and tmux 3.8's `prefix + g`, its floating-pane move menu, which arrived after
dev's git popup had `g`. To keep that menu, `dev config set key_git <another key>`, then
`tmux bind-key g switch-client -T move` (or restart tmux) to bring it back.

### Setup

No extra configuration needed. Keybindings are set up automatically when `dev.zsh` is sourced inside a tmux session. Optional tools (kb, lazygit) are only bound if installed.

If you previously added the AI popup keybinding to your `.tmux.conf` (v2.0), you can safely remove it. The keybinding is now managed by `dev.zsh`.

Use `dev reload` to refresh keybindings after installing a new tool.

### Usage

- **Open**: `prefix + a/k/g/j` opens the popup
- **Close**: `prefix + d` (detach) closes the popup, session stays alive. It closes every dev popup,
  the dashboard and the `prefix + N`/`X` prompts included; those three also close with Ctrl-C (in
  the other popups Ctrl-C belongs to the program, e.g. it interrupts Claude)
- **Reopen**: same keybinding resumes exactly where you left off
- **One at a time**: a dev popup key pressed inside a dev popup closes it and opens the new one in
  its place, for the same tab: `prefix + O` in an agent shows the dashboard, `prefix + a` in the
  dashboard shows the agent. A popup never opens inside another, so one `prefix + d` always gets
  you out. The key of the popup you are in says "Already in this popup"
- **One pane**: a dev popup holds its tool and nothing else; a split or a new window made inside
  one is undone at once
- **Which board kb opens**: popups start in the window's folder (a grid tab's worktree), so kb
  opens the board named after that folder or its git repository, worktrees included (kb 0.4+)

### Session identity

In a grid, each tab's popups belong to its worktree: renaming the tab, `cd`-ing elsewhere, or pressing
the key inside another popup all reach the same popup, and the AI popup resumes the same Claude
conversation even after `/exit`, a tmux server restart and a rebuilt grid — until `dev agent reset`
gives the tab a new one.

Outside a grid, each tmux window gets its own persistent session. The session name is derived from your tmux session, window number, and window name:

| Popup | Window | Session name |
|-------|--------|-------------|
| AI | `dev-myproject` window 5 (editor) | `ai-dev-myproject-5-editor-claude` |
| AI | `dev-myproject` window 4 (testing) | `ai-dev-myproject-4-testing-claude` |
| Kanban | `dev-myproject` window 5 (editor) | `kb-dev-myproject-5-editor` |
| Git | `dev-myproject` window 5 (editor) | `lg-dev-myproject-5-editor` |
| Terminal | `dev-myproject` window 5 (editor) | `term-dev-myproject-5-editor` |

### Behavior

- **Detach** (`prefix + d`): closes the popup. The session stays alive in the background. Pressing the keybinding again resumes exactly where you left off.
- **Exit** (type `/exit` or `exit`): terminates the process. Since the tool is the only process in the session, the session is destroyed. The next keybinding press starts a new session; in a grid tab the AI popup resumes the tab's Claude conversation in it (`dev agent reset` starts a new one).

Changing directories with `cd` does not affect which session you get. The session is tied to the tmux window, not the filesystem path.

### AI tool customization

The default is `claude`. **To use Codex in one tab**, press your tmux prefix (for example, Ctrl-P),
then Shift-A. Type `codex` and press Enter. The popup opens immediately. Detach with `prefix + d`
and return to that same running session with `prefix + a`.

- In the switcher, Enter accepts the next tool in the cycle. You can also type any command name.
- In the `prefix + O` dashboard, press `t` to cycle the selected tab's tool, then `a` to open it.
- From the shell, use `dev agent switch 2 codex` for tab 2, or `dev agent start 2 --cmd codex`
  if the tab has no running agent. Switching away from a busy agent asks before stopping it.

To change the default for all tabs without an override, run `dev config set ai_cmd codex`.
Use `dev config unset ai_cmd` to restore the built-in default. The CLI must be on tmux's PATH.
If you relied on earlier versions running `ssh-add ~/.ssh/id_ed25519`, set `ssh_key` explicitly.

Supported tools:

| Tool | DEV_AI_CMD |
|------|------------|
| [Claude Code](https://github.com/anthropics/claude-code) | `claude` (default) |
| Antigravity CLI | `agy` |
| [Kimi Code](https://www.kimi.com/code) | `kimi` |
| [OpenAI Codex](https://github.com/openai/codex) | `codex` |
| [Aider](https://github.com/paul-gauthier/aider) | `aider` |

Use a single command name or path for `ai_cmd` (letters, digits and `. _ - + / ~`). Put flags in
`ai_args` or a tool-specific setting such as `dev config set ai_args_codex --no-alt-screen`.
Extra flags from `dev agent start 2 -- ...` stay with that tab's chosen tool until replaced or reset.

The manager launches `codex` with its own defaults. After `/exit`, use `codex resume` in your
workspace to pick a previous conversation. In grid tabs, Claude uses `--resume` or `--session-id`,
and agy and Kimi use `--continue`. These three tools retry with a new conversation if resuming
fails during startup.

Status, watch and the dashboard recognize working, idle and waiting screens for all four tools.
An unfamiliar screen shows as `unknown`. For these tools, `dev agent send` requires `--force` on
an unknown or waiting screen. Context usage appears when the tool displays a recognized percentage.

## Configuration

The simplest way, the same for every install:

```bash
dev config set ai_cmd agy
dev config list          # every setting, its value, and where it came from
dev config get ai_cmd
dev config unset ai_cmd
dev config path          # the settings file
```

Settings live in `~/.config/dev-session-manager/config` (`key = value` lines). An exported environment
variable overrides the file for as long as it is set.

| Setting | Variable | Default | Description |
|---------|----------|---------|-------------|
| `home_dir` | `DEV_HOME_DIR` | `~/code` | Base directory for `dev <name>` windows |
| `windows` | `DEV_WINDOWS` | `editor,server,test,shell` | Windows `dev <name>` creates |
| `ai_cmd` | `DEV_AI_CMD` | `claude` | AI tool for `prefix + a` (one word: a command name or path) |
| `ai_args` | `DEV_AI_ARGS` | `--enable-auto-mode` for claude, `--mode auto` for agy, `--auto` for kimi, none otherwise | Flags for the AI tool |
| `ai_args_claude`, `ai_args_agy`, `ai_args_kimi`, `ai_args_codex` | `DEV_AI_ARGS_CLAUDE`, `DEV_AI_ARGS_AGY`, `DEV_AI_ARGS_KIMI`, `DEV_AI_ARGS_CODEX` | unset | Flags for one tool only; override `ai_args`, so a switch to another tool never inherits them |
| `ssh_key` | `DEV_SSH_KEY` | unset | Key to `ssh-add` before the AI tool starts |
| `key_agent`, `key_agent_switch`, `key_term`, `key_git`, `key_kb`, `key_new`, `key_coordinator`, `key_overview`, `key_factory`, `key_remove`, `key_close` | `DEV_KEY_AGENT`, `DEV_KEY_AGENT_SWITCH`, … | `a`, `A`, `j`, `g`, `k`, `N`, `S`, `O`, `F`, `X`, `W` | Popup and grid keys (after `prefix`) |
| `agent_launch_cmd` | `DEV_AGENT_LAUNCH_CMD` | unset | Start grid agents with your own command; `{ws}`, `{path}`, `{sid}` are filled in |
| `worktree_create_cmd` | `DEV_WORKTREE_CREATE_CMD` | unset | Create `dev grid add` worktrees with your own command; `{branch}` is filled in |
| `worktree_remove_cmd` | `DEV_WORKTREE_REMOVE_CMD` | unset | Remove `dev grid remove` worktrees with your own command; `{path}`, `{branch}`, `{force}` are filled in |
| `watch_cmd` | `DEV_WATCH_CMD` | unset | Run at each `dev agent watch` heartbeat; its output becomes events |
| `grid_cmd` | `DEV_GRID_CMD` | unset | Print the grid's workspaces (`path<TAB>label` lines) instead of `.dev-grid` or git |

To use environment variables instead, where you set them depends on how you installed.

### Homebrew

`dev` is a command, so it only sees variables that are **exported** in your shell. Add them anywhere in `.zshrc`:

```bash
export DEV_HOME_DIR="$HOME/projects"
export DEV_AI_CMD="aider"
```

Open a new shell, then run `dev reload` inside tmux (or create or attach to a session) so the popup keys pick up the change.

### Quick install or manual install

`dev.zsh` is sourced from `.zshrc` and binds the popup keys as it loads, so set the variables **before the source line**:

```bash
export DEV_HOME_DIR="$HOME/projects"
export DEV_AI_CMD="aider"

# Dev session manager
[[ -f ~/.config/zsh/dev.zsh ]] && source ~/.config/zsh/dev.zsh
```

A value set after the source line is not used by the popup keys until the next `dev reload`, `dev <name>` or `dev attach`.

## Uninstall

### Homebrew

```bash
brew uninstall dev-session-manager
brew untap jeryldev/tap
```

### Manual

```bash
rm ~/.config/zsh/dev.zsh
```

Then remove this line from `~/.zshrc`:

```bash
[[ -f ~/.config/zsh/dev.zsh ]] && source ~/.config/zsh/dev.zsh
```

## License

MIT License - see [LICENSE](LICENSE) for details.

## Author

[Jeryl Donato Estopace](https://www.linkedin.com/in/jeryldev/) ([@jeryldev](https://github.com/jeryldev))
