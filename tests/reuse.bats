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
