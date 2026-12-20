# From a grid of agents to a software factory

The [factory guide](../factory.md) describes the implemented local workflow.
The numbered sections record progress and remaining work.
The [follow-up roadmap](2026-12-19-agentic-factory-roadmap.md) covers
per-merge retrospectives, delivery standards and how to evaluate changes.

## What to use today

In a standalone repository, queue goals with `dev factory queue` and select one
in a free worktree with `dev factory take`, or use `dev factory begin`. Use
`dev agent start 2 --factory` to deliver the brief, `dev agent watch --notify`
to follow transitions, and `dev agent status --attention` to find questions and
checkout problems. Use `:DevLanes!` with the optional Neovim integration to inspect
a workspace. A delivered brief means the text reached the agent. An idle screen
only means the agent appears to have stopped typing. Neither proves the task passed.

For projects already managed by Agent Grid, follow the existing controller.
Factory dispatch stays disabled there. In projects using the local queue, taking
a goal never starts an agent. `dev factory recent` shows local history across
closed grids. Use `dev factory brief --stats` to compare full and compact sizes.

For a locally managed project, [supervised execution](../factory.md#supervised-execution)
is now available. Choose it before sending an interactive brief. Use `run` for
the current task or repeat `--lane` for queued goals. The foreground command
stops at a local verdict. Check `status` before `resume`.

## 1. Extend local handoffs to review verdicts

Implemented for local build tasks. DSM records step transitions, hashes the
reviewed checkout, runs named checks and starts a fresh reviewer. Requested
changes are available in `timeline`. Remaining work includes the following.

- Link structured evidence locations to each recorded attempt.
- Show an optional simplification pass separately from the review verdict.
- Include an exact conversation ID only when the tool exposes one reliably.
  Otherwise start from the written handoff. Never guess which chat was last.

**Acceptance test.** Restart tmux, reorder the tabs and switch from Claude to
Codex. The reviewer still sees the right brief, failed test and passing rerun.
Editing a file immediately invalidates readiness.

## 2. Schedule queued work around shared resources

Implemented for existing provisioned worktrees. The repository profile limits
concurrency and each selected lane has its own lock. Existing controllers
retain ownership of their projects. A future provisioner could reserve ports
and databases when a slot opens instead of requiring preconfigured lanes.

**Acceptance test.** Submit three jobs with two slots. The third waits without
provisioning a database. When a job finishes, exactly one queued job starts.
Restarting the coordinator reconciles live jobs before dispatching more work.

## 3. Show review and CI results for the exact commit

The on-demand `gate` command already delegates to an opt-in project guard's dry
run. For future automatic display, let projects opt into a read-only provider
that reports pull request, base branch,
review verdict and required checks. Cache results by repository, pull request
and head commit. Refresh on demand or on a slow interval outside the dashboard
redraw loop. Keep tracking-branch divergence and pull request base divergence
separate. Show unknown or stale results explicitly.

**Acceptance test.** Push a new commit after a green run. The prior result can
still be inspected, but the dashboard waits for checks on the new commit.
Offline mode retains local worktree status. Merging stays a separate decision.

## Measure whether it helps

For a first trial, compare ten tasks before and after handoffs. Track time from
the builder finishing to the reviewer reproducing the result, the number of
prompts needed to recover context, and tasks reopened after review. Use those
numbers to decide whether to invest next in queueing or review automation.
