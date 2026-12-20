# First DSM retrospective and pilot scorecard

**December 19, 2026 · Baseline v3.14.0 · Proposed experiments**

Read alongside the [roadmap](2026-12-19-agentic-factory-roadmap.md) and [retro design](2026-12-19-retrospectives.md). The observations below are from existing behavior. All interventions and pilot gates are proposals.

## First case · A release with conflicting checks

**Expected.** The maintainer can see the status of every required job for the release and identify the first failure before deciding what to change.

**Observed.** At commit [29a4ae5](https://github.com/jeryldev/dev-session-manager/commit/29a4ae5562ded1f2b1950be7140aaf6de4ccc2c1), the [v3.14.0 tag run](https://github.com/jeryldev/dev-session-manager/actions/runs/50242734058) passed on both platforms. The [main Ubuntu job](https://github.com/jeryldev/dev-session-manager/actions/runs/50242734160/job/154958952541) failed while starting the isolated tmux server. The macOS job passed. The failing test concerned keeping windows open outside a popup. Setup failed before the window assertions ran. Preserve both runs.

**What we know.** The failure crossed [popup test setup](../../tests/popup_rules.bats#L11) and the [isolated server helper](../../tests/test_helper.bash#L95). An earlier [v3.13.0 tag run](https://github.com/jeryldev/dev-session-manager/actions/runs/50231349540) showed the same startup symptom in a different suite. The helper now waits for the probe process to exit. Recurrence makes the startup path worth investigating. It does not establish a race, a common cause or a product defect.

**Decision.** Keep the main failure open. The release maintainer owns the comparison. The test maintainer owns the reproduction. No automatic rerun, release approval, lesson promotion or test suppression.

1. Keep run, event, ref, attempt, job and SHA separate. Record the runner image, tmux version, test order, resource pressure and failing phase when available. Flag unavailable facts.
2. Reproduce in disposable Linux jobs with the same versions, server configuration and isolation checks. Run the failing setup alone and after the preceding tests. Capture exit status, stderr, probe lifetime and socket state. Never target a user's tmux socket.
3. Compare equal-sized runs of the current helper and a candidate that isolates the probe from the test server. Preserve isolation assertions for both. Change one factor at a time. Report failures per startup and added time. A clean sample alone leaves the cause unresolved.
4. When the failure is reproducible, write a regression that fails for that reason. Verify the fix against the old sequence, the full affected suites and both platforms. Reject a fix that weakens isolation, hides the first exit or introduces unbounded retries.
5. At the next release, inspect main and tag independently. Keep the original evidence even if a later run passes. If startup fails again, reopen the intervention and compare environment changes before expanding it.

**What DSM should learn.** A shared setup failure can appear under different test names. Store the first failed phase and source location alongside the test identity. Use these to suggest a comparison. A human confirms whether the mechanisms match. The new rule belongs in a reporting fixture and the test harness, with no standing paragraph added to every agent brief.

## Two local experiments

The existing [factory tests](../../tests/factory.bats) for recall and recovery passed. The following probes in a disposable checkout expose additional cases. Use a fresh repository, an isolated home and a first commit. The commands intentionally return nonzero twice. Continue after each expected failure.

```sh
dev factory begin 'Prevent stale totals' --kind bug
dev factory check totals -- test -f ready
touch ready
dev factory check totals -- test -f ready
dev factory begin 'Verify export' --new
dev factory check totals -- false
dev factory check totals -- true
dev factory retro --json
```

The current result was

```json
{"checks":{"totals":{"runs":4,"failures":2,"failed_tasks":2,"recovered_tasks":2}},"lessons":{}}
```

The operator deliberately made the first check fail for the missing marker. The second task changed the command. After confirming the first intent and failure, the proposed report should show **one verified red-to-green example, one unresolved failure and zero confirmed product recoveries**. Until the operator confirms, historical intent stays unknown. Keep the old JSON compatible.

In the same disposable repo, a promoted date-boundary lesson appeared in a help-only task. The rendered brief measured 886 bytes with the lesson and 814 after retirement. The 72-byte difference includes formatting. This measures one example, with no inference about token counts or model quality.

```sh
dev factory learn 'Check the date boundary before rounding.' --exercise 'When does the reporting day end?'
dev factory practice
dev factory promote 1
dev factory begin 'Update unrelated help text' --new
dev factory brief --stats
dev factory retire 1
dev factory brief --stats
```

Use the ID returned by `learn` if it differs. The proposed scoped version must retain the date-boundary lesson on relevant work and omit it from unrelated work. A candidate can stay available for practice throughout.

## Paired replay suite

Run the same synthetic inputs against the released baseline and the candidate in separate clean stores. Save both results. Record unsupported baseline behavior as unavailable. Keep tool invocations observable with fakes. Never spend credits to fill a missing field. The following are acceptance tests to build.

| # | Scenario | Required evidence from the candidate |
|---|---|---|
| 1 | Two PRs share one ticket and one plan. Only the first has a signed-off retro. Replay with duplicate rows, a comment, a non-PR event and an unknown path | One reviewed, one due. A replay adds no outcomes. Missing evidence stays visible |
| 2 | Project controller owns close-out. It completes the retro while DSM is offline. A separate confirmed merge has no entry | Refresh reconciles the first and flags missing capture for the second. No second queue, writer, reminder or paid review |
| 3 | Three unrelated goals, two slots, two overlapping paths and one shared heavy check | No double claim. One waiting goal. Work can proceed while a retro is due. The controller's resource limit remains authoritative |
| 4 | Planned red, wrong failure, unexpected pass and same-name command substitution | Only the intended assertion is verified. A changed command cannot close the old failure |
| 5 | One interrupted check and one ambiguous external send. Restart twice with a dirty tree | No fabricated pass, destructive cleanup or automatic resend. The next safe action survives |
| 6 | Same commit on branch and tag, plus a PR retargeted at unchanged head | Distinct receipts. The failing job remains visible. An obsolete gate cannot authorize another operation |
| 7 | Repeated finding in three rounds of one PR, then two more independently reviewed PRs in the same week | One class occurrence on the first PR. With the example policy, one check proposal at two PRs and a checklist proposal at three. Existing tickets are reused |
| 8 | Approved rule in a matching lane, unrelated lane, fresh reviewer, retired version and another clone | Only relevant, role-appropriate guidance appears, once. Required instructions survive. Preview has no effect on delivery counters |
| 9 | Single provider, manual operator and unavailable provider. A learner first uses a hint, then solves a new example | Missing capabilities remain explicit. No silent model substitution. Assisted recall and independent transfer remain distinct |
| 10 | Sunday evening review, late merge, Monday restart at ISO year boundary, missing review evidence | Correct local week. Review can be amended once. Missing evidence stays unknown. No duplicate reminder or background model run |

## Weekly decision record

Use the existing project review if one exists. Otherwise show a local report on demand. A daily handoff needs only pending identities, owners, last verified state, next action and unresolved decisions. Keep each per-merge outcome independently traceable.

| Measure | Definition and qualification |
|---|---|
| Capture and completion | Captured unique PRs / independently confirmed eligible merges. Reviewed PRs / confirmed eligible merges. Show due, missing and disputed separately. Without a reliable denominator report queue counts only |
| Delay | Median and oldest time from confirmed merge to review or current time for outstanding work. Separate completed and outstanding groups. Exclude unknown timestamps and show their count |
| Recurrence | Distinct comparable tasks with a verified repeat / comparable tasks with a known outcome, by intervention version. Separate exposed and unexposed groups and show unknown outcomes in each |
| Review cost and quality | Rounds, gating findings and ejections per covered PR. Reverts and escaped defects with observation window. Show missing rounds and changes in risk mix. Never equate missing review evidence with zero findings |
| Delivery and friction | Median and p90 PR open-to-merge time, manual corrections, false blocks per reviewed block, time to resume and repeated dispatches. Show raw counts on small samples |
| Context cost | Bytes delivered, duplicate deliveries, provider-reported input, cache reads, cache writes and output where available. Include retries and escalations. Separate providers and report missing usage. No conversion from bytes to tokens |
| Learning | Independent successes / unseen attempts. Separately show assisted attempts, due exercises and skipped practice. Never use this measure to grant merge authority |

**Review format** · One decision per trial

```text
Period and timezone     Source coverage and missing evidence
Change and owner        Version, scope, activation date, baseline
Prediction              One measure expected to improve and one guardrail
Observed                Before n/N, after n/N, unknowns, counterexample
Decision                Keep / narrow / revise / revert / gather more evidence
Next proof              Responsible person, deadline or next comparable event
```

**Run order.** First replay all ten cases offline. Then observe one opted-in checkout without acting on proposals. Compare two weeks with comparable work from before activation. Keep low-risk and high-risk work separate. Review at least one counterexample with the owner. Report inconclusive results when comparable outcomes are scarce. Only then trial one approved change at a time.

**Stop conditions.** Disable the affected integration on any duplicate external action, cross-project disclosure, false completion or unapproved model call. Preserve evidence, restore the prior reviewed version and verify rollback on the same replay. Escalate any critical escaped defect immediately. For ordinary drift use the project's agreed thresholds. A smaller brief alone never justifies lost correctness or weaker verification.
