# A software factory that learns from each delivery

**Proposed roadmap · December 19, 2026 · Baseline v3.14.0**

Start with a retrospective that answers one question well. **What should change before the next similar task, and how will we know it helped?** Put that question into every release, beginning with delivery standards. The versions below are planning milestones. No release dates or new commands are committed.

- [What works today](../factory.md#turn-a-mistake-into-practice)
- [Retrospective design, storage and implementation order](2026-12-19-retrospectives.md)
- [First retrospective and pilot scorecard](2026-12-19-retro-pilot.md)
- [Earlier scheduler and review plan](2026-12-18-software-factory.md)

## The developer experience

Today the operator chooses a workspace, approves setup once, defines a task and starts work. The local scheduler stops at a review verdict. The developer must remember to open the historical report, reconstruct what happened, write an exercise and decide whether the lesson belongs in future briefs.

The proposed flow keeps normal successful work quiet. Where the project requires a retro after every merge, even a clean merge needs a recorded outcome. Reuse the existing close-out and show only missing decisions. The weekly review checks whether the changes helped.

```mermaid
flowchart TD
    Goal[One goal per lane] --> Owner{Who owns execution?}
    Owner -->|DSM| Run[Build, checks and fresh local review]
    Owner -->|Project| Observe[Read approved controller receipts]
    Run --> Evidence[Record outcome once, with its revision]
    Observe --> Evidence
    Evidence --> Required{Project requires a retro?}
    Required -->|Yes| Close[Reconcile one outcome per merged PR]
    Close -->|Missing| Due[Show due in the owning workflow]
    Due -->|Owner records outcome| Close
    Close -->|Recorded| Flag{Anything actionable?}
    Required -->|No| Flag
    Flag -->|No| History[Keep local history]
    Flag -->|Yes| Review[Inspect evidence and classify]
    Review -->|Dismiss or defer| History
    Review -->|Confirm| Change[Choose a test, check, rule, exercise or DSM fix]
    Change --> Approval{Owner approves this change?}
    Approval -->|No| History
    Approval -->|Yes| Trial[Apply only in the agreed scope]
    Trial --> Measure[Measure the next comparable tasks]
    Measure --> Decision[Keep, narrow, revise or retire]
    Decision --> Goal
```

**Three lanes, two slots.** In a standalone checkout, queue handover, ledger fixes and ledger reporting. Pair them with three provisioned worktrees. When a slot opens, the waiting lane starts. A retro never holds a worker slot. The ledger lanes can share an approved rounding test when both touch the relevant calculation. Handover receives no accounting guidance. If the two ledger lanes touch the same files, show a coordination warning before dispatch. A repeated failed check across those lanes is a lead to investigate.

**Board contract.** Keep the existing prefix + F, then `o` for setup, `n` for a task and `x` for execution. Keep `r` for a review request and `R` for recent tasks. Reserve **L** inside the board for the proposed learning view. Open it from any selected lane to see this task, this clone or DSM's own operational issues. Refresh only reads local snapshots. No popup interrupts typing.

## Ownership and limits

| Concern | Owner | What DSM does |
|---|---|---|
| Branch keys and ticket status | Configured tracker and project conventions | Validate the actual key and show the source. Keep untracked work local |
| Assignment, provisioning and heavy checks | Existing controller when present | Read receipts, show missing setup and direct the operator to the owner |
| Standalone work | Foreground DSM scheduler | Use existing locks, worktrees, slot limits, checks and explicit retry rules |
| Correctness, product intent and tradeoffs | Developer and appointed reviewers | Surface evidence, unresolved questions and relevant instructions |
| Paid review and merge gates | Project's existing gate | Show current status, cost boundary and stale results. Never trigger a second review to populate a report |
| Merge retro, daily handoff and weekly review | Project's existing controller, or the developer in standalone mode | Reuse its outcomes, reminders and metrics. Report gaps by PR. Only offer local recording for a scope without an owner |
| Process improvement | Developer | Propose a scoped change with a measurable test and a way back |
| Personal practice | Learner | Offer recall and transfer exercises without changing project policy |

Keep SQLite per clone and local JSON profiles. Add no service, vector database, background model loop or dependency on a second subscription. Preserve standalone installation through a single executable. Start with Codex-only and shell-fixture trials. Provider-specific CLI flags belong in adapters. Manual tools remain usable without a provider integration.

## Delivery plan

### v3.15 · Reliable retrospectives and delivery standards

**First slice.** Start with the [ownership and reconciliation contract](2026-12-19-retrospectives.md#one-retro-per-merge) on local fixtures. Ship a read-only task retro and expected-red classification before building more automation. Use the [implementation sequence](2026-12-19-retrospectives.md#implementation-sequence). Prove the two misleading recoveries and the release discrepancy in the [pilot](2026-12-19-retro-pilot.md). No publication feature is required to learn from a failed check.

**Next slices.**

1. Add private user defaults and per-clone settings for ticket convention, expected GitHub login, assignment, attribution, QA and approval requirements. Show the effective value and source in doctor. Preserve hand-written profiles. Suggest changes during setup and require separate approval for subsequent policy changes.
2. Resolve branch keys from a real ticket and approved project rules. Use recent branch and commit examples to suggest conventions, with a sample count and confidence. Initials or a first word are optional fallback suggestions. Never mint an external ticket number. For tracker-free projects allow a plain slug or a clearly local identifier. Validate before creating a worktree. Continue to allow opening existing branches.
3. Preview the exact commit subject, PR title, body, intended account, assignee and target branch. Check the project's prefix and length limits, one concern per change and a configurable advisory size threshold. Flag hidden credit lines, trailers, session links and generated footers in drafted messages. If a project helper requires metadata forbidden by personal policy, stop for resolution before posting.
4. Keep manual QA reproducible. Include location, setup, action, expected state and a refusal case when relevant. Keep performed verification separate. Omit a QA section when the change has no useful manual test. A dry run displays the reason locally.
5. Verify the expected GitHub login in a separate read before any authorized write. Assign authored PRs to the configured author, which can differ from the repository owner. Verify the resulting assignment. A timeout after a send is an unknown outcome requiring reconciliation.

**Retro signal.** Count prevented wrong-account attempts, missing QA, false policy alarms and branch corrections. Group by rule version without storing message bodies. Report which checks are advisory, which block DSM actions, and which outside tools remain uncovered.

**Exit test.** In an isolated repository with fake GitHub and tracker executables, simulate mismatched identity, conflicting attribution, missing QA, untracked work, a repeated submission and an interrupted write. Verify zero unauthorized writes, zero duplicate PRs and no claims of protection for direct shell commands.

### v3.16 · Follow the ticket, CI and review through closure

1. Import explicit read-only snapshots from supported providers. Keep provider identity, repository, work item, base, head, run, attempt, checks, timestamps and ownership. Separate push and tag runs even on the same commit. Unknown, offline and stale states stay visible.
2. Re-read tracked work before implementation, before choosing a closing keyword, immediately before merge or manual closure, and after closure. Record the last seen comment ID and acceptance revision. Require a human decision about scope or unanswered questions. Default to a bare reference when completion is uncertain.
3. Show required CI on the exact proposed head before requesting paid review. Check receipt identity against repository, PR, base, head, policy and gate status. A retargeted base can invalidate a verdict even with an unchanged head. Keep failed rounds and limits visible. New comments pause the decision. Refreshing the board consumes no review credits.
4. After independently confirmed merge, offer to reuse the PR's manual QA on its ticket once, with a link and environment availability. Keep merge, release and deployment distinct. Preserve evidence before cleanup. Cleanup requires a confirmed outcome, idle lane, clean worktree and the existing removal safeguards.
5. Reconcile each confirmed merge with the project's existing record after QA and ticket read-back. Keep the retro due through cleanup, interruption or a missing receipt. A dismissed finding and an explicit no-change retro are valid, separate outcomes. Carry unresolved IDs into the existing daily handoff.

**Retro signal.** Late ticket changes, obsolete reviews, CI disagreement, rejected closing keywords, missing QA receipts, time to retro and work reopened after merge.

**Exit test.** Replay a push while review is pending, an offline provider, a late comment, a duplicate webhook and a merged PR with a dirty checkout. Each transition remains attributable to its source. No automatic merge, deletion or second paid review occurs.

### v3.17 · Reuse a dedicated lane and scope the next handoff

The first [standalone handoff](../factory.md#reuse-a-dedicated-lane) moves
into this release. Start with one approved linked directory, a verified merge,
a fresh branch and one queued independent goal. Retain the original branch and
receipt. Leave managed lifecycle decisions with their controller. A failed
preparation must preserve files, hold the claim and prevent a second launch.
Shared capacity planning and automated recovery across lanes remain follow-up work.

Further context goals

1. Inventory guidance by canonical path and content hash. Resolve aliases and forwarding files. Match the declared task kind, changed paths and project mappings. Present relevant references before loading text. Preserve mandatory instructions and surface conflicts.
2. Scope lessons by subsystem, task kind, file pattern and role. Default to at most two applicable optional lessons and 512 UTF-8 bytes total. Show included and omitted items with reasons. The operator can inspect full history locally.
3. Compare actual transmitted brief sizes with the existing baseline. Record provider-reported usage only when explicitly available. Missing usage remains unknown. A reviewer receives acceptance and evidence without the builder's opinions or a prior verdict.

**Retro signal.** Irrelevant guidance, missed required guidance, repeated clarification, bytes sent and human corrections attributable to missing context.

**Exit test.** A ledger lesson appears once in a matching task, never in unrelated help or another clone. Retiring it removes it from the next brief. Mandatory guidance survives a full optional budget. An unchanged prompt never causes a fresh paid dispatch on refresh.

### v3.18 · Reuse one lane across related or independent tasks

1. [Reset or park](../factory.md#choose-one-transition) after verifying every task in a stack. Preserve branches, files, the project database and history. Use the existing queue only for standalone work.
2. Pin parent commits, switch back to saved tasks and keep handoffs independent from model dispatch. Require explicit approval of Git-only evidence outside GitHub.
3. Leave managed projects in control. Support an optional request and receipt interface that rejects ambiguous retries.

**Retro signal.** Count prevented duplicate dispatches, stale parents, rejected closeouts and avoidable setup work.

**Exit test.** Stack a selected goal, return to the original task, preserve both histories and hold an incomplete stack. Park a completed lane without taking a goal, then reuse the directory. Verify no agent dispatch for manual transitions.

### v3.19 · Managed external worktrees

1. Observe the registered external pool and exclude primary checkouts, numbered slots and workers. Require approval of the local controller, profile and worktree identities.
2. Consume one owner snapshot per decision. Reuse the existing ticket, CI, attested gate, QA and retro checks. Pass the selected operation and exact head to the [managed bridge](../factory.md#automatic-agent-grid-handoffs).
3. Reconcile actual Git state before reporting completion. Retain unconfirmed requests for owner inspection.

**Exit test.** Reuse external lane 4 without touching slot 4. Park and resume from the verified base, refuse duplicate closeout, block changed evidence and recover from an interrupted preparation without a second call.

### v3.20 · Coordinate overlapping lanes and shared resources

1. Record declared path ownership, ports, database reservations and exclusive tools where the project exposes them. Compare predicted overlap at assignment and observed overlap after edits. Unknown dependencies remain visible. Require a decision for shared schemas and incompatible resource reservations.
2. Keep the current slot cap and per-worktree locks. Query an external controller instead of claiming its resources locally. Reconcile a surviving worker before freeing a slot. Check provisioning outcomes and required files even when a custom hook exits zero.
3. Define safe resume at every paid step. Preserve a completed check when fingerprints match. Preserve human edits after interruption. Never reassign a dirty lane or silently rerun an ambiguous action.

**Retro signal.** Wait time by resource, overlapping changes, duplicate goals, port conflicts, blocked provisioning and avoidable rework.

**Exit test.** Run a three-lane barrier fixture with two slots, a failed provisioner, two writers on the same file, a killed coordinator and a surviving child. Verify one claim per goal, no double start and no auto-cleanup of modified work.

### v3.21 · Evaluate the improvements

1. Add a weekly view on demand, grouped by confirmed cause and intervention. Respect a project's required review cadence, owner and timezone. Reuse existing summaries and surface gaps in coverage. Include examples that contradict the current recommendation. Surface successful recoveries and reusable practices alongside defects.
2. Compare similar tasks before and after a change. Show counts, denominators, missing observations and changes in environment. Require an owner decision to keep, revise, narrow or retire each trial.
3. Add optional transfer exercises for the developer. Record independent completion separately from a self-reported recall grade. Convert repeatable problems into test cases wherever possible. Keep operational changes in reviewed code or explicit versioned policies.
4. Offer a redacted, operator-reviewed export of a reusable rule or regression fixture. No raw project evidence or automatic cross-project transfer.

**Retro signal.** Recurrence after exposure, false positives, time saved or added, repeated review findings, learner transfer and prompts avoided.

**Exit test.** A trial with insufficient follow-up says so. A harmful intervention can be rolled back without erasing its history. A repeat incident remains visible after the original ticket closes.

### v4.0 · Make the terminal the common control surface

Bring together lane state, blockers, next safe actions, evidence and pending retrospectives. Reuse the same queries in the terminal UI, CLI JSON and optional editor integration. Preserve current keys and separate paid actions from navigation. Document what each provider can and cannot verify.

**Release gate.** Run the same benchmark with a single subscription, manual tools, a managed project and an offline provider. Require zero duplicate side effects, stale approvals presented as current, cross-project disclosures and unsolicited model calls in the benchmark. Show measured friction and recurrence against the baseline before claiming improvement.

## Release discipline

- Deliver small reversible changes, each with a failing fixture first, implementation, targeted tests and a terminal walkthrough. Test SQLite upgrades and the previous executable against upgraded state before relying on rollback.
- Use disposable clones, isolated tmux, explicit stubs and no real accounts for automated tests. Run syntax, installer, full Bats and platform CI for a release. Inspect both main and tag results. A disagreement stays open.
- For any public change update the README, factory guide, CLI help, board help, examples and tap smoke test where applicable. Publish only with explicit authorization and verify the installed artifact.
- Start a new retrospective when a release introduces a failure or a check disagrees. Record the owner, next experiment and evidence needed to close it. A passing rerun alone does not prove the cause was removed.
