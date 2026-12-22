#!/usr/bin/env bats
load pull_helper
setup() {
    load test_helper
    setup_pull
    # Keep all Git traffic on disk. Only the origin identity and GitHub reads are simulated.
    git switch -q main
    LANE="$CODE/warm lane"
    git worktree add -q "$LANE" topic
    git -C "$LANE" commit -q --allow-empty -m previous
    export HEAD_SHA="$(git -C "$LANE" rev-parse HEAD)"
    git clone -q --bare . "$HOME/upstream"
    git remote set-url origin "$HOME/upstream"
    git -C "$HOME/upstream" branch -f main "$HEAD_SHA"
    git fetch -q origin
    git -C "$LANE" branch -qu origin/topic
    export REAL_GIT="$(command -v git)"
    cat >"$BATS_TEST_TMPDIR/stub-bin/git" <<'SH'
#!/bin/sh
if [ "$*" = "--no-optional-locks remote get-url origin" ]; then
    echo git@github.com:Org/App.git
    exit
fi
exec "$REAL_GIT" "$@"
SH
    chmod +x "$BATS_TEST_TMPDIR/stub-bin/git"
    cd "$LANE"
    echo '[]' > "$HOME/open"
    export MERGE_SHA="$HEAD_SHA"
    change "$HOME/pr" 'd["head"]["sha"]=d["merge_commit_sha"]=os.environ["HEAD_SHA"]'
    change "$HOME/runs" 'd["workflow_runs"][0]["head_sha"]=d["workflow_runs"][1]["head_sha"]=os.environ["HEAD_SHA"]'
    change "$RECEIPT" 'd["head"]=os.environ["HEAD_SHA"]'
    PROFILE="$(zsh "$DEV" factory profile --init)"
    cat > "$PROFILE" <<JSON
{"checks":{"unit":["test","-e","result"]},"automation":{"build":["sh","$HOME/run","build"],"review":["sh","$HOME/run","review"]}}
JSON
    cat > "$HOME/run" <<'SH'
echo "$1" >> "$HOME/jobs"
cat > "$HOME/$1"
if [ "$1" = build ]; then touch result; else echo APPROVE; fi
SH
    zsh "$DEV" factory begin 'old goal'
    zsh "$DEV" factory handoff 'private old idea'
    zsh "$DEV" factory queue 'IO-123 ledger reporting' 'another goal'
}
teardown() { teardown_tmux; }
ready() {
    merged
    change "$RECEIPT" 'd.update(retro={"state":"reviewed","receipt":"retro-1"})'
    import_snapshot
}
enable_lane() { zsh "$DEV" factory reuse --enable; }
unchanged() {
    [ "$(git branch --show-current)" = topic ]
    [ ! -e "$HOME/jobs" ]
    factory queue
    [[ "$output" == *IO-123* ]]
}

@test "reuse is opt-in and a preview never fetches, claims or pays for a run" {
    ready
    factory reuse --next
    [ "$status" -ne 0 ]
    [[ "$output" == *--enable* ]]
    enable_lane
    rm "$HOME/calls"
    factory reuse --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"IO-123"* && "$output" == *"origin/main"* ]]
    [ ! -e "$HOME/calls" ]
    factory reuse --disable
    [ "$status" -eq 0 ]
    factory reuse --next
    [ "$status" -ne 0 ]
    unchanged
}
@test "reuse automatically hands one goal to the scheduler on a fresh base and preserves the previous branch" {
    enable_lane
    ready
    git -C "$ROOT" merge -q --ff-only topic
    git -C "$ROOT" commit --allow-empty -qm newest
    git -C "$ROOT" push -q origin main
    git -C "$ROOT" switch --detach -q
    git -C "$ROOT" branch -f main "$HEAD_SHA"
    factory reuse --next
    [ "$status" -eq 0 ]
    [[ "$(git branch --show-current)" == IO-123-* ]]
    [ "$(git rev-parse HEAD)" = "$(git -C "$ROOT" rev-parse HEAD)" ]
    [ "$(git rev-parse topic)" = "$HEAD_SHA" ]
    [ "$(cat "$HOME/jobs")" = $'build\nreview' ]
    grep -q 'IO-123 ledger reporting' "$HOME/build"
    [[ "$(cat "$HOME/build")" != *'private old'* && "$(cat "$HOME/build")" != *'old goal'* && "$(cat "$HOME/build")" != *'another goal'* ]]
    factory queue
    [[ "$output" == *"another goal"* && "$output" != *IO-123* ]]
    factory reuse --next
    [ "$status" -ne 0 ]
    [ "$(wc -l < "$HOME/jobs")" -eq 2 ]
}
@test "incomplete, dirty, busy and stale lanes never advance" {
    enable_lane
    merged
    import_snapshot
    factory reuse --next
    [ "$status" -ne 0 ]
    [[ "$output" == *retro* ]]
    change "$RECEIPT" 'd.update(retro={"state":"reviewed","receipt":"retro-1"});d["observed_at"]+=1'
    import_snapshot
    touch unsaved
    factory reuse --next
    [ "$status" -ne 0 ]
    [[ "$output" == *dirty* ]]
    rm unsaved
    git worktree lock "$LANE"
    factory reuse --next
    [ "$status" -ne 0 ]
    [[ "$output" == *lock* ]]
    git worktree unlock "$LANE"
    change "$HOME/runs" 'd["workflow_runs"][0]["run_attempt"]=3'
    factory reuse --next
    [ "$status" -ne 0 ]
    [[ "$output" == *CI* ]]
    unchanged
}
@test "managed lanes delegate to their existing controller and never take local work" {
    mkdir -p "$ROOT/bin"
    touch "$ROOT/bin/agent-grid"
    factory reuse --dry-run
    [[ "$output" == *"Agent Grid"* && "$output" == *"controller"* ]]
    factory reuse --enable
    [ "$status" -ne 0 ]
    factory reuse --next
    [ "$status" -ne 0 ]
    [ ! -e "$HOME/calls" ]
    [ ! -e "$HOME/jobs" ]
}

@test "watch only reacts to local closeout and never repeats a paid dispatch" {
    enable_lane
    zsh "$DEV" factory reuse --watch >"$HOME/wait" 2>&1 &
    watcher=$!
    for i in {1..50}; do grep -q 'confirmed merge' "$HOME/wait" && break; sleep .1; done
    [ ! -e "$HOME/calls" ]
    # Import from the primary clone, as a controller would.
    cd "$ROOT"
    ready
    for i in {1..100}; do kill -0 "$watcher" 2>/dev/null || break; sleep .2; done
    if kill -0 "$watcher" 2>/dev/null; then kill "$watcher"; cat "$HOME/wait"; return 1; fi
    wait "$watcher" || { cat "$HOME/wait"; return 1; }
    [ "$(cat "$HOME/jobs")" = $'build\nreview' ]
    cd "$LANE"
    factory resume
    [ "$status" -eq 0 ]
    [ "$(wc -l < "$HOME/jobs")" -eq 2 ]
}

@test "a failed preparation reserves its goal and never silently retries or wipes edits" {
    change "$PROFILE" 'd.update(reuse_prepare=["sh","-c","echo started >>$HOME/prep; touch preserve; exit 1"])'
    enable_lane
    ready
    factory reuse --next
    [ "$status" -ne 0 ]
    [[ "$output" == *"preparation failed"* ]]
    factory reuse --next
    [ "$status" -ne 0 ]
    [[ "$output" == *"Interrupted handoff"* ]]
    [ -e preserve ]
    [ ! -e "$HOME/jobs" ]
    [ "$(cat "$HOME/prep")" = started ]
    factory queue --drop 1
    [ "$status" -ne 0 ]
    factory reuse --disable
    [ "$status" -eq 0 ]
    [ -e preserve ]
    factory queue
    [[ "$output" == *IO-123* ]]
}

@test "another process, a live PR, changed profile or changed task cancels takeover" {
    enable_lane
    ready
    sleep 60 &
    pid=$!
    factory reuse --next
    kill "$pid" || true
    [ "$status" -ne 0 ]
    [[ "$output" == *"process"* ]]
    echo '[{"number":8}]' >"$HOME/open"
    factory reuse --next
    [ "$status" -ne 0 ]
    [[ "$output" == *"Another PR"* ]]
    echo '[]' >"$HOME/open"
    cp "$PROFILE" "$HOME/original"
    change "$PROFILE" 'd.update(reuse_prepare=["false"])'
    factory reuse --next
    [ "$status" -ne 0 ]
    [[ "$output" == *"profile changed"* ]]
    cp "$HOME/original" "$PROFILE"
    factory begin 'manual replacement' --new
    factory reuse --next
    [ "$status" -ne 0 ]
    [[ "$output" == *"task"* ]]
    unchanged
}

@test "ignored local files survive a collision with the new main" {
    enable_lane
    ready
    echo local.env >> "$ROOT/.git/info/exclude"
    echo private >local.env
    git -C "$ROOT" merge -q --ff-only topic
    echo remote >"$ROOT/local.env"
    git -C "$ROOT" add -f local.env
    git -C "$ROOT" commit -qm collision
    git -C "$ROOT" push -q origin main
    factory reuse --next
    [ "$status" -ne 0 ]
    [ "$(cat local.env)" = private ]
    unchanged
}

@test "reuse refuses the primary checkout, local-only commits, and branch collisions" {
    cd "$ROOT"
    factory reuse --enable
    [ "$status" -ne 0 ]
    [[ "$output" == *"linked worktree"* ]]
    cd "$LANE"
    enable_lane
    ready
    git branch IO-123-ledger-reporting
    factory reuse --next
    [ "$status" -ne 0 ]
    [[ "$output" == *"already exists"* ]]
    git commit -qm unpushed --allow-empty
    factory reuse --next
    [ "$status" -ne 0 ]
    [[ "$output" == *"exact HEAD"* ]]
    unchanged
}

@test "a new controller on the fetched base blocks preparation and dispatch" {
    change "$PROFILE" 'd.update(reuse_prepare=["touch",os.environ["HOME"]+"/unexpected"])'
    enable_lane
    ready
    git -C "$ROOT" merge -q --ff-only topic
    mkdir "$ROOT/bin"
    touch "$ROOT/bin/agent-grid"
    git -C "$ROOT" add bin
    git -C "$ROOT" commit -qm controller
    git -C "$ROOT" push -q origin main
    git -C "$ROOT" switch -q --detach "$HEAD_SHA"
    factory reuse --next
    [ "$status" -ne 0 ]
    [ ! -e "$HOME/unexpected" ]
    [ ! -e "$HOME/jobs" ]
    factory reuse --disable
    [ "$status" -eq 0 ]
}

@test "remote failures are holds, never partial or implicit permission" {
    enable_lane
    ready
    echo '{}' > "$HOME/pr"
    factory reuse --next
    [ "$status" -ne 0 ]
    [[ "$output" != *Traceback* ]]
    unchanged
}

@test "one approval covers a second verified handoff but never reuses an old PR receipt" {
    enable_lane
    ready
    factory reuse --next
    [ "$status" -eq 0 ]
    git add result
    git commit -qm reporting
    export BRANCH="$(git branch --show-current)"
    export HEAD_SHA="$(git rev-parse HEAD)"
    git push -q origin HEAD:refs/heads/main
    factory reuse --next
    [ "$status" -ne 0 ]
    [[ "$output" == *"confirmed merge"* ]]
    [ "$(wc -l < "$HOME/jobs")" -eq 2 ]
    change "$HOME/pr" 'd.update(number=8,merge_commit_sha=os.environ["HEAD_SHA"]);d["head"].update(ref=os.environ["BRANCH"],sha=os.environ["HEAD_SHA"])'
    change "$HOME/runs" 'd["workflow_runs"][0].update(id=81,head_sha=os.environ["HEAD_SHA"],head_branch=os.environ["BRANCH"],pull_requests=[{"number":8}]);d["workflow_runs"][1]["head_sha"]=os.environ["HEAD_SHA"]'
    change "$RECEIPT" 'd.update(pr=8,head=os.environ["HEAD_SHA"],merge=os.environ["HEAD_SHA"]);d["ticket"]["id"]="IO-123";d["ci"][0]["run"]=81;d["review"]["receipt"]="review-10"'
    sed -e 's|pulls/7|pulls/8|' -e "s|org:topic|org:$BRANCH|" "$GH_BIN" >"$HOME/stub"
    cat "$HOME/stub" >"$GH_BIN"
    zsh "$DEV" factory follow 8 --refresh
    zsh "$DEV" factory follow 8 --import "$RECEIPT"
    echo 'if [ "$1" = build ]; then touch other; fi' >> "$HOME/run"
    factory reuse --next
    [ "$status" -eq 0 ]
    [ "$(git branch --show-current)" = dsm/task-2-another-goal ]
    [ "$(git rev-parse HEAD)" = "$HEAD_SHA" ]
    [ "$(cat "$HOME/jobs")" = $'build\nreview\nbuild\nreview' ]
    grep -q 'another goal' "$HOME/build"
    [[ "$(cat "$HOME/build")" != *'IO-123'* ]]
    factory queue
    [ "$output" = 'Queue empty.' ]
}

@test "a hidden modified index entry blocks automatic reuse" {
    echo hidden > tricky
    git add tricky
    git commit -qm hidden
    git push -q origin topic
    git update-index --assume-unchanged tricky
    echo preserve > tricky
    [ -z "$(git status --porcelain)" ]
    factory reuse --enable
    [ "$status" -ne 0 ]
    [[ "$output" == *"hidden"* ]]
    [ "$(cat tricky)" = preserve ]
}

@test "a competing scheduler cannot take a claimed handoff during preparation" {
    cat >"$HOME/prepare" <<'SH'
touch "$HOME/started"
for i in $(seq 1 100); do
    if test -f "$HOME/go"; then exit 0; fi
    sleep .1
done
exit 1
SH
    change "$PROFILE" 'd.update(reuse_prepare=["sh",os.environ["HOME"]+"/prepare"])'
    enable_lane
    ready
    git -C "$ROOT" worktree add -q -b spare "$CODE/spare"
    zsh "$DEV" factory reuse --next >"$HOME/log" 2>&1 &
    first=$!
    cd "$ROOT"
    for i in {1..150}; do test -e "$HOME/started" && break; sleep .1; done
    [ -e "$HOME/started" ] || { cat "$HOME/log"; return 1; }
    factory run --lane "$CODE/spare"
    [ "$status" -ne 0 ]
    [[ "$output" == *"in progress"* ]]
    factory take 1
    [ "$status" -ne 0 ]
    [[ "$output" == *"reserved"* ]]
    touch "$HOME/go"
    wait "$first" || { cat "$HOME/log"; return 1; }
    [ "$(cat "$HOME/jobs")" = $'build\nreview' ]
}

@test "revocation works after a malformed profile and never runs a command" {
    enable_lane
    echo '{' > "$PROFILE"
    factory reuse --disable
    [ "$status" -eq 0 ]
    [ ! -e "$HOME/jobs" ]
}

@test "Linux checks protected cwd links against the approved process identities" {
    # Reproduce a protected procfs link on either runner without touching a real process.
    python3 - "$DEV" <<'PY'
import ast
import hashlib
import os
from pathlib import Path
import subprocess
import sys
from types import SimpleNamespace
from unittest.mock import patch

source = Path(sys.argv[1]).read_text().split("<<'DEV_FACTORY_PY'\n", 1)[1].split("\nDEV_FACTORY_PY\n", 1)[0]
fn = next(node for node in ast.parse(source).body if isinstance(node, ast.FunctionDef) and node.name == "lane_processes")
exec(compile(ast.Module(body=[fn], type_ignores=[]), "dev factory", "exec"))

parent = SimpleNamespace(st_uid=1000)
protected = SimpleNamespace(st_uid=0)
process = SimpleNamespace(stdout=b"812345 1\n")
lane = Path("/work/lane")
with patch.object(sys, "platform", "linux"), patch.object(os, "getuid", return_value=1000), \
     patch.object(subprocess, "run", return_value=process), patch.object(Path, "exists", return_value=True), \
     patch.object(Path, "stat", return_value=parent), patch.object(Path, "lstat", return_value=protected) as link, \
     patch.object(os, "readlink", side_effect=PermissionError("protected cwd")) as read:
    assert list(lane_processes(lane)) == []
    read.assert_not_called()
    link.return_value = parent
    # A protected process present during exclusive approval can persist.
    # A new process (including a recycled PID) must stop the transition.
    proc = b"812345 (job name) S " + b"0 " * 18 + b"123"
    with patch.object(Path, "read_bytes", side_effect=[proc, b"boot", proc, b"boot", proc+b"4", b"boot"]):
        baseline = set()
        assert not list(lane_processes(lane, register=baseline))
        assert len(baseline) == 1
        assert not list(lane_processes(lane, approved=baseline))
        try:
            list(lane_processes(lane, approved=baseline))
        except ValueError as exc:
            assert "protected" in str(exc)
        else:
            raise AssertionError("new protected process must hold reuse")
    read.side_effect = None
    read.return_value = "/work/lane/subdir"
    assert list(lane_processes(lane)) == [b"812345"]
PY
}

@test "park keeps the queued goals, pins a clean detached base and reset starts a fresh unpaid task" {
    enable_lane
    ready
    rm "$HOME/calls"
    factory reuse --park --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *park* ]]
    [ ! -e "$HOME/calls" ]
    unchanged
    factory reuse --park
    [ "$status" -eq 0 ]
    [ -z "$(git branch --show-current)" ]
    [ "$(git rev-parse HEAD)" = "$HEAD_SHA" ]
    [ "$(git rev-parse topic)" = "$HEAD_SHA" ]
    factory queue
    [[ "$output" == *IO-123* ]]
    factory reuse
    [[ "$output" == *parked* ]]
    factory reuse --reset
    [ "$status" -eq 0 ]
    [ "$(git branch --show-current)" = IO-123-ledger-reporting ]
    factory brief
    [[ "$output" == *IO-123* && "$output" != *"private old"* ]]
    [ ! -e "$HOME/jobs" ]
}

@test "stack pins the open parent, takes only the selected goal and resumes an existing task" {
    change "$PROFILE" 'd.update(reuse_prepare=["false"])'
    enable_lane
    refresh
    rm "$HOME/calls"
    factory reuse --stack 2 --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *topic* && "$output" == *"another goal"* ]]
    [ ! -e "$HOME/calls" ]
    factory reuse --stack 2
    [ "$status" -eq 0 ]
    [ "$(git branch --show-current)" = dsm/task-2-another-goal ]
    [ "$(git rev-parse HEAD)" = "$HEAD_SHA" ]
    factory brief
    [[ "$output" == *"topic"* && "$output" != *"private old"* ]]
    factory queue
    [[ "$output" == *IO-123* && "$output" != *"another goal"* ]]
    git commit -q --allow-empty -m child
    factory reuse --resume 1
    [ "$status" -ne 0 ]
    git push -qu origin HEAD
    factory reuse --resume 1
    [ "$status" -eq 0 ]
    factory brief
    [[ "$output" == *"private old"* ]]
    factory reuse --resume 2
    [ "$status" -eq 0 ]
    [ "$(git branch --show-current)" = dsm/task-2-another-goal ]
    factory history
    [ "${#lines[@]}" -eq 2 ]
    [ ! -e "$HOME/jobs" ]
}

@test "stack refuses changed remote evidence, untracked work and merged parents" {
    enable_lane
    refresh
    touch unsaved
    factory reuse --stack 1
    [ "$status" -ne 0 ]
    [[ "$output" == *dirty* ]]
    rm unsaved
    change "$HOME/pr" 'd["head"]["sha"]="d"*40'
    factory reuse --stack 1
    [ "$status" -ne 0 ]
    change "$HOME/pr" 'd["head"]["sha"]=os.environ["HEAD_SHA"]'
    ready
    factory reuse --stack 1
    [ "$status" -ne 0 ]
    unchanged
}

@test "standalone local Git can park and reset without GitHub, automation, a model or a profile" {
    rm "$BATS_TEST_TMPDIR/stub-bin/git" "$PROFILE"
    git remote remove origin
    factory reuse --enable --git-only
    [ "$status" -eq 0 ]
    factory reuse --park
    [ "$status" -ne 0 ]
    [[ "$output" == *"merged"* ]]
    git -C "$ROOT" merge -q --ff-only topic
    factory reuse --park
    [ "$status" -eq 0 ]
    factory reuse --reset
    [ "$status" -eq 0 ]
    [ "$(git branch --show-current)" = IO-123-ledger-reporting ]
    [ ! -e "$HOME/calls" ]
    [ ! -e "$HOME/jobs" ]
}

@test "a clean detached worktree at a configured base enrolls once and can run the queue" {
    git -C "$HOME/upstream" branch trunk "$HEAD_SHA"
    git fetch -q origin
    change "$PROFILE" 'd.update(reuse_base="trunk")'
    git -C "$ROOT" worktree add -q --detach "$CODE/new" origin/trunk
    cd "$CODE/new"
    enable_lane
    factory lanes --json
    printf '%s' "$output" | python3 -c 'import json,sys; assert any(x.get("reuse")=="parked" for x in json.load(sys.stdin))'
    factory reuse --next
    [ "$status" -eq 0 ]
    [ "$(cat "$HOME/jobs")" = $'build\nreview' ]
    factory resume
    [ "$status" -eq 0 ]
    [ "$(wc -l < "$HOME/jobs")" -eq 2 ]
}

@test "a changed stack parent blocks a child build and park requires the entire stack" {
    enable_lane
    refresh
    factory reuse --stack 1
    [ "$status" -eq 0 ]
    git branch -f topic HEAD^
    factory run
    [ "$status" -ne 0 ]
    [[ "$output" == *"parent changed"* ]]
    factory reuse --park
    [ "$status" -ne 0 ]
    [ ! -e "$HOME/jobs" ]
    [ "$(git branch --show-current)" = IO-123-ledger-reporting ]
}

@test "an opted-in managed adapter gets one pinned request, no local task and no duplicate dispatch" {
    mkdir -p "$ROOT/bin"
    touch "$ROOT/bin/agent-grid"
    cat > "$HOME/controller" <<'PY'
#!/usr/bin/env python3
import json,os,sys
d=json.load(sys.stdin)
assert d["operation"]=="stack" and d["target"]=="IO-430"
assert d["head"]==os.environ["HEAD_SHA"] and d["branch"]=="topic"
with open(os.environ["HOME"]+"/requests","a") as f: print(d["request_id"],file=f)
print(json.dumps(dict(request_id=d["request_id"],state="accepted")))
PY
    chmod +x "$HOME/controller"
    change "$PROFILE" 'd.update(reuse_adapter=[os.environ["HOME"]+"/controller"])'
    factory reuse --stack IO-430 --dry-run
    [ "$status" -eq 0 ]
    [ ! -e "$HOME/requests" ]
    factory reuse --stack IO-430
    [ "$status" -eq 0 ]
    [[ "$output" == *accepted* ]]
    factory reuse --stack IO-430
    [ "$(wc -l < "$HOME/requests")" -eq 1 ]
    [ "$(git branch --show-current)" = topic ]
    [ ! -e "$HOME/jobs" ]
    [ ! -e "$HOME/calls" ]
    factory history
    [ "${#lines[@]}" -eq 1 ]
}

@test "managed requests require a matching receipt and block retries until reconciled" {
    cat > "$HOME/controller" <<'PY'
#!/usr/bin/env python3
import json,os,sys
d=json.load(sys.stdin)
with open(os.environ["HOME"]+"/requests","a") as f: print(d["request_id"],file=f)
print('{"state":"accepted","request_id":"wrong"}')
PY
    chmod +x "$HOME/controller"
    change "$PROFILE" 'd.update(reuse_adapter=[os.environ["HOME"]+"/controller"])'
    factory reuse --park
    [ "$status" -ne 0 ]
    [[ "$output" == *unconfirmed* ]]
    factory reuse --reset
    [ "$status" -ne 0 ]
    factory reuse --resolve-request wrong
    [ "$status" -ne 0 ]
    factory reuse --resolve-request "$(cat "$HOME/requests")"
    [ "$status" -eq 0 ]
    factory queue duplicate
    [ "$status" -ne 0 ]
    factory run
    [ "$status" -ne 0 ]
    mkdir -p .claude
    touch .claude/learning-mode
    factory reuse --park
    [ "$status" -ne 0 ]
    [ "$(wc -l < "$HOME/requests")" -eq 1 ]
    [ ! -e "$HOME/jobs" ]
}

@test "Git-only remote lanes cannot automatically skip an untouched task or downgrade GitHub" {
    factory reuse --enable --git-only
    [ "$status" -ne 0 ]
    rm "$BATS_TEST_TMPDIR/stub-bin/git"
    factory reuse --enable
    [ "$status" -ne 0 ]
    factory reuse --enable --git-only
    [ "$status" -eq 0 ]
    factory reuse --reset
    [ "$status" -eq 0 ]
    factory reuse --next
    [ "$status" -ne 0 ]
    [[ "$output" == *"unchanged"* ]]
    factory queue
    [[ "$output" == *"another goal"* ]]
    [ ! -e "$HOME/jobs" ]
}

@test "park revocation retains only the ability to reapprove the verified idle checkout" {
    enable_lane
    ready
    factory reuse --park
    [ "$status" -eq 0 ]
    factory begin unexpected
    [ "$status" -ne 0 ]
    factory reuse --disable
    [ "$status" -eq 0 ]
    factory reuse --reset
    [ "$status" -ne 0 ]
    enable_lane
    factory reuse --reset
    [ "$status" -eq 0 ]
    [ ! -e "$HOME/jobs" ]
}

@test "a three-level stack keeps one history and holds shared branches until the whole stack is idle" {
    rm "$BATS_TEST_TMPDIR/stub-bin/git" "$PROFILE"
    git remote remove origin
    factory reuse --enable --git-only
    [ "$status" -eq 0 ]
    factory reuse --stack 1
    [ "$status" -eq 0 ]
    git commit -q --allow-empty -m child
    child="$(git branch --show-current)"
    factory reuse --stack 2
    [ "$status" -eq 0 ]
    git commit -q --allow-empty -m grandchild
    leaf="$(git branch --show-current)"
    factory reuse --resume 1
    [ "$status" -eq 0 ]
    git -C "$ROOT" merge -q --ff-only topic
    factory reuse --park
    [ "$status" -ne 0 ]
    git -C "$ROOT" merge -q --ff-only "$leaf"
    git worktree add -q "$CODE/busy" "$child"
    touch "$CODE/busy/local"
    factory reuse --park
    [ "$status" -ne 0 ]
    [[ "$output" == *"another worktree"* ]]
    [ -e "$CODE/busy/local" ]
    git -C "$CODE/busy" switch --detach -q
    factory reuse --resume 3
    [ "$status" -eq 0 ]
    [ "$(git branch --show-current)" = "$leaf" ]
    factory reuse --park
    [ "$status" -eq 0 ]
    factory history
    [ "${#lines[@]}" -eq 3 ]
    [ ! -e "$HOME/jobs" ]
}

@test "upgrading a v3.17 lane previews read-only and preserves its approval on first switch" {
    enable_lane
    ready
    # Build the previous schema without requiring SQLite DROP COLUMN.
    export STATE_DB="$(find "$XDG_STATE_HOME" -name tasks.sqlite3 -print -quit)"
    python3 - <<'PY'
import os,sqlite3
with sqlite3.connect(os.environ["STATE_DB"]) as db:
    db.executescript("""
        DROP TRIGGER hold_claim;
        DROP TABLE lane_links;
        DROP TABLE adapter_requests;
        CREATE TABLE old AS SELECT workspace,identity,task,goal,pending,protected FROM reuse_lanes;
        DROP TABLE reuse_lanes;
        ALTER TABLE old RENAME TO reuse_lanes;
    """)
PY
    factory reuse --dry-run
    [ "$status" -eq 0 ]
    python3 - <<'PY'
import os,sqlite3
with sqlite3.connect(os.environ["STATE_DB"]) as db:
    assert 'parked' not in [r[1] for r in db.execute("pragma table_info(reuse_lanes)")]
PY
    factory reuse --park
    [ "$status" -eq 0 ]
    factory reuse --reset
    [ "$status" -eq 0 ]
    [ ! -e "$HOME/jobs" ]
}
