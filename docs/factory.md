# A task that can move between tools

The optional `dev factory` commands need Git, a checkout with a commit and Python 3.9+
with SQLite. No cloud account or model is required. The example below uses this repo.
With an older installed version, substitute `zsh /absolute/path/to/dev.zsh` for `dev`.

## Factory board

Run `dev board` or `dev factory board` from any directory, or use **prefix + F**
in tmux. The interactive view needs Python's curses module. It shows workspaces in
open grids on the current tmux server. It doesn't scan your home directory or read
agent conversation files. A grid opened by an older version may need `dev reload`
from the new install to get the shortcut. Change it with `dev config set key_factory V`
if F is already in use.

| Keys | Action |
|---|---|
| `j` / `k`, arrows, `g` / `G` | Move, or go to the first or last match |
| `/`, `!`, Esc | Search by project, branch, task, tool or agent state, toggle attention, reset |
| Enter | Visit the selected tmux workspace |
| `n` | Enter one observable goal. Choose `l` for local only, `s` to send to the displayed agent if offered, or Esc to cancel |
| `N` | Define a separate goal, acceptance criterion, playbook, mode and risk |
| `+`, `t` | Add a local goal or show this clone's queue. Press `t` again and enter its number to take it locally |
| `w` | [Inspect all local worktrees](#inspect-worktrees-before-a-handoff) in this clone, including ones without a tab |
| `u` | [Preview a handoff](#reuse-a-dedicated-lane) or inspect the selected controller's lane |
| `P`, `f` | [Read cached PRs](#follow-a-pull-request) or enter a PR number to refresh it from GitHub |
| `R` | Inspect the most recent task per worktree and branch, including work outside open grids |
| `b`, `d` | Read the compact brief or inspect a diff. Press the same key again for the summary |
| `p` | Ask the project's existing merge guard to check a PR after confirmation, if enabled |
| `J` / `K`, Page Down / Up | Scroll details one line or page |
| `h` | Append a handoff to this task |
| `s`, `r` | Confirm sending the task or a read-only review request to the selected agent |
| `o` | Review project setup. Choose `m` for manual checks, `c` to add the [delivery contract](#delivery-contract), `y` to save or Esc to cancel |
| `x` | Confirm a configured foreground run or continue a ready checkpoint in this workspace |
| `v` | Choose a named profile check, confirm it, inspect its output and return with Enter |
| Space, `?`, `q` | Refresh, show help, quit |

The summary refreshes about five seconds after each read. Detail views are snapshots.
The diff compares tracked changes against the commit at task creation, including later
commits, staged edits and unstaged edits. Without a task it compares against HEAD.
Untracked entries appear by name. Each section stops at 256 KiB. Changes already in
the working tree when you started the task can appear in the diff.

With a delivery contract the summary also shows changed lines since the task's
starting commit and the size limit, and flags a lane over it.

Attention includes agent questions, unreadable screens, high context use, missing
workspaces, Git errors, upstream lag, failed, stale or incomplete checks, missing
configured results and setup issues. With a contract, the board also flags
account problems, stale or incomplete reports and lanes over their size limit.
`dev board --attention --once` prints a snapshot with changed and allowed lines
on any lane over its size limit.
`dev board --json` emits an array of workspace summaries, including task goals,
acceptance criteria and, for a task under a contract, its `size` and latest
`account` and `report` checks when available. It omits handoff notes, check arguments and screen contents.

The quick path uses the selected tool. Sending a saved task with `s` or `r`
offers the configured tool plus Claude, Codex, Kimi and agy for a new agent.
An idle agent receives the brief in its current session. A review request alone
doesn't create an independent reviewer. For a separate review, finish that agent
first, then select another tool or a fresh session. Inspect the brief before sending.

## Local queue and recovery

From an ordinary Git repo, enter one goal per line. No numbering, model, profile
or new worktree is needed. Paste into this shell command, then press Ctrl-D.

```sh
dev factory queue --stdin
```

Alternatively, give one quoted argument per goal. These commands keep the work local.

```sh
dev factory queue 'Preserve a busy tab' 'Report stale checks'
dev factory queue --json
dev factory take 1 --kind bug --accept 'Pruning leaves the busy tab open'
dev factory recent
```

Linked worktrees share this queue. Identical pending lines after trimming are
ignored. Taking a goal and starting its task happen in one transaction. If a
task already exists, choose another worktree or deliberately use `take 1 --new`
to replace the active task. Use `queue --drop 2` to remove a pending goal.
Taking a goal never provisions a worktree, consumes a slot or starts an agent.

`recent [--json]` also works outside a repo without tmux. It reads the latest
entry per checkout and branch from local factory databases, grouped by database
modification time. The last check exit and recorded automation state are historical. Reopen the recorded
worktree, confirm its branch and run `dev factory status` to assess freshness.
Paths may have moved. No action is automatically resumed.

## One-time project setup

Open **prefix + F** and press `o` on a workspace. Review the tools,
workflow owners, commands and permissions. Press `y` to save the proposal,
`m` to preview a manual profile without automation, or Esc to cancel.
If there is no profile yet, `x` opens this same preview. The first approval
only saves configuration. Start a task separately.

```sh
dev factory onboard --preview   # inspect without prompting
dev factory onboard             # review and confirm in a terminal
dev factory onboard --manual    # keep checks, leave agent execution off
dev factory onboard --contract  # also propose the standard delivery contract
dev factory doctor              # see the effective project settings
```

The first `dev factory run` in an unconfigured clone offers setup and stops.
Run it again when ready to execute. First-use `run --dry-run` shows the proposal
only. Once configured, dry runs preview actual task and lane assignments.

DSM stores one private JSON profile per local clone in the user configuration
directory. All linked worktrees share it. A second clone has its own approval.
Existing profiles, including hand-written ones, are left untouched. Use
`dev factory profile` to locate the file and adjust checks or adapters later.
Profiles stay local. No provider, package manager, project hook, build or test
is invoked by setup. The board does not rescan manifests on every refresh.

### How DSM chooses a profile

| Local signal | Proposed behavior |
|---|---|
| Agent Grid | Keep its controller and require a provisioned linked worktree. Offer only recognized grid-routed checks and a supported primary-checkout merge guard dry run |
| Harness or RCL | Leave tracked assignments or PR review with the project. Keep automated execution off |
| `.claude/learning-mode` | Suggest Teach mode with human-led execution, including in linked worktrees |
| Standalone project with an identified check, its executable and Codex | Suggest two slots, a Codex builder and a fresh read-only Codex reviewer |
| Missing runner, unknown test entry point or no Codex | Keep automation off. Review available checks and use interactive tools or configure your own adapters |

DSM looks for available Codex, Claude, Kimi and agy executables on the current
PATH. It never checks subscriptions, login status or quota. Guidance is
referenced by filename. The generated profile contains no copied instructions,
script bodies or conversation history.

For ordinary repositories, a tracked `bin/test` or Makefile `test` target
takes precedence. Otherwise DSM looks for one recognizable test entry point
in Elixir, Go, Rust, Swift, Python with pytest, Bats or Node projects.
Node detection checks the test script and package manager declaration or
lockfile. Conflicting package managers, multiple detected stacks without
a shared entry point, and unrecognized setups fall back to manual configuration.
Untracked manifests and external symlinks cannot supply test commands.

The proposal is a starting point. Inspect the project's scripts and dependencies
before approving. Saving permits future explicit runs of the displayed commands
across linked worktrees. The underlying code can change on another branch.
DSM still checks for controllers, learning markers and required files before
automated execution. Review the profile again if the project's process changes.

### Noninteractive approval

`dev factory onboard --json` returns a proposal and an approval ID, or the
configured state if a profile already exists. After review, use
`dev factory onboard --approve ID` in the same checkout. Include `--manual`
on both commands for a manual plan, and `--contract` on both to add the
standard delivery contract. In the terminal prompt, answer `c` instead of `y`
to save the displayed profile with the contract. Both answers revalidate the
original preview. A changed branch, proposal, detected tools
or inspected manifest can invalidate the ID. Preview again if that happens.
Piping `yes` cannot authorize setup.

## Supervised execution

This is an opt-in foreground command for a **trusted standalone repository**.
It needs a local profile, a CLI that can take a prompt on stdin, and at least
one named check. The [Codex example](../examples/factory/codex.json) is for
this repository. Use `dev factory onboard` for guided setup,
`dev factory profile --init` to start with an empty profile or
`dev factory profile` to locate an existing one. Keep your own check commands.
Add this property to the JSON object to use a single Codex account.

```json
"automation": {"jobs": 2, "build": "codex", "review": "codex"}
```

`jobs` defaults to 1 and accepts 1 through 8. A slot covers the whole lane,
including verification and review. Choose a number your machine, test
services and provider can support. Run `dev factory doctor` to inspect the
profile. Browsing, queuing and dry runs consume no model calls.

### One task

Use a clean checkout on a named branch. In the board, choose `n`, enter an
observable goal and press `l` to save it locally. Press `x` and confirm to
start. Alternatively, use these commands.

```sh
dev factory begin 'Fix the duplicate payout' --accept 'One posting per request'
dev factory run --dry-run
dev factory run
dev factory status
dev factory timeline
```

The builder receives a compact brief. On a successful exit with changes,
DSM runs the configured checks in profile order, stopping at the first failure.
After all pass, a [delivery contract](#delivery-contract) also requires a complete
report before review. The fresh reviewer receives the goal, distinct acceptance
criterion, baseline commit, check names, review instructions and any configured
bug-class checklist. The reviewer
reads the actual checkout, including new files. Builder output, handoffs and
previous verdicts stay out of that prompt.

The Codex shorthand uses `codex exec --ephemeral --sandbox workspace-write -`
for building and a separate `--sandbox read-only` invocation for review. Both
use your local CLI configuration and may consume quota. The reviewer has its
own conversation. Using the same model twice can still produce correlated mistakes.
The interactive `r` shortcut remains a request in a popup and never counts as
this verdict.

### Three goals and two slots

Prepare three clean linked worktrees on different branches in the **same
clone** with the project's usual provisioning. Give each lane its own ports,
database and other mutable resources if needed. Close its agent popup first.

```sh
dev factory queue --stdin <<'GOALS'
Handover preserves the assigned owner
Fix ledger rounding for split payments
Export a monthly ledger report
GOALS
dev factory run --lane ../handover --lane ../ledger --lane ../reports --dry-run
dev factory run --lane ../handover --lane ../ledger --lane ../reports
```

DSM pairs pending goals in order with the supplied paths, checks executable
availability for the requested steps, validates the batch,
then moves the goals to task records in one transaction. Each lane takes one
goal. Extra goals stay queued. With two slots the third task waits until a
slot opens. A failure stops only its lane. Existing tasks are never replaced
by a batch. Use `begin --new` or `take ID --new` deliberately to reuse a branch.

The command holds one coordinator lock per clone and a lock per selected
workspace. It checks for stamped agent popups on the current tmux server.
Keep other editors and workers out of those lanes. DSM cannot reserve against
unrelated processes or other tmux servers. No worktree is created or removed.
Agent Grid, Harness, RCL, learning markers and non-build modes disable execution.

### Stop and resume

Use `--through build` or `--through checks` for a planned stop. Ctrl-C
interrupts active commands. Use `status` in each lane to see its checkpoint.
`timeline --json` shows recorded attempts and local verdicts. An abrupt exit
may leave an interrupted attempt with no confirmed outcome. Inspect the
checkout and any surviving processes before proceeding.

| Situation | Action |
|---|---|
| Ready at a planned stop | `dev factory resume` or `x` on the board |
| Several ready lanes | `dev factory resume --lane ../handover --lane ../ledger --lane ../reports` |
| Failed or interrupted step, same inputs | Inspect first, then `dev factory resume --retry` to repeat that step |
| Edited files, changed checks, manually finished build or requested changes | Inspect the fix, then `dev factory resume --recheck` for all checks and a fresh review |
| Already approved on unchanged inputs | `resume` skips the lane |

Retries may consume quota. DSM never automatically starts a repair loop.
No path resumes a guessed provider conversation. A scheduled task cannot also
be sent through `agent start --factory`, and previously dispatched tasks cannot
be scheduled. Start a separate local task if you intentionally change workflows.

The review verdict is local to a fingerprint of HEAD, the Git index, unstaged
edits, nonignored new files and profile inputs. Changing only the slot count
preserves the verdict. Ignored files, dependencies,
external services and tool versions fall outside this fingerprint. Dirty edits
remain provisional. Recheck after committing. A local approval cannot establish
CI, PR readiness or permission to release.

### Other providers

Either role can instead be a nonempty argument array for a trusted executable.
DSM starts a new process in the lane with a prompt on stdin. The builder should
leave local edits and exit zero on success. With a contract, the builder must
return its lane report on stdout within 4 MiB. Send diagnostic logs to stderr.
The reviewer must use fresh context,
operate read-only and return a single line on stdout within 2 KiB, either
`APPROVE` or `CHANGES: <file, line, failure and reproduction>`. Anything else
stops the lane. Use stderr for diagnostics. DSM checks for checkout changes
during verification and review. A custom adapter is responsible for its own
sandbox, session isolation and any external side effects. Inspect the adapters,
repository instructions, hooks and checks before authorizing a run.

## Respect existing controllers

`doctor` looks for `bin/agent-grid`, `docs/rules/harness_workflow.md` and the `grid-controller`, `harness-task`
and `rcl-converge` skill files in the checkout and primary worktree. These are
local hints. They do not prove authentication, live assignments or PR readiness.

- Agent Grid keeps ownership of workers and reviews. Use its existing controller
  for assignments. Factory dispatch is disabled, including `--resend`. You can still
  visit a workspace, inspect a brief, save local notes and run configured checks.
- A detected Agent Grid controller or Harness task workflow disables the local
  queue to avoid a second assignment list. Existing manual agent commands outside
  `--factory` are unchanged.
- For a trusted project with the appropriate guard, set `"guarded_merge": true`
  in the local profile. Run `dev factory gate 123` or use `p` on the board.
  This runs exactly `bin/guarded-merge 123 --dry-run` in the primary checkout.
  Check that script before enabling this option. It is executable project code,
  may read remote status, and must honor the dry-run contract. The CLI returns
  the guard's exit code. Read its output for queued, merged or blocked states.
  The board never runs this on refresh. DSM does not dispatch RCL, enqueue a PR,
  post comments or grant approval.

## Inspect worktrees before a handoff

Run `dev factory lanes` in any worktree or press `w` on the board. Add
`--json` for a local inventory without tmux. The list includes linked worktrees
with no open tab. It reports dirty files, detached heads, Git locks, missing paths,
upstream differences, known DSM agent popups and registry conflicts. It uses the
last fetched refs. It never fetches, assigns, switches or deletes anything.

In an Agent Grid checkout, external worktree 4 and numbered slot 4 have different
identities. DSM reads the path fields in the default `.agent-grid/external-worktrees`
registry and checks them against Git. A path found only in the registry gets a
hold. DSM also recognizes numbered paths under `.agent-grid/worktrees` and
checks for slot and provisioning lock files. Custom roots and worker leases
require the project's controller. Treat these labels as local observations.
A clean tree can still have a running job, open PR, ignored files or local-only
commits. Check the owner before reusing it.

For the next independent assignment, let the owner verify completion, select
the base, refresh dependencies and handle any database changes. Start the new
task on its own branch with a fresh session. Continue interrupted work through
its existing task. DSM never creates an overflow worktree or takes over a queue.

With no grids open, `w` and `P` use the directory where you opened the board.
Press Esc to return. With an open grid, they use the selected row.

## Reuse a dedicated lane

Press `u` on a selected grid row or run `dev factory reuse` inside the
lane. The default is a local preview. `dev factory lanes` shows the lane
path, branch, holds and reuse status. `--json` adds `reuse` on enrolled lanes
and includes the active task ID and stack parent when available.

### Choose the owner once

For standalone work, reserve a linked worktree for DSM. Close other shells,
editors, jobs and agents using that directory. Start with a build task on
its topic branch, or an unused worktree detached at the configured base.
Use `"reuse_base": "trunk"` in the local profile for a different base.
The default is `main`. With an origin, enrollment of a new detached lane
uses the cached origin ref. Reset fetches and verifies it before switching.

- **GitHub** — run `dev factory reuse --enable`. Keep using the existing
  [owner snapshot](#import-an-owner-snapshot) for completed work.
- **Other Git origins or local-only Git** — run
  `dev factory reuse --enable --git-only` to explicitly accept Git ancestry
  as completion evidence. Every topic tip must be reachable from the fetched
  origin base, or from the local base if there are no remotes. Squash merges
  without ancestry cannot be verified this way. DSM has no provider evidence
  for reviews, CI, tickets or retro here. Verify those yourself before choosing
  this policy. Automatic handoff also stops on a task unchanged since assignment.
- **Managed projects** — use the [existing controller](#managed-handoffs).
  The primary checkout and learning mode are ineligible for local reuse.

Approval is local to the directory, clone, origin and profile. No service
starts. An automation profile is optional for manual switches.

### Choose one transition

Use `dev factory queue` to see **goal IDs** and `dev factory history` to see
**task IDs**. Append `--dry-run` to preview a command locally. Live checks
still run before a switch. These four commands never launch the DSM scheduler.

| Action | What happens |
|---|---|
| `dev factory reuse --reset` | Take the oldest queued goal on a new branch from the verified base. Keep the old branches and task history. |
| `dev factory reuse --stack 2` | Take goal 2 from the queue and branch at the current topic tip. Record the parent branch, exact commit and GitHub PR number when applicable. |
| `dev factory reuse --resume 1` | Return to task 1 in this stack. The task keeps its checks and notes. No new task, brief delivery or queue entry is created. |
| `dev factory reuse --park` | After closeout, detach at the verified base. Leave the queue intact. Use reset or the scheduler when ready. |

For example, with an independent export next in the queue and a dependent
report behind it, finish the parent build, push it and refresh the open
GitHub PR with `dev factory follow 42 --refresh`. Preview
`dev factory reuse --stack 2 --dry-run` and then run it without the preview
flag. The child brief names the parent commit and PR target. Push the child
before switching back to the parent. Use `dev factory status` to inspect
the restored task and `dev factory resume` only to continue a saved execution.

Stacking on GitHub requires one current open same-repository parent PR at
the exact tip. Remote topics must match origin when stacking or switching
between tasks. Keep local branches for the whole stack. A changed parent
blocks further child execution until reconciled. DSM never opens or retargets
PRs, rebases branches or force-pushes. For independent reset or park, **every**
task in the connected stack must pass closeout, even when the parent is
checked out. On GitHub each PR must ultimately land against the configured
base. Retarget children through the existing review workflow as parents land.

### Automated handoff

With an [automation profile](#supervised-execution), queue independent work
and start a single foreground wait in the approved lane.

```sh
dev factory queue 'APP-123 Export the ledger as CSV'
dev factory reuse --watch
```

`--watch` waits for **one** handoff. It watches the local SQLite store,
without polling GitHub or asking an agent to check status. Ctrl-C cancels
the wait. Git fetches alone do not wake it. Use `--next` once Git-only work
has landed. In a GitHub project, supply the post-merge evidence below.

Your existing closeout process can run these commands from the primary checkout
or another worktree of this clone after the PR lands.

```sh
dev factory follow 42 --refresh
dev factory follow 42 --import /path/to/owner-closeout.json
```

Only use a trusted, actual snapshot. The example open PR is insufficient.
The watched head must match a same-repository PR merged into the configured base. The
owner snapshot must be at most 30 minutes old and include matching ticket
closure and read-back, successful required CI, approved review and gate,
QA posted or marked inapplicable, and a completed retro disposition with
a receipt. A running or failed local build or unconfirmed delivery also
holds the lane. Without a snapshot producer, keep using manual assignment.

If the evidence is already available, use `dev factory reuse --dry-run` to
preview the first queued goal, then `dev factory reuse --next` to act once.
Only `--next` and `--watch` can start paid work. Queue only independent,
authorized tasks. The oldest goal wins. A leading ticket such as `APP-123`
produces `APP-123-export-the-ledger-as-csv`. Without a ticket DSM uses
`dsm/task-<queue-id>-<description>`. Branch collisions stop the transition.

### What changes during a GitHub reset

1. DSM locks the scheduler and lane, checks Git and local processes, then
   verifies the live PR, Actions run attempts and absence of another open PR
   on that branch. It fetches the base (normally `origin/main`) and checks for the
   recorded merge commit, including squash merges.
2. DSM reserves the goal and creates a new branch at the fetched commit in the
   same directory. The old branch, primary checkout and task history survive.
   DSM never calls a hard reset, cleans files, deletes branches or resets a DB.
3. Optionally set `"reuse_prepare": ["bin/prepare-lane"]` in the trusted
   local profile **before** approval. Only a reset (manual or automated) runs this command with
   no stdin. Use an existing idempotent project check for dependencies,
   environment health or schema compatibility. Review what that command can
   change. A nonzero exit, missing required file, changed head or dirty result
   stops dispatch. DSM does not infer permission to run migrations.
4. With `--next` or `--watch`, the scheduler starts a fresh build, checks and
   independent review. New tasks get their own evidence and brief. Custom
   adapters must start fresh sessions. Use `dev factory status` and
   `dev factory resume` for a task that already started.

A clean status is only one check. On macOS DSM uses `lsof` and on Linux
`/proc` to detect other processes with a working directory inside the lane.
Linux checks working-directory links owned by the current user. Some user
services hide their working directory. Preview and enrollment show their count.
Only approve a lane you know is exclusive. DSM stores a fingerprint of each
such process (boot, PID and start time). A new protected user process holds
reuse. Protected processes and processes working elsewhere can still access
the files. Keep shared, remote and
externally managed directories out of this workflow.

### Interrupted switches

Run `dev factory reuse`, `git status` and `dev factory queue` before taking
action. If the switch or preparation was interrupted, the preview shows the
old and proposed branches and SHAs. The goal stays reserved and preparation
is never replayed automatically. Inspect edits and any side effects first.
`dev factory reuse --disable` revokes approval and releases that reservation.
It leaves the files, branches and queued goal in place. You can then finish
preparation manually and use `dev factory take ID` on the verified branch.
Review ownership again before re-enabling reuse.

### Managed handoffs

In Agent Grid, Harness or RCL projects, the default preview identifies the
lane and shows local holds and cached PR evidence. Keep external worktrees
and numbered slots separate even if their numbers match. The controller
owns assignment, provisioning, review, closeout and recycling. DSM does
not infer a controller command from repository files.

If the controller supports a request interface, configure an explicitly
trusted executable in the **local profile**, for example
`"reuse_adapter": ["/absolute/path/to/controller-bridge"]`. This also
disables DSM's local queue and scheduler for that profile. Without a
bridge, managed handoffs remain advisory. For Agent Grid automation see
[automatic handoffs](#automatic-agent-grid-handoffs) below.

#### Manual requests with a version 1 bridge

Only explicit reset, stack, resume or park requests invoke a version 1 bridge.
Approving managed automation blocks the manual request path in this clone.
For stack and resume use the controller's target identifier. A preview
does not contact the owner. DSM sends one JSON object over stdin from
the primary checkout, with `version` (1), `operation`, `target` (null for
reset and park), `workspace`, `lane`, `kind`, `branch`, `head` and `request_id`.
No task text, prior notes or model prompts are included. The controller
must recheck the exact lane identity, ownership, locks, live jobs, Git
state and project policy, and deduplicate by request ID. Return exit 0
and `{"request_id":"<same ID>","state":"accepted"}` on stdout within
30 seconds. Acceptance only acknowledges the request. Check the controller
for the actual outcome and any work it launches.

DSM remembers accepted requests in the existing SQLite store. Repeating
the same request from the same lane and commit does not send it again.
An uncertain response blocks further requests for that lane. Check with
the owner first. Only after reconciling the outcome, use
`dev factory reuse --resolve-request ID` to clear that hold. This command
does not resend anything. No local task, Git switch or preparation hook
is part of the controller request.

### Automatic Agent Grid handoffs

`dev factory managed` previews **registered external worktrees**. It ignores
the primary checkout, unregistered worktrees, numbered slots and managed
workers. Press **prefix + F**, then **u** to inspect the selected lane. Run
the following from the primary checkout to see the whole pool.

```sh
dev factory lanes
dev factory managed
dev factory managed --json
```

The preview is local. It never approves a lane, contacts GitHub, calls a
controller or launches a model. Look for an exact PR match, the proposed
operation and any holds. A preview cannot establish live CI or exclusive
access. The owner decides when a lane is idle and assigns the next ticket.

#### Observe Allocator One

Run a one-time status check from the primary checkout with authenticated
`gh` and `infraone` CLIs. This is the only managed preview that contacts
these services. It works before you configure the bridge.

```sh
dev factory managed --observe
dev factory managed --observe --ledger /path/to/retro-queue.md --json
```

DSM reads Agent Grid's registered external worktrees, including dirty lanes.
For each recognized ticket branch it looks up the exact GitHub branch and
commit in the same repository. A missing, ambiguous or truncated match
stops the lookup for that lane. DSM checks that Harness links the ticket
to that PR, then reads the **enforced** RCL verdict for the same head and
base. A missing CLI, unavailable service or inconsistent result produces a
hold. If a lane changes during the check, DSM discards its PR association.

The optional ledger uses the [retro comparison](#reconcile-one-retro-per-merge)
format. Only the last listed PR is checked, even if its branch has already
left the pool. A ledger entry alone cannot establish a merge. DSM ignores
note paths and never updates the ledger. Matching reads are shared within
the invocation.

The report goes to stdout. DSM stores no receipts, changes no approvals,
and starts no watcher, agents, reviews or handoffs. It never resets a
worktree or database. CI, QA and the owner's release of the lane remain
unverified. Even a completed ticket with a converged review gives no
permission to reuse a lane. Observation cannot be combined with
`--approve`, `--disable`, `--once` or `--watch`.

#### One-time setup for Allocator One

The [external worktree bridge](../contrib/allocator-one-handoff.py) is an
optional controller extension. Homebrew packages it without activating it.
Print its absolute path for the local profile with this command.

```sh
echo "$(brew --prefix jeryldev/tap/dev-session-manager)/libexec/dsm-allocator-one"
```

The single-file installer provides only `dev`. For that installation, review
the bridge and copy it outside all worktrees from the DSM source checkout.

```sh
mkdir -p "$HOME/.local/libexec"
install -m 700 contrib/allocator-one-handoff.py "$HOME/.local/libexec/dsm-allocator-one"
```

In the Allocator One primary checkout, use `dev factory profile` to locate
the local profile. If absent, use `dev factory onboard --preview` and review
the one-time setup first. Keep all existing profile keys. Set `reuse_adapter`
to an argument list with absolute paths. The example below delegates
preparation to an executable supplied by the workspace owner.

```json
{
  "reuse_adapter": ["/absolute/path/to/dsm-allocator-one", "--prepare", "/absolute/path/to/approved-lane-preparation"]
}
```

The preparation hook runs only for a reset, in the clean detached lane.
It receives the version 2 request below plus `database` over stdin. Check
the exact isolated database and implement idempotency by request ID. Return
exit 0 and `{"state":"prepared","request_id":"<same ID>","database":"<same database>"}`
on stdout within 480 seconds. Never call worktree provision, removal or
slot recycling as a preparation hook. The registry lock is already held.

**Optional database reset.** In place of `--prepare` and its path, use the
single flag `--seed-dev` only when the owner explicitly authorizes erasing
the external lane's disposable local dev database on each independent
reset. This runs the checked-out project's code via `bin/agent-grid heavy`
and the existing `mix ecto.reset` alias. The guard checks the commit,
deadline, detached branch, clean checkout, Mix app, dev environment,
single repo, local host, port 5432 and exact `allocator_one_wt_<index>_dev`
identity. It checks for live connections before reset. Keep other clients
and jobs out of that lane for the whole transition. This check cannot
prevent an unrelated process connecting later. Back up anything valuable.
Neither switch is needed for park, stack or resume. Without a preparation
policy an independent reset cannot complete.

```sh
dev factory managed                       # inspect holds and copy the approval token
dev factory managed --approve TOKEN       # future receipts only
dev factory managed --watch --json        # foreground, Ctrl-C to stop
```

The approval covers this clone, local profile, adapter and absolute hook
files, external registrations and worktree identities. Changes require
another review. Allocator One requires the Agent Grid, Harness and RCL
markers, `main` as base and at most three external lanes. DSM never makes
a fourth lane. Leave additional work with the existing owner. The watcher
can be restarted. It checks the local SQLite store for owner updates and
reconciles the latest eligible receipts on startup. It does not run on
login. Use `dev factory managed --once` for one pass after clearing a local
hold. `dev factory managed --disable` revokes approval, preserving history,
files and outstanding requests. Let any in-flight handoff finish first.

#### Connect the existing owner

Have the controller emit its existing [PR snapshot](#import-an-owner-snapshot)
with `source` set to `agent-grid`, controller-owned review and this additional
field. The [example](../examples/factory/managed-snapshot.json) is illustrative.
Use the actual ticket, checks, RCL attestation, QA and retro receipts. Never
infer authorization from a log line or a local review. The controller must
own the lane exclusively through completion, report all dependents and
serialize other users of the lane. DSM cannot authenticate an exporter
running under the same OS account.

```json
{
  "handoff": {
    "lane": "external:4",
    "idle": true,
    "dependents": [],
    "target": "IO-456/export",
    "parent": null
  }
}
```

After the controller finishes its existing checks, its closeout hook refreshes
the PR and imports the snapshot from an owner-controlled regular file outside
all checkouts. Use mode 600. Do not pass transcripts, prompts or credentials.

```sh
dev factory follow 42 --refresh
dev factory follow 42 --import "$OWNER_SNAPSHOT"
```

Only fresh snapshots imported **after approval** qualify. A new import must
advance the observation timestamp. Approval does not install that export
hook in another project. If the controller has no exporter, use observation
mode until the hook exists.

| Verified owner state | Result |
|---|---|
| Merged to the approved base, closed and read back, CI and gate passed, QA and retro resolved, independent target | Verify the merge in the freshly fetched base, detach, prepare the lane and create the named topic. |
| Same closeout, null target | Park detached without database preparation. A later snapshot for the same PR can release it once. |
| Open PR, target equals the existing branch, null parent | Confirm resume in place. The controller owns the existing session. |
| Open PR with green CI, explicit parent equal to this PR number and distinct target | Stack on the exact parent head. No reset or rebase. |
| Unknown ownership, busy or dirty worktree, outstanding dependents, stale proof, conflicting branch or different issue | Hold. Inspect the owner and `dev factory managed`. |

A GitHub read rechecks eligibility just before a transition. The bridge
uses the existing Agent Grid registry lock. Old branches, port assignments,
test databases and caches stay in place. The controller can consume a
`completed` result and its request ID to launch **one** fresh session for a
new assignment. DSM never starts a second Harness task, RCL review, retro
or model session. Resume preserves the existing conversation.

#### Controller protocol and recovery

Version 2 sends a bounded JSON object over stdin containing `version`,
`repository`, `lane`, `kind`, `workspace`, `branch`, `head`, `operation`,
`target`, `pr`, `merge`, `base`, `start` (verified destination commit),
`expires` (Unix seconds) and `request_id`. The owner must independently
enforce identity, locks and idempotency. Return exit 0 within 600 seconds
and `{"state":"completed","request_id":"<same ID>","head":"<start>","branch":"<target>"}`
on stdout. For park, return JSON null for the branch. DSM checks the actual
branch, commit and clean status before recording success.

An interrupted checkout, timeout or ambiguous acknowledgement leaves a
durable hold, including after restart. Inspect `dev factory lanes`, Git,
the controller and database state. A preparation failure can leave a
detached worktree. Reconcile partial work with its owner before using
`dev factory reuse --resolve-request ID` in that lane. This releases a
hold only. Do not automatically retry a database reset. The owner must
confirm any restoration and publish updated evidence if needed.

## Follow a pull request

```sh
dev factory follow 42 --refresh               # explicit GitHub read
dev factory follow 42                         # cached view
dev factory follow 42 --import /tmp/pr42.json # trusted controller snapshot
dev factory follow 42 --history --json        # accepted snapshot history
dev factory follow --json                     # all tracked PRs in this clone
dev factory retro --merges                    # outstanding closeout work
```

Use a GitHub.com `origin` with HTTPS or SSH and an authenticated `gh` for
refresh. An SSH remote like `git@work:owner/repo.git` also works with an
explicit `Host work` and `HostName github.com` in your SSH config. DSM
doesn't run SSH or evaluate includes, wildcards or commands. In the board press `f`, type a PR number and press Enter.
DSM reads the PR and, while open, up to 100 GitHub Actions runs for that SHA.
Press `P` to inspect the cache. Browsing, status, imports and retros do no
network polling and launch no models. Board and task summaries only associate
same-repository head branches. A fork PR remains visible in `follow`.

Each PR is tracked by repository and number in the clone's existing SQLite
store. Refresh retains the last observation if GitHub is unavailable and marks
it offline. Open PR evidence expires after 30 minutes. A new head, base name
or base SHA invalidates earlier evidence. Run IDs, attempts, events and refs
stay separate. A push or tag run sharing the commit cannot satisfy a PR check.
A missing Actions response, truncated list or unlinked run cannot prove CI.
The project supplies the required checks and policy. DSM cannot infer branch
protection or verify the truth of a human's report.

### Import an owner snapshot

Use the [version 1 example](../examples/factory/pr-snapshot.json) as the format
for a trusted controller export. Replace the example values with observed facts.
The import is optional. There is no need to create a DSM task or configure a
second tracker. Use a regular JSON file of at most 64 KiB outside the checkout.
Never include credentials, comment bodies, raw reviews or pane contents.

| Fields | Meaning |
|---|---|
| `version`, `repository`, `pr`, `head`, `base`, `base_sha` | Version 1, lowercase owner/repo and the exact identity from `follow PR --json`. For a landed PR include its actual `merge` SHA too. |
| `source`, `observed_at`, `policy` | Stable owner, Unix seconds at observation and the policy revision applied. Use a newer timestamp for each changed snapshot. |
| `ticket` | Issue ID, `open` or `closed`, acceptance revision, latest comment ID or null, and the revision and comment actually seen by the reader. `scope` confirms full coverage. `questions` flags unresolved questions. |
| `ticket.readback` | Use `pending` until verified. Record `start` before implementation, `closing` before a closing keyword, `merge` before integration, `close` before manual closure and `closed` after reading the closed ticket. |
| `ci` | Each required Actions run names its ID, attempt and required checks. Results are `success`, `failure`, `pending`, `cancelled` or `skipped`. Only success counts. |
| `review` | Existing review state (`pending`, `changes`, `failed`, `approved`), gate (`pending`, `failed`, `passed`), receipt reference, round and limit. |
| `qa` | After merge, use `pending`, `posted` with receipt and environment, or `not-applicable` with a reason reference. |
| `handoff` | Optional [Agent Grid external handoff](#connect-the-existing-owner). May trigger an approved watcher. |
| `retro` | After merge, use `due` or supply a receipt for `reviewed`, `no-change` or `dismissed`. |

Send the full current snapshot each time. Optional sections left out are unknown.
DSM rejects mismatched identities, conflicting sources, older or contradictory
observations and unsupported fields. An identical replay leaves history unchanged.
A ticket with new comments or revised acceptance needs a fresh read-back. Use
a bare ticket reference until the owner confirms closure is appropriate.
A closing candidate still requires the project's actual merge guard.

On a tracked branch, supervised runs pause before a paid review (exit 9) if
evidence is stale, incomplete, already reviewed or owned by another workflow.
Only a standalone project explicitly delegating review can set
`"review_owner": "local"` with no existing review and current passing CI,
a clean matching head and confirmed ticket scope. Then use `dev factory resume`
to continue the saved checkpoint. Existing managed-project restrictions still
apply. Untracked pre-PR work uses the usual local workflow.

### Reconcile one retro per merge

Only GitHub's confirmation of a merge counts. An open PR can have a synthetic
merge SHA. Queued work, a closed unmerged PR and a release each mean different
things. For a confirmed merge, have the existing owner check the ticket for
the PR's QA steps before posting them once, include the environment and PR
link, and read back the closed ticket. Import that owner's existing decision.

`dev factory retro --merges --json` carries outstanding PR numbers across
worktree changes. Missing capture, due, no-change and dismissed outcomes remain
distinct. Coverage is unknown because tracking is explicit. DSM never posts
comments, closes an issue, enqueues a merge, launches another retro or cleans up
a worktree. The original `dev factory retro --json` report is unchanged.

To compare an existing per-project list without writing to it, run
`dev factory retro --merges --ledger FILE`. Supply only a ledger for this
repository. The file must be regular UTF-8 text up to 1 MiB. Use one row per PR.

```text
#42 | APP-17 | plan.md | 2026-01-01T10:00Z | pending
#43 | APP-18 | plan.md | 2026-01-01T10:03Z | done 2026-01-02 (batch: weekly.md)
```

The batch annotation is optional. DSM counts duplicate rows once and ignores
headings. It never opens referenced files. A done marker alone cannot confirm
a retro. Conflicting rows, a mismatched ticket or a decision without a matching
receipt need reconciliation. PRs without a confirmed merge are listed separately
as unverified. The comparison lives only for this invocation.

## Start where the work will happen

```sh
dev factory doctor
dev factory begin 'Keep a busy tab during cleanup' \
  --accept 'A working agent survives grid prune until explicitly stopped' --risk medium
dev factory brief
dev factory check cleanup -- bats -f 'prune' tests/lanes.bats
dev factory handoff 'Reproduced on a missing worktree. Check the waiting-agent case next.'
dev factory status
```

Use the same check name on the failing and passing runs. Capture why the failure was correct,
how you inspected the result and what is still unverified in a handoff. Checks run from the
checkout root and return the command's exit status. Output stays on the terminal. A runner
returning zero after skipping all tests still returns zero. Inspect the output.

With `dev factory begin 'Pruning preserves a busy workspace'` the goal doubles
as the acceptance criterion. Add `--accept` when the outcome needs clarification.
Use `begin --kind bug` for a reproducer and regression checks, `feature` for observable
acceptance cases, `refactor` for behavior parity, and `performance` for a repeatable
baseline. `investigate` selects read-only review mode. The CLI defaults to `general`.
The playbook travels with the task across handoffs. It guides the reader and never
launches commands automatically.

Choose a mode at `begin` with `--mode`.

| Mode | Who writes the code | What the brief asks for |
|---|---|---|
| `build` (default) | Implementer | Reproduce, repair, verify the real result and seek review |
| `coach` | Learner | Ask for a prediction, give a hint and wait |
| `teach` | Implementer | Build a verified tutorial with edit locations and a transfer exercise |
| `review` | Neither | Inspect the diff and report reproducible findings |

Risk defaults to `high` for an independent review, invariant tests and rollback considerations.
`medium` asks for a test specification and independent verification. `low` uses the mode's
basic instructions. Mode and risk guide the recipient. They do not sandbox a tool or choose a model.

## Delivery and history

The default brief keeps the latest run per check and the latest handoff when
that saves space. Make each handoff self-contained, including unresolved blockers.
The brief points to earlier history. Mandatory project guidance and delivery
contracts stay outside the optional lesson budget. Independent review briefs
omit builder notes and lessons, even with `--full`. Aliases of the same file and a bare `@AGENTS.md` forwarder are listed
once. Provider-specific files remain separate.

```sh
dev factory brief --stats       # actual byte counts, not token estimates
dev factory brief --full        # all runs and handoffs
dev factory brief --full --save
```

Factory sends are serialized per worktree, including agent startup. A repeated
brief with the same task, tool and text is skipped, even after a restart. New
handoff text or a new revision can change that fingerprint. Different edits to
an already dirty checkout may produce identical text. For an intentional repeat,
inspect the agent first and run `dev agent start 2 --factory --resend`.
This option does not bypass the busy-agent or controller checks.

An interrupted or uncertain send appears as `unconfirmed` in status and the board.
Check the popup before retrying. Delivery confirms only the terminal receipt.
It does not mean the agent read the file or finished the job. Explicit manual
messages and `--brief` file sends are outside this duplicate check.

## Hand off to another tool

```sh
dev factory brief --review                     # inspect the exact request
dev factory brief --save                       # private Markdown file, prints its path
dev agent start 2 --cmd codex --factory --review
```

The last command generates the brief from **tab 2's worktree**, even from another directory.
It uses the existing agent delivery checks. If a different tool already owns the tab, finish
that turn and switch tools first. An existing session can receive another brief. Start a fresh
session for an independent review. Check tool access to the saved file before relying on it.

You can give the Markdown to another CLI or editor. For custom tools, delivery and screen
recognition depend on their terminal interface. Only the explicit agent command sends anything.
A new task uses `begin --new`. See `history` for earlier tasks in this checkout and
`brief --task 1` to read one on the current branch. Archived briefs are reconstructed with
today's HEAD, profile, lessons and result freshness.

## Define a project once

`dev factory profile` prints the local filename and effective defaults. `profile --init`
creates the file exclusively and prints its path. Edit that file or copy a reviewed example into
a **new** profile. This example is for the manager itself.

```sh
profile=$(dev factory profile --init) && cp examples/factory/cli.json "$profile"
dev factory check syntax
dev factory check factory
```

Also see the [provisioned worktree](../examples/factory/agent-grid.json) and
[worked tutorial](../examples/factory/tutorial.json) profiles.

- `mode` sets the default for quick goals and the CLI. The tutorial example uses
  `teach`. An explicit mode overrides it and investigations always select review.
- `workflow` is a list of instructions. The brief also names local guidance files and
  directories for the recipient to read. Review which instructions apply to each change.
- `linked_only` requires a linked Git checkout for builds and checks. It defaults to true
  when `bin/agent-grid` exists. A review brief can still be read from the primary checkout.
- `requires` lists files relative to the checkout. The manager checks their presence before
  a build, a build brief or a check. Presence alone cannot verify a database or port.
- `checks` maps names to argument arrays. They run on explicit checks and during supervised execution.
  An ad hoc command cannot override a configured name. Treat commands, including test
  runners and scripts in the checkout, as code you are choosing to execute.

Only the user config directory supplies executable check definitions. A tracked JSON file
cannot register a check by itself. `doctor` is read-only. Its optional `--claude` checks for
references to retired review roles and direct compilation in the Elixir Stop hook. Its
warnings are pattern matches. Review the actual instructions before changing any hook.

## Delivery contract

A contract defines delivery steps, a bug-class checklist, an advisory size
limit and the shape of the final report. It is off until you opt in.
Coach, teach, learning-marker, Agent Grid, Harness and RCL workflows retain
their existing instructions without an extra contract in the brief. Manual
report and account checks remain available. A profile without `contract`
behaves as before. Add the built-in standard to the profile:

```json
"contract": "standard"
```

Or start from the standard and override any of its keys. The
[contract example](../examples/factory/contract.json) changes four of them.

| Key | Standard | Meaning |
|---|---|---|
| `size_limit` | 600 | Changed lines since the task's starting commit. Advisory, never blocking |
| `report` | Plan, RED, Mutations, Property tests, Verification, Test compile or Build, Checks, Review, Read-back | Proof labels the final report must fill in |
| `bug_classes` | 18 classes | The checklist every report answers, one numbered line each |
| `account` | none | The GitHub login to confirm before any `gh` write. DSM never guesses it from Git config |
| `notes_dir` | none | A private notes folder. Named in a brief only when Git ignores it |
| `hand_back` | 350000 | Context tokens at which a lane hands back with a handoff |

Unknown keys and wrong types are refused with the key named. `doctor` shows the
effective contract and whether it is the standard or a custom one.

With a contract, a standalone interactive build brief lists the delivery steps in order: plan before
code, naming and quoting each guidance file; the failing test first with its
RED reason; the implementation; one mutation per protected behaviour; a check
of the real artifact; the project checks; an independent review; commits by
path with no attribution trailers; the account check as its own step, which names
`dev factory account` when the contract sets an account; a PR
with a reproducible manual QA section or none; reading the ticket or issue back
before the closing keyword, before merge and after; and the hand-back budget.
Then come the checklist, the size limit and the final message template.
A review brief gets the checklist only. Automated builders get the checklist
and template, with instructions to mark pending scheduler-owned steps as
`n/a` with a reason. `brief --stats` reports `contract_bytes`.

DSM writes no commit, PR or issue text and never posts. The brief tells the
agent never to name the notes folder in that text.

### Check a lane report

```sh
dev factory report --check lane-report.md
dev factory report --check lane-report.md --json
```

The last `## Lane report` heading starts the report. A new heading of equal
or higher rank ends it. Without a report heading DSM checks the whole file.
Fenced examples are ignored. Every heading must be present: Outcome, Proof, Bug-class
checklist, What changed, Owner questions and Open items. Every proof label
needs a one-line value directly under Proof, such as `- RED: the total test failed with 100 != 101`.
`n/a: <reason>` is allowed. A bare `n/a`, an empty value or an unfilled
`<placeholder>` is a gap. Every bug class needs a numbered line that says
`applies`, `does not apply` or `not applicable` and gives a reason. A bare `n/a` does not count. A complete report prints `REPORT OK` and exits 0.
Otherwise each gap prints one `MISSING` line and the command exits 6.

When the branch has a task, each result is recorded with the task: the report's
digest, the outcome and the names of the gaps. The report text is not stored.
`dev factory status` shows the latest result. Changing the effective contract
marks an earlier report stale. The check validates the report's structure.
It cannot verify that a claimed test ran or authorize a release.

On a supervised run DSM validates successful builder output with the same
checker. Missing, incomplete or oversized output holds the lane before the
reviewer is called and returns 6. An oversized response has no digest.
Planned stops at build or checks still work. To correct a report, keep the
file outside the worktree so the checkout stays unchanged, then run

```sh
dev factory report --check /path/to/corrected-report.md
dev factory resume
```

The completed build and passing checks are reused. The reviewer receives
neither the builder's report nor prior verdicts.

### Check the GitHub account

```sh
dev factory account
dev factory account --json
```

Set `"account"` in the contract to the GitHub login that should make every
`gh` write. The command runs one read, `gh api user --jq .login`, with the
environment it was given and an 8-second limit, and compares the login without
regard to case. It sets, reads and prints no token, and it never repeats gh's
own error output. Run it as its own step right before each write and stop on
a non-zero exit.

| Exit | Output | Meaning |
|---|---|---|
| 0 | `ACCOUNT OK <login>` | The signed-in login is the expected one |
| 7 | `ACCOUNT MISMATCH expected <a> got <b>` | Another account is signed in |
| 8 | `ACCOUNT UNVERIFIED <reason>: …` | No account in the contract, gh missing, gh failing, a timeout or no readable login |

When the branch has a task, each result is recorded with it: the expected and
actual login, the outcome and the time. `dev factory status` shows the latest,
and the board marks a failed or mismatched check for attention until a later
check passes. `--json` prints `ok`, `outcome`, `expected`, `actual` and
`recorded`, and `dev factory status --json` carries the latest result as
`account`. A changed expected login marks the old result stale. Run the
check again before writing. If the local store is unavailable or a commit
fails, the command preserves the identity result and exit code, prints a
warning on stderr and returns `recorded: false` in JSON.

### Size signal

`dev factory status` compares the working tree with the task's starting
commit. The board does the same for tasks in a clone with a contract. Committed, staged and unstaged lines come from one
`git diff --numstat`. Untracked files count by line when they are text: links,
binaries and files over 8 MiB add nothing. One reading stops after 2,000 untracked
files or 16 MiB, and then reports the count as a lower bound (`truncated`). Listing untracked files runs only
when the tree has changes, and nothing runs for an unchanged clean task.
`status --json` and `board --json` include `size` with `added`, `deleted`,
`untracked`, `changed`, `limit`, `over` and `truncated`. Without a contract `limit` is null
and nothing is flagged.

## Turn a mistake into practice

```sh
dev factory retro
dev factory learn 'Track stable window IDs across tab moves.' \
  --exercise 'If tab 2 becomes tab 1, which identifier should the watcher retain?'
dev factory practice
dev factory practice 1 --reveal
dev factory practice 1 --grade good
dev factory lessons
dev factory promote 1
dev factory retire 1
```

Use the ID printed by `learn`. Try a fresh example before revealing the answer. Grade
`again` for immediate repetition. Successive `good` grades schedule review in 1, 3, 7, 14
and then 30 days. Run `practice` to see the next due exercise.

A candidate is available for practice immediately. Only `promote` includes it in future
briefs for this repository. `retire` removes it from those briefs and the due queue.
Use `learn ... --scope ledger` to match a whole word in the next goal or
acceptance criteria, or `--scope bug` to match the bug playbook as well.
Unscoped lessons apply project-wide. Compact briefs select up to two matching
lessons in 512 UTF-8 bytes, preferring scoped and newer lessons. Duplicates
and oversized entries are skipped. `brief --stats` explains omissions by ID
and reports actual bytes. `brief --full` shows all distinct matching lessons.
Previously exported files stay unchanged. Review the rule against two distinct failures
or a demonstrated invariant, then encode it in a deterministic test when possible.
These commands change local guidance and recall schedules. They never train model weights,
edit a rule file, or independently approve a release.

`retro` groups completed checks by name across tasks in this repository. A recovered task has
a successful exit after its last failure for that name. A planned red test counts as a failure
too. Compare causes before drawing conclusions. A repeated name can cover different commands.
`doctor`, `status` and `retro` accept `--json`.

An empty report means DSM has no recorded results for that scope. It does
not tell you whether a project controller has already reviewed a merge.
The [retrospective proposal](plans/2026-12-19-retrospectives.md) describes
future support for reconciling those records and measuring improvements.

## Evidence and storage

A passing check is tied to a clean Git HEAD before and after execution. A change of branch
or HEAD during the command invalidates it. Uncommitted edits during a successful check
get the weaker `working-tree` label. A different commit, changed configured arguments
or subsequent edits invalidate a clean pass. Results for edited files cannot distinguish
two dirty snapshots. An interrupted command can leave an `incomplete` entry. Rerun before
relying on any result. These local observations cannot attest CI, review or deployment.

The local profile lives under `$XDG_CONFIG_HOME/dev-session-manager/factory` (default
`~/.config` for the base). SQLite records and exported briefs live under
`$XDG_STATE_HOME/dev-session-manager/factory` (default `~/.local/state` for the base).
A hash of the absolute Git common directory separates clones. Linked worktrees share
profiles and lessons. A task belongs to a checkout path and branch, or a detached commit.
Moving a clone changes its key. Reusing a branch and path can restore an old task.
Check `status` and use `begin --new` for unrelated work.

Task notes and exercises are local plaintext. Keep secrets out of them. Check records
include the name, time, HEAD, command digest and exit status, without command output or
raw argument lists. Profile commands themselves are plain JSON. No transcripts are imported.
Automation also records the step, timestamp, executable name, fingerprints,
state, brief failure details and requested changes. A report check records its
digest, outcome and gap names, never the report text. Keep sensitive data out
of reviewer findings. The terminal and providers may have separate logging.

## When setup fails

If the doctor flags a masked provisioning failure, check the local
`worktree_create_cmd`. A hook that prints the directory and exits zero tells
the grid it may open a tab. The following example returns the provisioner's
failure status. It assumes a provisioning tool at `bin/agent-grid` where applicable.

```ini
worktree_create_cmd = p="$HOME/.worktrees/$(basename "$PWD")/$(printf %s {branch} | tr / -)"; mkdir -p "$(dirname "$p")" && { git worktree add -q "$p" {branch} 2>/dev/null || git worktree add -q -b {branch} "$p"; } >&2 && { if [ -x bin/agent-grid ]; then bin/agent-grid worktree provision "$p" >&2; fi; } && printf "%s\n" "$p"
```

After a failure Git may still have registered the worktree. Inspect it and finish
provisioning before retrying. Opening an existing tab or workspace can bypass
the create hook. A project profile's `requires` check applies to factory builds
even when a workspace already exists. Plain `dev grid` and direct agent launches
without `--factory` retain their existing behavior.
