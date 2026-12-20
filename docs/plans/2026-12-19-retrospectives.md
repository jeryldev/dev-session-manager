# Retrospectives for tasks, developers and DSM

**Design proposal · December 19, 2026 · First milestone of the [roadmap](2026-12-19-agentic-factory-roadmap.md)**

A retrospective should turn a specific observation into a reversible improvement. The most valuable result can be removing an unnecessary check, narrowing a noisy rule or deciding there is too little evidence to change anything.

## Start with the installed version

The following commands **work in v3.14.0**. Run them in the checkout you want to inspect.

```sh
dev factory retro
dev factory retro --json
dev factory status
dev factory timeline
dev factory lessons
dev factory practice
```

The first two read the clone's recorded check and lesson history. Status and timeline need a task to be useful. The timeline records supervised attempts. Practice offers a due exercise. For a concrete observation on the current task, use `learn` with an exercise, inspect it and decide separately whether to promote it. See [Turn a mistake into practice](../factory.md#turn-a-mistake-into-practice).

| Current behavior | Consequence | First change |
|---|---|---|
| `retrospective()` groups completed checks by name and task | Same name can cover different commands or an intentional red test | Preserve the legacy report and add a separate classified view |
| Check records have a signature, starting head, dirty marker, start time and exit | No duration or reason for an exit. A dirty marker cannot establish exact edits | Add purpose, end time and revision references for new observations |
| Execution rows already record step, state, runner, revision and recipe | A review request or interrupted builder is invisible in the check totals | Join existing records by task and attempt without copying transcripts |
| Every promoted lesson enters every rendered project brief | Optional advice grows unrelated prompts | Add narrow applicability and record actual inclusion on dispatch |
| Practice has a due date and streak | Recall does not establish independent performance | Offer an unseen transfer exercise and record the result separately |
| Work outside DSM is absent | A quiet report can mean no data | Show coverage. Accept explicitly linked external receipts later |

An empty report should say **No recorded evidence for this scope** and explain how to capture the next example. Never display a perfect success rate for zero observations.

## Three learning loops

| Question | Example | Best output | How to know it worked |
|---|---|---|---|
| What failed in the product? | A month-end export lost the last day | Regression or property test owned by the repo | The test fails on the old behavior, passes on the fix and catches a deliberate boundary mutation |
| What failed in the process? | DSM treated a different test command as a recovery | DSM fixture, workflow change or local guard | Replay the same event sequence against old and new behavior. Count false alarms and missed failures |
| What should the developer practice? | A date boundary was difficult to reason about | Optional prediction and a fresh example | The learner solves a different boundary unaided, then explains the invariant |

An incident can yield several distinct lessons. Give each lesson one primary destination and link back to the observation. Count one incident. A learner can practice without putting anything into an agent brief. A confirmed deterministic check can replace the corresponding reminder.

### One retro per merge

During onboarding, show who owns merge detection, retro completion, reminders, metrics and weekly decisions. Allow separate owners for each. Discover from approved configuration and existing integration declarations. A filename is a lead, never permission to read a private directory or run a script. Unknown ownership leaves automation off. Reconfirm a changed source or writer. A project with no controller can use a local, explicit close-out.

| Stage | Existing project workflow | DSM in a standalone project |
|---|---|---|
| Confirmed merge | Controller records a due item. DSM reads the approved receipt | Accept a verified merge reference, or keep an offline completion labeled local |
| Close-out | Controller finishes QA and ticket read-back, then reviews this PR. DSM shows the missing step if the controller stops | Show a compact review with evidence and proposed destinations. Record a decision or leave due |
| Next session | Use the project's pending items and handoff, including blocked evidence | Rebuild the view from local records. Resume the same item |
| Weekly review | Read the existing review period, decisions and metrics. Defer to its reminder | Group completed retros, show outstanding coverage separately and offer a local review |
| Next similar task | Query applicable checks and existing instructions first | Apply approved guidance once. Show what was omitted, retired or superseded |

**Identity and reconciliation.** The stable key is provider, canonical repository ID and PR number. Keep the merge commit and merge time as evidence. Keep review base, head, run and attempt distinct from the merge commit. A squash merge can have a new hash. A ticket, filename, lane, task ID or matching title cannot prove a retro belongs to a particular PR.

1. Read a bounded, approved snapshot. Normalize each valid row to the key, state, source version and safe evidence references. Preserve the distinction between a source observation time and the actual merge time. Ignore comments and non-PR entries for PR counts. Report malformed records and missing links separately.
2. Compare with confirmed merges for the same author, repository and period when available. Show **coverage unknown** when that comparison is unavailable. A queue alone cannot prove every merge was captured. A PR still in the merge queue is ineligible.
3. A merged PR with no entry is **missing capture**. An open entry is **due**. Conflicting states, a completion without supporting evidence or a mismatched identity are **needs reconciliation**. An explicit decision linked to that PR is **reviewed**, including a supported “nothing new.” A later regression reopens the lesson for evaluation while preserving the original retro.
4. Require explicit membership when one document covers several PRs. A heading or ticket-level note covering an earlier change cannot complete a later one. A pointer can identify an artifact for the owner to inspect. Never crawl through its links. Deduplicate replayed receipts and retain disagreements for the owner. Only the source owner changes completion state.
5. After interruption, re-read the source version before resuming. If another tool completed the retro, show the result. Never start a second run. Preserve work through worktree removal using the owning store. Keep raw evidence in its existing location. Flag expiring evidence before cleanup.

**What gets reviewed.** Look at the test specification, intended failure, lane report, original review rounds, dismissals, CI and queue outcomes, corrections and open questions. Prefer attested findings over second-hand summaries. Mark unavailable rounds missing. Include repeated lower-severity findings and escalations even when the final verdict was green. Unknowns requiring investigation stay open. Record the reference, the confirmed observation, what changed or why nothing should change, and the next proof.

**One destination per lesson.** A repeatable failure goes to an existing check or a proposed check ticket. A verified fact updates the canonical knowledge note with source and verification date. A product choice belongs in the decision register. A durable working preference gets one scoped feedback entry. A duplicate or unsupported suggestion gets an explicit no-change reason or an open question. Never copy all five into a prompt. Link an optional learning exercise separately.

**Cadence.** A project can require immediate review on every merge, an end-of-day handoff and a Sunday evening review of Monday through Sunday with a Monday catch-up. Use the configured local timezone and ISO week-year, carry late Sunday outcomes into the same period and version a reopened review. The daily handoff carries unresolved IDs, current gates, waiting reasons and next actions. Weekly review never substitutes for an individual retro. Reuse the existing reminder when present.

**Promotion example.** If the project uses this rule, two distinct completed retros in the same week confirming the same class justify a check-ticket proposal. Three justify a checklist proposal as well. Count each PR once per class, regardless of retries or review rounds. Link to an existing check or open ticket before proposing another. Require review of the exact change. Prune stale advice, select the next experiment and name its rollback condition. Team or cycle reports use the same reviewed numbers with separate approval for distribution.

### When the loop runs

| Moment | What DSM does locally | What the operator sees |
|---|---|---|
| Before dispatch | Resolve relevant rules and current experiments. Check whether a run already exists | A preview of the guidance and why each item applies |
| At check or review completion | Persist a result, including whether the check was intentionally red | Normal status. No separate prompt on success |
| On a blocker, cancellation or interruption | Preserve evidence and the next safe action. Mark missing outcomes unknown | One actionable row, even after restarting tmux |
| On a verified fix | Show what changed between attempts. Ask for confirmation only if a classification matters | An optional short retro entry. The worker slot is already free |
| At merge or release | Reconcile the upstream revision, per-merge obligation and any later regressions when approved receipts are available | A due item or an existing decision, with a separate release outcome |
| On demand at week end | Summarize recurring issues, evidence gaps, successful interventions and costly false positives | Up to three decisions ranked by impact and recurrence. No scheduled model call |

A local review verdict is one event. A ticket can still be open, a PR unmerged or a deployment unverified. These states must remain independent.

## Operator experience

**Proposed board** · Prefix + F, then **L**. The sample is illustrative.

```text
LEARNING    This task  /  This clone  /  DSM operations
2 decisions     1 trial waiting for evidence     1 exercise due

!  Conflicting Ubuntu checks             release verification
   main failed during setup   ·   tag passed   ·   same commit
   Cause unknown. Compare the two job receipts.

?  Daily totals differ at month end      2 distinct tasks
   One confirmed boundary error. One unclassified failure.
   Compare examples before suggesting a shared rule.

✓  No duplicate review after resume      6 eligible resumes
   Trial active. Inspect which calls were actually skipped.

Enter evidence    c classify    p propose    s snooze    Esc back
```

The first view is read-only. Later actions open a preview of the affected tasks, scope, exact diff or text, approval needed and rollback. On narrow screens use one scrollable detail pane. Keep task identity stable after a tab reorder. On a closed grid, use the CLI in the clone. Show due exercises only when requested or in the learning view.

**Proposed CLI contract** · All commands in this block are future work. Keep the current `retro` and `retro --json` compatible.

```sh
dev factory retro --task 42 --json
dev factory retro --since 7d --scope project
dev factory retro --scope dsm
dev factory check --intent reproduce totals
dev factory retro classify check:57 --as expected-red --reason 'Missing final reporting day'
dev factory retro propose --from check:57 --kind regression-test
dev factory retro inspect 8
dev factory retro approve 8 --revision 2
dev factory retro dismiss 8 --reason 'Covered by existing test'
dev factory retro evaluate 8
```

Approve and dismiss are alternatives. A proposal ID identifies a local plan. A revision number guards against stale approvals. Approving a candidate test authorizes recording the decision. Editing code, exercising a provider, filing a ticket or publishing still follows its own permissions. A second read, board redraw or replay never performs any of those actions.

### One-minute manual retro

Keep only the fields the developer must supply. Pre-fill everything supported by evidence.

1. **Expected outcome.** What should have happened? Reuse the acceptance criterion if accurate.
2. **Observed result.** Which check, review, user correction or release demonstrates the gap?
3. **Cause.** What did we establish? Keep a hypothesis separate from a verified mechanism.
4. **Smallest prevention.** Would a test, existing rule, narrower prompt, tool fix or practice exercise prevent it? Is an equivalent already present?
5. **Next proof.** Who owns it, what will be compared and when should the change be reversed?

For optional reflection offer **Skip**. For a required retro offer **Resume later**, which leaves it due. Allow a positive observation such as a successful recovery that saved a second paid review. Never fabricate an explanation to fill an empty field.

## Classification and recovery

1. Keep a source observation stable. Group by clone, task, check name, argument digest and relevant environment where known. Group external checks by provider, repository, workflow, trigger, job, target and revision. Preserve each attempt individually.
2. Record intent before executing a reproducer. A nonzero exit is an observation. Confirm the expected failure mechanism explicitly or through an approved assertion identifier. A missing test runner, cancelled job or unexpected exception does not prove the bug. An intended red that passes is an unexpected pass.
3. Separate confirmed product defects, expected red, execution or setup failure, review findings, policy blocks, interruptions, conflicting evidence, user corrections and unknowns. A flaky classification requires comparable runs and supporting evidence. A pass on another trigger alone is insufficient.
4. A later successful, comparable check on the same task can be a recovery after a fix. Record both revisions and keep a historical transition distinct from current readiness. A changed command, incompatible environment, invalidated run or absent result cannot close a previous failure. A planned red followed by green counts toward verified reproduction only.
5. Collapse retries for incidence by task. Count every attempt for time and cost. Suggest reviewing a common cause after two distinct tasks with matching symptom and context. Require human confirmation to merge causes. A single verified critical failure can justify a regression test immediately.
6. Keep a link to contradictory evidence. A reopened failure updates the existing case and flags any affected intervention for review. A dismissed case returns only when new evidence changes the decision.

**Example.** Three failures of a check on one lane represent three attempts and at most one affected task. A second lane failing the same check because its database is down does not establish a recurring code defect. Show two distinct observations until the cause is established.

## Change control

```text
observed → classified → proposed → approved → applied → evaluated
                ↓           ↓           ↓          ↓          ↓
              unknown    dismissed   superseded   reverted   keep / narrow / retire
```

- Save evidence first. Separate source facts, operator classifications and proposed actions. Never let untrusted log or review text become an instruction automatically.
- Prefer, in order, an existing solution, a deterministic regression test, a scoped check, a short guidance change and an optional exercise. A process defect may require a DSM source change. Use the normal development and release workflow for that.
- Every proposal links to evidence, target, owner, expected benefit, applicability, version, side effects, rollback and evaluation window. Compare against current guidance and existing tests before creating another rule.
- A proposal with a changed scope, changed baseline or newer revision must be previewed again. A rule starts measuring exposure only after the applied revision is verified. Approval alone changes no outcome metric.
- Keep global changes opt-in and separate. Store project lessons in the originating clone. Only a reviewed, redacted rule or synthetic fixture may travel to another project. Never modify global agent instruction files, model weights or task history automatically.
- If an intervention starts blocking valid work, disable that version immediately, keep its observations and restore the last reviewed version. Retiring guidance changes future briefs only. Reverting a code change requires a reviewed patch.

## Storage and integration

Extend the current per-clone SQLite store. Preserve the existing tasks, checks, execution, deliveries, notes and lessons tables as the source of truth. Add only the facts that cannot be reconstructed. Names below are proposed.

| New relation | Minimum fields and constraints | Purpose |
|---|---|---|
| `check_context` | Unique check ID, intent, revision before and after, environment key, end time, optional execution ID | Distinguish expected red, capture duration and avoid double-counting a scheduler check |
| `external_results` | Provider, repo ID, run, attempt, job, event, head, state, observed time, optional task ID, safe reference | Unique source identity. A release observation may have no local task |
| `merge_receipts` | Repo and PR key, merge revision, source version, owner, observed time, merge time if known, outcome reference | For managed projects derive the view from approved receipts. Persist only optional versioned pointers. Standalone projects can record local decisions against the key |
| `retro_cases` and `case_sources` | Case ID, category, severity, cause status, short reason, actor, version, source type and ID | Link several observations without counting a recurring symptom as a confirmed cause |
| `interventions` and `decisions` | Stable proposal ID, revision, case IDs, scope, type, decision, owner, baseline, applied reference, rollback, timestamp | Append decision history. Compare-and-set the expected version in one short transaction |
| `lesson_scope` | Lesson ID, task kind, path pattern, role, version and optional review date | Reuse existing lessons and retirement. Preserve unscoped legacy behavior during migration, show a preview before narrowing |
| `exposures` | Unique task, intervention version, attempt and use type. Include bytes or reported tokens when available | Distinguish eligible, shown, delivered, applied and skipped. A preview is never a delivery |
| `exercise_attempts` | Lesson ID, variant, date, outcome, assistance level | Separate practicing an old answer from solving a new case |

**Migration.** Create tables on an explicit write under a serialized transaction. Reads of empty or old stores return partial coverage without mutating data. Existing checks get unknown intent and timing. Preserve legacy output until a caller selects the new report. Version the new JSON format. Index source keys, task IDs and intervention versions. Keep locks short and outside subprocess calls. Back up a fixture before upgrading and rehearse rollback. A previous executable must still read the original tables.

**Boundaries.** Store no raw transcripts, environment dumps, command lines, credentials, source diffs or copied ticket threads in the retro tables. Keep artifact links local and deliberate. Strip query parameters from imported URLs and reject non-allowlisted schemes. Never follow evidence references on refresh. Show missing or deleted evidence explicitly. Deletion should remove associated free text and links while marking affected aggregates incomplete. Never scan other clones for a project report. A DSM-wide report should require explicit scope and combine only sanitized operational counts from selected stores.

**Costs.** Local SQL, Git, rule matching, classification by known states and rendering require no model calls. External polling and local test execution still have runtime costs. Any optional synthesis must display exactly what would leave the machine, require separate consent and cache by evidence and prompt revision. Default to zero such calls. No seller-specific token estimates from bytes. A cached result cannot substitute for new evidence.

## Implementation sequence

Each slice starts with the named failing behavior and ends with a terminal walkthrough in a disposable checkout. Slices 0–3 form the minimum release. Do not hold them for remote integrations.

| Order | Work in the existing single-file CLI | Required proof |
|---|---|---|
| 0 | Define the owner map and read-only reconciliation function using synthetic local receipts only | Two PRs share a plan. Only the earlier one has a retro. Replay twice, change the source mid-read, omit an attestation and mix comments into the queue. No invented completion or second writer |
| 1 | Add fixtures for misleading recoveries, interrupted checks, an empty store and a historical task. Extend `retrospective()` with read-only `--task` using existing rows. Report command changes, missing evidence and links to attempts | Reproduce the pilot. Different commands never appear as one recovery in the new view. Legacy JSON remains unchanged |
| 2 | Extend `database()`, `run_check()` and `advance()` for intent, finish time, revision and source links. Save incomplete state before starting external work | Kill a check midway. Resume without fabricating a result. Verify one observation per check across scheduler and CLI |
| 3 | Add explicit classification and read-only board **L** using the same query. Include a compact decision line in status when warranted | Separate expected red, setup error and unexpected pass. Reorder tabs, change tasks and cancel. No wrong-task writes or paid calls |
| 4 | Add local proposals, deduplication and versioned decisions. Connect approved exercises to `learning()`. Keep legacy `learn`, `promote` and `retire` available | Two simultaneous approvals create a single intervention. Stale approval fails. No new lesson enters a brief without explicit promotion |
| 5 | Add relevance selection to `render()` and exposure receipts to actual sends and builds. Preserve reviewer independence | Wrong-scope and retired lessons disappear. Preview changes no counters. Retrying an unchanged send records no extra delivery |
| 6 | Add read-only CI and existing controller receipt adapters behind explicit setup | Replay two events for the same commit, conflicting jobs, redactions, late changes and offline mode. No remote write, review or second queue |
| 7 | Add scoped comparisons, transfer exercises and the weekly summary | Run matched trials, show the denominator and missing data, catch a counterexample and roll back one intervention |

**Test files.** Extend `tests/factory.bats` for compatibility, `tests/execution.bats` for attempts and interruption, `tests/workflow.bats` for dispatch, and `tests/board.bats` for the real terminal. Add `tests/retro.bats` for the classification matrix and migrations. Use fake tools, fixture receipts and isolated Git and tmux. Include malformed imports, duplicate IDs, concurrent decisions, a stale checkout and unauthorized cross-project reads.

**Definition of done for the first release.** A developer can explain one failed task from stored evidence, identify whether it needed a fix, and leave a classification in under a minute. A developer who has no evidence sees that limitation. Refreshes make zero provider calls. No historical classification changes a workflow verdict.
