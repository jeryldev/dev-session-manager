#!/usr/bin/env bats
# No credentials, network, live grid, ticket writes or paid reviews.
setup() {
    load test_helper
    isolate_tmux
    isolate_git
    DEV="$PROJECT_ROOT/dev.zsh"
    ROOT="$(make_repo app)"
    cd "$ROOT"
    git remote add origin git@github.com:Org/App.git
    git switch -qc topic
    export HEAD_SHA="$(git rev-parse HEAD)" BASE_SHA="$(printf 'b%.0s' {1..40})" MERGE_SHA="$(printf 'c%.0s' {1..40})"
    export RECEIPT="$HOME/receipt.json" NOW="$(date +%s)"
    export GH_BIN="$BATS_TEST_TMPDIR/stub-bin/gh"
    cat > "$GH_BIN" <<'SH'
#!/bin/sh
echo "$@" >> "$HOME/calls"
case "$*" in
 "api --hostname github.com --method GET repos/org/app/pulls/7") cat "$HOME/pr" ;;
 "api --hostname github.com --method GET repos/org/app/actions/runs?head_sha="*) cat "$HOME/runs" ;;
 *) exit 33 ;;
esac
SH
    chmod +x "$GH_BIN"
    cat > "$HOME/pr" <<JSON
{"number":7,"state":"open","merged":false,"merged_at":null,"merge_commit_sha":"$MERGE_SHA",
 "head":{"ref":"topic","sha":"$HEAD_SHA","repo":{"full_name":"Org/App"}},
 "base":{"ref":"main","sha":"$BASE_SHA","repo":{"full_name":"Org/App"}},"body":"PRIVATE_PR_BODY"}
JSON
    cat > "$HOME/runs" <<JSON
{"total_count":2,"workflow_runs":[
 {"id":77,"pull_requests":[{"number":7}],"head_branch":"topic","head_sha":"$HEAD_SHA","event":"pull_request","run_attempt":2,"conclusion":"success","status":"completed"},
 {"id":78,"head_branch":"v1","head_sha":"$HEAD_SHA","event":"push","run_attempt":1,"conclusion":"failure","status":"completed"}]}
JSON
    cat > "$RECEIPT" <<JSON
{"version":1,"repository":"org/app","pr":7,"head":"$HEAD_SHA","base":"main","base_sha":"$BASE_SHA",
 "source":"controller","observed_at":$((NOW-30)),"policy":"rules-1",
 "ticket":{"id":"T-8","state":"open","revision":"r2","comment":"c1","seen":{"revision":"r2","comment":"c1"},"readback":"merge","questions":false,"scope":true},
 "ci":[{"run":77,"attempt":2,"checks":{"unit":"success"}}],
 "review":{"state":"approved","gate":"passed","receipt":"review-9","round":2,"limit":4}}
JSON
}
teardown() { teardown_tmux; }
factory() { run zsh "$DEV" factory "$@"; }
refresh() { zsh "$DEV" factory follow 7 --refresh --json; }
import_snapshot() { zsh "$DEV" factory follow 7 --import "$RECEIPT" --json; }
change() {
    python3 - "$1" "$2" <<'PY'
import json,sys,os
p=sys.argv[1]
d=json.load(open(p))
exec(sys.argv[2])
with open(p,"w") as f:json.dump(d,f)
PY
}
merged() {
    change "$HOME/pr" 'd.update(state="closed",merged=True,merged_at="2026-01-01T00:00:00Z")'
    refresh
    change "$RECEIPT" 'd.update(merge=os.environ["MERGE_SHA"],qa={"state":"posted","receipt":"comment-123","environment":"staging"});d["ticket"].update(state="closed",readback="closed")'
}

@test "following is explicit, keeps tag and PR attempts separate and never adds a task or prompt" {
    factory follow --json
    [ "$status" -eq 0 ] && [ "$output" = "[]" ]
    [ ! -e "$HOME/calls" ]
    [ ! -d "$XDG_STATE_HOME/dev-session-manager/factory" ]
    refresh
    import_snapshot
    factory follow 7 --json
    [ "$status" -eq 0 ]
    printf %s "$output" | python3 -c '
import sys,json
r,=json.load(sys.stdin)
assert r["merge"] is None and len(r["runs"])==2 and r["ci"]=="passed" and r["review"]=="approved",r
assert r["ticket"]=="T-8" and not r["holds"]'
    [ "$(wc -l <"$HOME/calls")" -eq 2 ]
    ! grep -r -a -q PRIVATE_PR_BODY "$XDG_STATE_HOME"
    factory status --json
    [[ "$output" == *'"task": null'* ]]
}
@test "retarget, new head, obsolete CI attempt and queued work cannot reuse a green verdict" {
    refresh
    import_snapshot
    change "$HOME/runs" 'd["workflow_runs"][0]["run_attempt"]=3'
    run refresh
    [[ "$output" == *'"ci": "stale"'* ]]
    change "$HOME/pr" 'd["base"]["ref"]="release"'
    run refresh
    [[ "$output" == *'"review": "stale"'* ]]
    run import_snapshot
    [ "$status" -ne 0 ]
    change "$HOME/pr" 'd["head"]["sha"]="a"*40'
    run refresh
    [[ "$output" == *'"review": "stale"'* ]]
    factory retro --merges --json
    [ "$status" -eq 0 ] && [[ "$output" == *'"merges": []'* ]]
}
@test "offline is visible and never overwrites a confirmed merge or fabricates coverage" {
    merged
    printf 'garbage' > "$HOME/pr"
    run refresh
    [ "$status" -ne 0 ]
    factory follow --json
    [[ "$output" == *'"freshness": "offline"'* && "$output" == *"$MERGE_SHA"* ]]
    factory retro --merges --json
    [[ "$output" == *'"coverage": "unknown"'* && "$output" == *'"retro": "missing capture"'* ]]
}
@test "late ticket comments and changed acceptance pause the close until acknowledged" {
    refresh
    import_snapshot
    change "$RECEIPT" 'd["observed_at"]+=1;d["ticket"].update(comment="c2",revision="r3",readback="pending")'
    run import_snapshot
    [[ "$output" == *"ticket read-back"* && "$output" == *'"reference": "bare"'* ]]
    change "$RECEIPT" 'd["observed_at"]+=1;d["ticket"].update(readback="merge",questions=True)'
    run import_snapshot
    [[ "$output" == *"unanswered"* && "$output" == *'"reference": "bare"'* ]]
}
@test "confirmed squash merges survive branch turnover, deduplicate and reconcile with the owner once" {
    merged
    import_snapshot
    factory retro --merges --json
    [[ "$output" == *"missing capture"* ]]
    change "$RECEIPT" 'd["observed_at"]+=1;d.update(retro={"state":"no-change","receipt":"decision-9"})'
    import_snapshot
    import_snapshot
    git switch -qc next
    touch dirty
    factory retro --merges --json
    printf %s "$output" | python3 -c '
import json,sys
r=json.load(sys.stdin)
m,=r["merges"]
assert m["retro"]=="no-change" and m["pr"]==7 and r["outstanding"]==[],r'
    [ -f dirty ]
    [ "$(wc -l <"$HOME/calls")" -eq 1 ]
    factory retro --json
    [ "$output" = '{"checks": {}, "lessons": {}}' ]
}
@test "receipt validation rejects foreign, ambiguous, old or incomplete evidence with no mutation" {
    merged
    import_snapshot
    cp "$RECEIPT" "$HOME/good"
    for bad in 'd.update(repository="evil/app")' 'd.update(pr=8)' 'd.update(merge="d"*40)' 'd.update(observed_at=1)' 'd.update(retro={"state":"reviewed"})' 'd.update(raw="secret")' 'd.update(policy="other")' 'd["ticket"].update(scope="false")'; do
        cp "$HOME/good" "$RECEIPT"
        change "$RECEIPT" "$bad"
        run import_snapshot
        [ "$status" -ne 0 ]
        [[ "$output" != *Traceback* ]]
    done
    factory retro --merges --json
    [[ "$output" == *"missing capture"* ]]
}
@test "controller review and QA stay independent from ticket closure and a retro decision" {
    merged
    change "$RECEIPT" 'd.update(qa={"state":"pending"},retro={"state":"dismissed","receipt":"decision-1"});d["ticket"]["readback"]="close"'
    run import_snapshot
    [[ "$output" == *"QA"* && "$output" == *"ticket read-back"* ]]
    factory retro --merges --json
    [[ "$output" == *'"outstanding": [7]'* ]]
    change "$RECEIPT" 'd["observed_at"]+=1;d.update(qa={"state":"not-applicable","receipt":"no-manual-steps"});d["ticket"]["readback"]="closed"'
    import_snapshot
    factory retro --merges --json
    [[ "$output" == *'"outstanding": []'* && "$output" == *'"retro": "dismissed"'* ]]
}
@test "a different origin cannot inherit receipts and a non-GitHub remote never invokes gh" {
    refresh
    git remote set-url origin https://github.com/other/app
    factory follow --json
    [ "$output" = '[]' ]
    git remote set-url origin https://github.com.evil.test/org/app.git
    run refresh
    [ "$status" -ne 0 ]
    [ "$(wc -l <"$HOME/calls")" -eq 2 ]
}


@test "branch and board expose compact stale evidence without putting receipts into prompts" {
    refresh
    import_snapshot
    zsh "$DEV" factory begin 'Keep old checks'
    factory brief
    [[ "$output" != *review-9* ]]
    git commit -qm advanced --allow-empty
    factory status --json
    [[ "$output" == *"local head changed"* && "$output" != *review-9* ]]
    run_grid "$ROOT"
    factory board --json
    [[ "$output" == *"local head changed"* && "$output" != *review-9* ]]
    [ "$(wc -l <"$HOME/calls")" -eq 2 ]
}

@test "a push run or a pull run for another PR never clears the required CI hold" {
    change "$HOME/runs" 'd["workflow_runs"][0].update(event="push")'
    refresh
    run import_snapshot
    [[ "$output" == *'"ci": "stale"'* ]]
    change "$HOME/runs" 'd["workflow_runs"][0].update(event="pull_request",pull_requests=[{"number":11}])'
    run refresh
    [[ "$output" == *'"ci": "stale"'* ]]
}

@test "identity-bound history keeps failed review rounds and ignores an exact replay" {
    refresh
    change "$RECEIPT" 'd["review"].update(state="changes",gate="failed")'
    import_snapshot
    import_snapshot
    change "$RECEIPT" 'd["observed_at"]+=2;d["review"].update(state="approved",gate="passed",round=3)'
    import_snapshot
    factory follow 7 --history --json
    [ "$status" -eq 0 ]
    printf %s "$output" | python3 -c '
import json,sys
assert [r["review"]["state"] for r in json.load(sys.stdin)]==["changes","approved"]'
}

@test "expired or malformed snapshots never clear required checks" {
    refresh
    change "$RECEIPT" 'd["observed_at"]-=3600'
    run import_snapshot
    [[ "$output" == *'"freshness": "stale"'* && "$output" == *'"reference": "bare"'* ]]
    for bad in '[]' '{"pr":7,"pr":8}' 'null' '{"ticket":"invalid"}'; do
        echo "$bad" > "$RECEIPT"
        run import_snapshot
        [ "$status" -ne 0 ]
        [[ "$output" != *Traceback* ]]
    done
}

@test "supervised review pauses on a tracked PR with missing CI and never reruns the build" {
    profile="$(zsh "$DEV" factory profile --init)"
    cat > "$profile" <<'JSON'
{"checks":{"test":["true"]},"automation":{"build":["sh","-c","echo ran >> \"$HOME/built\";git commit --allow-empty -qm built"],"review":["sh","-c","echo ran >> \"$HOME/reviewed\";echo APPROVE"]}}
JSON
    refresh
    zsh "$DEV" factory begin 'fixture'
    factory run
    [ "$status" -eq 9 ]
    [ ! -e "$HOME/reviewed" ]
    export HEAD_SHA="$(git rev-parse HEAD)"
    change "$HOME/pr" 'd["head"]["sha"]=os.environ["HEAD_SHA"]'
    change "$HOME/runs" 'd["workflow_runs"][0]["head_sha"]=os.environ["HEAD_SHA"];d["workflow_runs"].pop();d["total_count"]=1'
    change "$RECEIPT" 'd.update(head=os.environ["HEAD_SHA"],review_owner="local"); del d["review"]'
    refresh
    import_snapshot
    factory resume
    [ "$status" -eq 0 ]
    [ "$(wc -l < "$HOME/built")" -eq 1 ]
    [ "$(wc -l < "$HOME/reviewed")" -eq 1 ]
}

@test "a newer ticket comment invalidates the prior read-back even when the phase label is repeated" {
    refresh
    import_snapshot
    change "$RECEIPT" 'd["ticket"]["comment"]="c2";d["observed_at"]+=1'
    run import_snapshot
    [[ "$output" == *"ticket read-back"* && "$output" == *'"reference": "bare"'* ]]
    change "$RECEIPT" 'd["observed_at"]+=1;d["ticket"]["seen"]["comment"]="c2"'
    run import_snapshot
    [[ "$output" == *'"reference": "closing candidate"'* ]]
}
@test "a review is never requested implicitly from a partial owner snapshot" {
    refresh
    run import_snapshot
    [[ "$output" == *'"request_review": false'* ]]
    change "$RECEIPT" 'del d["review"];d["observed_at"]+=1'
    run import_snapshot
    [[ "$output" == *'"request_review": false'* ]]
}
@test "owner evidence cannot close a retro before the merge or by omitting the PR identity" {
    merged
    change "$RECEIPT" 'd.update(observed_at=1,retro={"state":"reviewed","receipt":"past"})'
    run import_snapshot
    [ "$status" -ne 0 ]
    factory retro --merges --json
    [[ "$output" == *'"outstanding": [7]'* ]]
}

@test "only an explicit GitHub host alias can supply the origin and SSH hooks never run" {
    git remote set-url origin git@github.com-example:Org/App.git
    mkdir -p "$HOME/.ssh"
    printf 'Host github.com-example\n  HostName other.example\n' > "$HOME/.ssh/config"
    run refresh
    [ "$status" -ne 0 ]
    [ ! -e "$HOME/calls" ]
    printf 'Host github.com-example\n    HostName github.com\n    ProxyCommand touch "$HOME/unexpected"\n' > "$HOME/.ssh/config"
    run refresh
    [ "$status" -eq 0 ]
    [ ! -e "$HOME/unexpected" ]
}
@test "existing retro ledger comparison is read-only and distinguishes capture, conflicts and unverified rows" {
    merged
    import_snapshot
    cat >"$HOME/ledger" <<'LEDGER'
# Existing queue
#7 | T-8 | private-path | 2026-01-01T00:00Z | pending
#7 | T-8 | private-path | 2026-01-01T00:00Z | pending
#8 | T-8 | private-path | 2026-01-01T00:00Z | done 2026-01-02
#1-3 | T-4 | private-path | 2026-01-01T00:00Z | done 2026-01-02
LEDGER
    cp "$HOME/ledger" "$HOME/before"
    factory retro --merges --ledger "$HOME/ledger" --json
    [ "$status" -eq 0 ]
    [[ "$output" != *private-path* ]]
    printf %s "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["unverified"]==[8] and d["invalid_rows"]==1 and d["outstanding"]==[7]
assert len(d["merges"])==1 and d["merges"][0]["retro"]=="due"'
    cmp "$HOME/ledger" "$HOME/before"
    echo '#7 | T-8 | private-path | 2026-01-01T00:00Z | done 2026-01-02' >> "$HOME/ledger"
    factory retro --merges --ledger "$HOME/ledger" --json
    [[ "$output" == *'needs reconciliation'* ]]
    factory retro --merges --json
    [[ "$output" == *'missing capture'* ]]
    [ "$(wc -l < "$HOME/calls")" -eq 1 ]
}

@test "a done row cannot substitute for a retro receipt or override another ticket" {
    merged
    import_snapshot
    echo '#7 | T-8 | private-path | 2026-01-01T00:00Z | done 2026-01-02' > "$HOME/ledger"
    factory retro --merges --ledger "$HOME/ledger" --json
    [[ "$output" == *'needs reconciliation'* && "$output" == *'"outstanding": [7]'* ]]
    change "$RECEIPT" 'd["observed_at"]+=1;d.update(retro={"state":"reviewed","receipt":"r1"})'
    import_snapshot
    factory retro --merges --ledger "$HOME/ledger" --json
    [[ "$output" == *'"outstanding": []'* ]]
    echo '#7 | T-9 | private-path | 2026-01-01T00:00Z | done 2026-01-02' > "$HOME/ledger"
    factory retro --merges --ledger "$HOME/ledger" --json
    [[ "$output" == *'needs reconciliation'* ]]
}

@test "batch annotations are valid ledger hints without granting retro completion" {
    merged
    echo '#7 | T-8 | owned-note | 2026-01-01T00:00Z | done 2026-01-02 (batch: weekly-report.md)' > "$HOME/ledger"
    factory retro --merges --ledger "$HOME/ledger" --json
    [ "$status" -eq 0 ]
    [[ "$output" == *'"invalid_rows": 0'* && "$output" == *'"ledger": "done"'* && "$output" == *'needs reconciliation'* ]]
    [[ "$output" != *weekly-report* ]]
}

@test "retargeted verdict cannot be reattached to a different policy or base" {
    refresh
    import_snapshot
    change "$RECEIPT" 'd.update(policy="next");d["observed_at"]+=1'
    run import_snapshot
    [ "$status" -ne 0 ]
    change "$HOME/pr" 'd["base"]["ref"]="release"'
    refresh
    change "$RECEIPT" 'd.update(base="release");d["observed_at"]+=1'
    run import_snapshot
    [ "$status" -ne 0 ]
    change "$RECEIPT" 'd["review"]["receipt"]="new-verdict"'
    run import_snapshot
    [ "$status" -eq 0 ]
}
@test "closed unmerged PR and failed, truncated or pending CI never signal ready" {
    refresh
    change "$HOME/runs" 'd["workflow_runs"][0]["conclusion"]="failure"'
    refresh
    run import_snapshot
    [[ "$output" == *'"ci": "failed"'* ]]
    change "$HOME/runs" 'd["workflow_runs"][0].update(conclusion=None,status="in_progress")'
    run refresh
    [[ "$output" == *'"ci": "pending"'* ]]
    change "$HOME/runs" 'd["total_count"]=150'
    run refresh
    [[ "$output" == *'"ci": "unknown"'* ]]
    change "$HOME/pr" 'd["state"]="closed"'
    run refresh
    [[ "$output" == *'"state": "closed"'* && "$output" == *'"merge": null'* ]]
    factory retro --merges --json
    [[ "$output" == *'"merges": []'* ]]
}
@test "same head review cannot silently disappear and delegate another paid request" {
    refresh
    import_snapshot
    change "$RECEIPT" 'd["observed_at"]+=1;del d["review"];d["review_owner"]="local"'
    run import_snapshot
    [ "$status" -ne 0 ]
    factory follow --json
    [[ "$output" == *'"review": "approved"'* && "$output" == *'"request_review": false'* ]]
}
