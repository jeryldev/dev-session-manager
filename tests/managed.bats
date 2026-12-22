#!/usr/bin/env bats
load pull_helper

setup() {
    load test_helper
    setup_pull
    chmod 600 "$RECEIPT"
    LANE="$CODE/allocator one lane4"
    export LANE
    git branch -m IO-123/ledger
    git switch -q main
    git worktree add -q "$LANE" IO-123/ledger
    git -C "$LANE" commit -q --allow-empty -m work
    export HEAD_SHA="$(git -C "$LANE" rev-parse HEAD)" REAL_GIT="$(command -v git)"
    git merge --ff-only -q IO-123/ledger
    git commit --allow-empty -qm newer
    export MERGE_SHA="$HEAD_SHA"
    git clone -q --bare . "$HOME/upstream"
    git remote set-url origin "$HOME/upstream"
    git fetch -q origin
    mkdir -p .agent-grid/{worktrees,external-worktrees} bin .agents/skills/{harness-task,rcl-converge}
    touch bin/agent-grid .agents/skills/{harness-task,rcl-converge}/SKILL.md
    git worktree add -qb demo .agent-grid/worktrees/agent-grid-4
    REG=.agent-grid/external-worktrees/4.env
    printf 'path=%s\ndatabase=allocator_one_wt_4_dev\nregistered_at=now\n' "$LANE" > "$REG"
    cat >"$BATS_TEST_TMPDIR/stub-bin/git" <<'SH'
#!/bin/sh
if [ "$*" = "--no-optional-locks remote get-url origin" ]; then
    echo git@github.com:allocator-one/allocator-one.git
    exit
fi
exec "$REAL_GIT" "$@"
SH
    chmod +x "$BATS_TEST_TMPDIR/stub-bin/git"
    sed 's|org/app|allocator-one/allocator-one|g;s|org:topic|allocator-one:IO-123%2Fledger|' "$GH_BIN" >"$HOME/gh"
    cat "$HOME/gh" >"$GH_BIN"
    echo '[]' >"$HOME/open"
    change "$HOME/pr" 'd["head"].update(ref="IO-123/ledger",sha=os.environ["HEAD_SHA"]);d["head"]["repo"]["full_name"]=d["base"]["repo"]["full_name"]="allocator-one/allocator-one";d["merge_commit_sha"]=os.environ["HEAD_SHA"]'
    change "$HOME/runs" 'd["workflow_runs"][1]["head_sha"]=os.environ["HEAD_SHA"];d["workflow_runs"][0].update(head_branch="IO-123/ledger",head_sha=os.environ["HEAD_SHA"])'
    change "$RECEIPT" 'd.update(repository="allocator-one/allocator-one",source="agent-grid",head=os.environ["HEAD_SHA"],handoff=dict(lane="external:4",idle=True,dependents=[],target="IO-456/export",parent=None));d["ticket"]["id"]="IO-123"'
    cp "$PROJECT_ROOT/contrib/allocator-one-handoff.py" "$HOME/bridge"
    cat >"$HOME/prepare" <<'PY'
#!/usr/bin/env python3
import sys,os,json
p=json.load(sys.stdin)
assert p['database']=='allocator_one_wt_4_dev'
assert p['lane']=='external:4' and os.getcwd()==os.environ['LANE']
assert 'ticket' not in p and 'evidence' not in p
with open(os.environ['HOME']+'/prepared','a') as f:print(p['request_id'],file=f)
print(json.dumps(dict(state="prepared",request_id=p['request_id'],database=p['database'])))
PY
    chmod +x "$HOME/bridge" "$HOME/prepare"
    PROFILE="$(zsh "$DEV" factory profile --init)"
    printf '{"reuse_adapter":["%s/bridge","--prepare","%s/prepare"]}\n' "$HOME" "$HOME" >"$PROFILE"
}
teardown() { teardown_tmux; }

approve() {
    factory managed --json
    [ "$status" -eq 0 ]
    token="$(printf %s "$output" | python3 -c 'import json,sys; print(json.load(sys.stdin)["approval"])')"
    factory managed --approve "$token"
    [ "$status" -eq 0 ]
}
landed() {
    merged >/dev/null
    change "$RECEIPT" 'd.update(retro={"state":"reviewed","receipt":"retro-1"},observed_at=int(__import__("time").time()))'
    import_snapshot >/dev/null
}
untouched() {
    [ "$(git -C "$LANE" branch --show-current)" = IO-123/ledger ]
    [ ! -e "$HOME/prepared" ]
    [ "$(git -C .agent-grid/worktrees/agent-grid-4 branch --show-current)" = demo ]
}

@test "managed observation excludes numbered slots and never writes state or contacts services" {
    factory managed --json
    [ "$status" -eq 0 ]
    [[ "$output" == *external:4* && "$output" != *slot:4* && "$output" != *demo* ]]
    [ ! -d "$XDG_STATE_HOME/dev-session-manager/factory" ]
    [ ! -e "$HOME/calls" ]
    factory managed --once
    [ "$status" -ne 0 ]
    untouched
}

@test "Allocator One resets the same external lane once after confirmed closeout without a local queue" {
    approve
    landed
    rm "$HOME/calls"
    factory managed --json
    [ "$status" -eq 0 ]
    [[ "$output" == *reset* && "$output" == *IO-456/export* ]]
    [ ! -e "$HOME/calls" ]
    untouched
    factory managed --once
    [ "$status" -eq 0 ]
    [[ "$output" == *completed* ]]
    [ "$(git -C "$LANE" branch --show-current)" = IO-456/export ]
    [ "$(git -C "$LANE" rev-parse HEAD)" = "$(git rev-parse origin/main)" ]
    [ "$(git rev-parse IO-123/ledger)" = "$HEAD_SHA" ]
    factory managed --once
    [ "$(wc -l < "$HOME/prepared")" -eq 1 ]
    [ "$(git -C .agent-grid/worktrees/agent-grid-4 branch --show-current)" = demo ]
    cd "$LANE"
    factory history
    [ -z "$output" ]
    factory queue 'duplicate'
    [ "$status" -ne 0 ]
}

@test "approval excludes previous events, registry drift and edits to the approved adapter" {
    landed
    approve
    factory managed --once
    [[ "$output" == *"after approval"* ]]
    echo '# changed executable' >>"$HOME/bridge"
    factory managed --once
    [ "$status" -ne 0 ]
    approve
    echo 'registered_at=later' >> "$REG"
    factory managed --once
    [ "$status" -ne 0 ]
    printf 'path=%s\ndatabase=allocator_one_wt_5_dev\n' "$LANE" >"$REG"
    factory managed
    [[ "$output" == *"database identity mismatch"* ]]
    untouched
}

@test "a managed watch wakes on the owner's closeout and stops after revocation" {
    approve
    zsh "$DEV" factory managed --watch --json >"$HOME/events" 2>&1 &
    watcher=$!
    for i in $(seq 1 100); do [ -s "$HOME/events" ] && break; sleep 0.2; done
    [ ! -e "$HOME/calls" ]
    landed
    for i in $(seq 1 180); do grep -q completed "$HOME/events" && break; sleep 0.2; done
    factory managed --disable
    [ "$status" -eq 0 ]
    for i in $(seq 1 90); do kill -0 "$watcher" 2>/dev/null || break; sleep 0.2; done
    if kill -0 "$watcher" 2>/dev/null; then kill "$watcher"; cat "$HOME/events"; return 1; fi
    wait "$watcher" || true
    grep -q completed "$HOME/events" || { cat "$HOME/events"; return 1; }
    [ "$(wc -l < "$HOME/prepared")" -eq 1 ]
    [ "$(git -C "$LANE" branch --show-current)" = IO-456/export ]
}

@test "no assignment parks once, then a newer owner snapshot releases the same detached lane" {
    approve
    change "$RECEIPT" 'd["handoff"]["target"]=None'
    landed
    factory managed --once
    [[ "$output" == *park*completed* ]]
    [ -z "$(git -C "$LANE" branch --show-current)" ]
    [ ! -e "$HOME/prepared" ]
    factory managed --once
    [[ "$output" == *Parked* ]]
    sleep 1
    change "$RECEIPT" 'd["handoff"]["target"]="IO-600/ledger"; d["observed_at"]+=1'
    import_snapshot >/dev/null
    factory managed --once
    [[ "$output" == *reset*completed* ]]
    [ "$(git -C "$LANE" branch --show-current)" = IO-600/ledger ]
    [ "$(wc -l < "$HOME/prepared")" -eq 1 ]
}

@test "an open PR resumes in place once and stacking needs an explicit parent" {
    approve
    refresh >/dev/null
    change "$RECEIPT" 'd["handoff"]["target"]="IO-123/ledger"'
    import_snapshot >/dev/null
    factory managed --once
    [[ "$output" == *resume*completed* ]]
    factory managed --once
    [[ "$output" == *"Already handled"* ]]
    change "$RECEIPT" 'd["handoff"]["target"]="IO-222/child";d["observed_at"]+=1'
    import_snapshot >/dev/null
    factory managed --once
    [[ "$output" == *"explicit open parent"* ]]
    untouched
    change "$RECEIPT" 'd["handoff"]["parent"]=7;d["observed_at"]+=1'
    import_snapshot >/dev/null
    factory managed --once
    [[ "$output" == *stack*completed* ]]
    [ "$(git -C "$LANE" rev-parse HEAD)" = "$HEAD_SHA" ]
    [ "$(git -C "$LANE" branch --show-current)" = IO-222/child ]
    [ ! -e "$HOME/prepared" ]
}

@test "a managed hold keeps dirty, dependent, busy, stale and changed upstream lanes intact" {
    approve
    merged >/dev/null
    change "$RECEIPT" 'd.update(retro={"state":"due"})'
    import_snapshot >/dev/null
    factory managed --once
    [[ "$output" == *"retro due"* ]]
    change "$RECEIPT" 'd.update(retro={"state":"no-change","receipt":"r"});d["handoff"]["dependents"]=[8];d["observed_at"]+=1'
    import_snapshot >/dev/null
    factory managed --once
    [[ "$output" == *dependent* ]]
    change "$RECEIPT" 'd["handoff"].update(dependents=[],idle=False);d["observed_at"]+=1'
    import_snapshot >/dev/null
    factory managed --once
    [[ "$output" == *active* ]]
    change "$RECEIPT" 'd["handoff"]["idle"]=True;d["observed_at"]+=1'
    import_snapshot >/dev/null
    touch "$LANE/important"
    factory managed --once
    [[ "$output" == *dirty* ]]
    rm "$LANE/important"
    mkdir .agent-grid/external-worktrees.lock
    factory managed --once
    [[ "$output" == *locked* ]]
    rmdir .agent-grid/external-worktrees.lock
    change "$HOME/pr" 'd["head"]["sha"]="a"*40'
    factory managed --once
    [[ "$output" == *"PR changed"* ]]
    untouched
}

@test "interrupted preparation is never replayed or mistaken for a completed handoff" {
    echo 'exit(8)' >> "$HOME/prepare"
    approve
    landed
    factory managed --once
    [[ "$output" == *unconfirmed* ]]
    [ -z "$(git -C "$LANE" branch --show-current)" ]
    factory managed --once
    [[ "$output" == *Unconfirmed* ]]
    [ "$(wc -l < "$HOME/prepared")" -eq 1 ]
    [ "$(git rev-parse IO-123/ledger)" = "$HEAD_SHA" ]
}

@test "a controller cannot target another lane, a slot or executable text through a receipt" {
    approve
    merged >/dev/null
    change "$RECEIPT" 'd["handoff"].update(lane="slot:4")'
    factory follow 7 --import "$RECEIPT"
    [ "$status" -ne 0 ]
    change "$RECEIPT" 'd["handoff"].update(lane="external:4",target="$(touch hacked)")'
    factory follow 7 --import "$RECEIPT"
    [ "$status" -ne 0 ]
    change "$RECEIPT" 'd["handoff"].update(lane="external:5",target="IO-99/test")'
    import_snapshot >/dev/null
    factory managed --once
    [[ "$output" == *"Waiting for Agent Grid"* ]]
    [ ! -e hacked ]
    untouched
}

@test "capacity and real worktree users block turnover without spending a model call" {
    approve
    landed
    (cd "$LANE" && exec sleep 100) &
    busy=$!
    factory managed --once
    kill "$busy" 2>/dev/null || true
    wait "$busy" 2>/dev/null || true
    [[ "$output" == *"process"* ]]
    for n in 1 2 3; do
        git worktree add -qb "test-$n" "$CODE/other$n"
        printf 'path=%s\ndatabase=allocator_one_wt_%s_dev\n' "$CODE/other$n" "$n" >".agent-grid/external-worktrees/$n.env"
    done
    factory managed
    [[ "$output" == *capacity* ]]
    factory managed --once
    [ "$status" -ne 0 ]
    untouched
}

@test "managed mode avoids an extra manual controller request and stale evidence cannot move the lane" {
    approve
    landed
    cd "$LANE"
    factory reuse --reset
    [ "$status" -ne 0 ]
    [[ "$output" == *"factory managed"* ]]
    cd "$ROOT"
    change "$HOME/runs" 'd["workflow_runs"][0]["run_attempt"]+=1'
    factory managed --once
    [[ "$output" == *"Live CI"* ]]
    [ "$status" -ne 0 ]
    untouched
}

@test "only the explicit closeout for this issue can authorize a managed reset" {
    approve
    change "$RECEIPT" 'd["ticket"]["id"]="IO-999"'
    landed
    factory managed --once
    [[ "$output" == *"matching IO ticket"* ]]
    untouched
}

@test "stale receipts and failed gates never start preparation" {
    approve
    merged >/dev/null
    change "$RECEIPT" 'd.update(observed_at=d["observed_at"]-3600,retro={"state":"no-change","receipt":"r"})'
    import_snapshot >/dev/null
    factory managed --once
    [[ "$output" == *Stale* ]]
    change "$RECEIPT" 'd["observed_at"]+=3600; d["review"]["gate"]="failed"'
    import_snapshot >/dev/null
    factory managed --once
    [[ "$output" == *gate* ]]
    untouched
}

@test "database preparation uses only the heavy gate and requires a positive owner response" {
    printf '{"reuse_adapter":["%s/bridge","--seed-dev"]}\n' "$HOME" >"$PROFILE"
    mkdir -p "$LANE/config" "$LANE/bin"
    echo '/config' >> .git/info/exclude
    echo '/bin' >> .git/info/exclude
    touch "$LANE/config/dev.agent-grid.local.exs"
    cat > "$LANE/bin/agent-grid" <<'SH'
#!/bin/sh
set -eu
[ "$1 $2 $3 $4" = "heavy -- mix eval" ]
[ "$MIX_ENV" = dev ] && [ "$DSM_DEV_DB" = allocator_one_wt_4_dev ]
echo "$DSM_DEV_DB" >> "$HOME/heavy"
printf '%s\n' "$5" > "$HOME/guard"
# Exit zero without a completion marker. This must not start a new branch.
SH
    chmod +x "$LANE/bin/agent-grid"
    approve
    landed
    factory managed --once
    [ "$status" -ne 0 ]
    [[ "$output" == *unconfirmed* ]]
    [ "$(cat "$HOME/heavy")" = allocator_one_wt_4_dev ]
    [ -z "$(git -C "$LANE" branch --show-current)" ]
    grep -q 'pg_stat_activity' "$HOME/guard"
    grep -q 'ecto.reset' "$HOME/guard"
    factory managed --once
    [ "$(wc -l < "$HOME/heavy")" -eq 1 ]
}

@test "a completed turnover cannot spend the merge again on another assignment" {
    approve
    landed
    factory managed --once
    [[ "$output" == *completed* ]]
    git -C "$LANE" switch -q IO-123/ledger
    sleep 1
    change "$RECEIPT" 'd["handoff"]["target"]="IO-999/other";d["observed_at"]+=1'
    import_snapshot >/dev/null
    factory managed --once
    [[ "$output" == *"already handed off"* ]]
    [ "$(wc -l < "$HOME/prepared")" -eq 1 ]
    [ "$(git -C "$LANE" branch --show-current)" = IO-123/ledger ]
}

@test "checkout-controlled and group-writable handoff documents are never automation inputs" {
    approve
    refresh >/dev/null
    cp "$RECEIPT" "$LANE/owner.json"
    chmod 600 "$LANE/owner.json"
    factory follow 7 --import "$LANE/owner.json"
    [ "$status" -ne 0 ]
    chmod 660 "$RECEIPT"
    factory follow 7 --import "$RECEIPT"
    [ "$status" -ne 0 ]
    untouched
}

@test "invalid registry entries never supply a checkout or a usable approval" {
    printf 'database=allocator_one_wt_8_dev\n' >.agent-grid/external-worktrees/8.env
    factory managed --json
    [ "$status" -eq 0 ]
    [[ "$output" != *Traceback* ]]
    printf '%s' "$output" | python3 -c 'import json,sys; r=json.load(sys.stdin); assert r["approval"] is None and r["holds"]'
    untouched
}

@test "a different slug for another checked-out IO ticket cannot claim that work twice" {
    git worktree add -qb IO-456/already-active "$CODE/active"
    approve
    landed
    factory managed --once
    [[ "$output" == *"already assigned"* ]]
    untouched
}

observe_sources() {
    cat >"$GH_BIN" <<'SH'
#!/bin/sh
echo "$@" >>"$HOME/calls"
case "$*" in
 "pr list "*"--head IO-123/ledger "*) cat "$HOME/branches" ;;
 "pr view 7 "*) cat "$HOME/branches" | python3 -c 'import json,sys;print(json.dumps(json.load(sys.stdin)[0]))' ;;
 *) exit 33 ;;
esac
SH
    cat >"$BATS_TEST_TMPDIR/stub-bin/infraone" <<'SH'
#!/bin/sh
echo "$@" >>"$HOME/calls"
case "$*" in
 "harness show IO-123 --no-images --json") cat "$HOME/ticket" ;;
 "harness review status allocator-one/allocator-one#7 --json") cat "$HOME/rcl" ;;
 *) exit 33 ;;
esac
SH
    chmod +x "$BATS_TEST_TMPDIR/stub-bin/infraone"
    cat >"$HOME/branches" <<JSON
[{"number":7,"state":"OPEN","headRefName":"IO-123/ledger","headRefOid":"$HEAD_SHA","baseRefName":"main","baseRefOid":"$BASE_SHA","isCrossRepository":false,"mergeCommit":null}]
JSON
    cat >"$HOME/ticket" <<JSON
{"identifier":"IO-123","state":{"type":"started"},"blocked":false,"description":"PRIVATE",
"pull_requests":[{"repo":"allocator-one/allocator-one","number":6,"state":"open"},{"repo":"allocator-one/allocator-one","number":7,"state":"open"}]}
JSON
    cat >"$HOME/rcl" <<JSON
{"repo":"allocator-one/allocator-one","pr_number":7,"head":{"sha":"$HEAD_SHA","base_ref":"main","base_sha":"$BASE_SHA","is_cross_repository":false,"merged":false},
"enforced":{"status":"stale","head_sha":"$HEAD_SHA","base_mismatch":null,"conclusive":null},"advisory":{"status":"converged","message":"PRIVATE"}}
JSON
}

@test "live observation reads only exact external PR, Harness and enforced RCL, even on dirty lanes" {
    observe_sources
    touch "$LANE/dirty"
    factory managed --observe --json
    [ "$status" -eq 0 ]
    [[ "$output" == *dirty* && "$output" == *'"pr": 7'* && "$output" == *'"rcl": "stale"'* && "$output" == *started* ]]
    [[ "$output" != *PRIVATE* && "$output" != *converged* && "$output" != *demo* && "$output" != *'"operation"'* ]]
    [ "$(wc -l <"$HOME/calls")" -eq 3 ]
    [ ! -d "$XDG_STATE_HOME/dev-session-manager/factory" ]
    untouched
}

@test "observation cannot run a handoff or leak a token even with approved live receipts" {
    approve
    landed
    observe_sources
    for arg in --watch --once --disable '--approve=any'; do
        factory managed --observe "$arg"
        [ "$status" -ne 0 ]
    done
    factory managed --ledger missing --once
    [ "$status" -ne 0 ]
    factory managed --observe --json
    [ "$status" -eq 0 ]
    [[ "$output" != *"$token"* && "$output" != *'"operation"'* ]]
    factory managed --json
    [[ "$output" == *'"approved": true'* && "$output" == *reset* ]]
    untouched
}

@test "observation refuses forks, drift, multiple matching PRs and unrelated ticket links before review" {
    observe_sources
    cp "$HOME/branches" "$HOME/original"
    for expr in 'd[0]["isCrossRepository"]=True' 'd[0]["headRefOid"]="a"*40' 'd.append(dict(d[0],number=6))' 'd[0]["headRefName"]="IO-123/other"' 'd[0]["number"]=8'; do
        cp "$HOME/original" "$HOME/branches"
        change "$HOME/branches" "$expr"
        factory managed --observe
        [ "$status" -eq 0 ]
        [[ "$output" == *Hold* && "$output" != *converged* ]]
    done
    ! grep -q 'review status' "$HOME/calls"
    untouched
}

@test "observed closeout reuses the ledger and verifies the merged head without importing it" {
    observe_sources
    printf '#7 | IO-123 | PRIVATE | date | pending\n' >"$HOME/log"
    change "$HOME/branches" 'd[0].update(state="MERGED",mergeCommit={"oid":"c"*40})'
    change "$HOME/ticket" 'd.update(state=dict(type="completed"));d["pull_requests"][1]["state"]="merged"'
    change "$HOME/rcl" 'd["head"].update(merged=True,reviewed_head_sha=os.environ["HEAD_SHA"],merge_commit_sha="c"*40);d["enforced"].update(status="converged",conclusive=True)'
    factory managed --observe --ledger "$HOME/log" --json
    [ "$status" -eq 0 ]
    [[ "$output" == *'"rcl": "converged"'* && "$output" == *'"retro": "pending"'* && "$output" != *PRIVATE* ]]
    [ "$(wc -l <"$HOME/calls")" -eq 3 ]
    git -C "$LANE" switch -q --detach
    factory managed --observe --ledger "$HOME/log"
    [ "$status" -eq 0 ]
    [[ "$output" == *'#7'* && "$output" == *converged* && "$output" == *pending* ]]
    [ ! -d "$XDG_STATE_HOME/dev-session-manager/factory" ]
    [ ! -e "$HOME/prepared" ]
}

@test "stale base, inconclusive enforced reviews and unavailable providers never imply convergence" {
    observe_sources
    change "$HOME/rcl" 'd["enforced"].update(status="converged",conclusive=False)'
    factory managed --observe
    [ "$status" -eq 0 ]
    [[ "$output" != *converged* ]]
    change "$HOME/rcl" 'd["enforced"]["conclusive"]=True;d["head"]["base_sha"]="a"*40'
    factory managed --observe
    [[ "$output" != *converged* ]]
    echo 'PRIVATE' >"$HOME/ticket"
    factory managed --observe
    [ "$status" -eq 0 ]
    [[ "$output" == *'Harness unavailable'* && "$output" != *PRIVATE* ]]
    untouched
}

@test "a checkout change during observation discards the old PR association" {
    observe_sources
    sed 's|cat "$HOME/rcl"|"$REAL_GIT" -C "$LANE" switch -q --detach; cat "$HOME/rcl"|' \
        "$BATS_TEST_TMPDIR/stub-bin/infraone" >"$HOME/reader"
    cat "$HOME/reader" >"$BATS_TEST_TMPDIR/stub-bin/infraone"
    factory managed --observe --json
    [ "$status" -eq 0 ]
    [[ "$output" == *"lane changed during observation"* && "$output" != *'"pr"'* ]]
}

@test "ambiguous closeouts and invalid registries cannot trigger remote lookups" {
    observe_sources
    git -C "$LANE" switch -q --detach
    printf '#7 | IO-123 | x | date | pending\n#8 | IO-456 | x | date | pending\n#7 | IO-999 | x | date | pending\n' >"$HOME/log"
    factory managed --observe --ledger "$HOME/log"
    [ "$status" -eq 0 ]
    [[ "$output" == *'ambiguous ledger'* ]]
    git -C "$LANE" switch -q IO-123/ledger
    mkdir .agent-grid/external-worktrees.lock
    factory managed --observe
    [ "$status" -ne 0 ]
    rmdir .agent-grid/external-worktrees.lock
    echo database=wrong >>"$REG"
    factory managed --observe
    [ "$status" -ne 0 ]
    [ ! -e "$HOME/calls" ]
    untouched
}
