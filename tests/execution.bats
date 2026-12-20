#!/usr/bin/env bats
setup() {
    load test_helper
    isolate_tmux
    isolate_git
    DEV="$PROJECT_ROOT/dev.zsh"
    REPO="$(make_repo sample)"
    cd "$REPO"
    export LOG="$BATS_TEST_TMPDIR/events"
    mkdir "$LOG"
    cat >"$HOME/adapter" <<'SH'
#!/bin/sh
set -eu
lane=$(git branch --show-current)
echo "$lane $1" >> "$LOG/calls"
case "$1" in
 build)
    cat > "$LOG/$lane.build"
    echo builder-private
    if test -e "$LOG/interrupt"; then
        case "$(ps -p "$PPID" -o comm=)" in
            *[Pp]ython*) kill -INT "$PPID"; sleep 4 ;;
            *) exit 99 ;;
        esac
    fi
    if test -e "$LOG/barrier"; then
        for i in $(seq 1 100); do
            test -e "$LOG/one.build" && test -e "$LOG/two.build" && break
            sleep .05
        done
        test -e "$LOG/one.build" && test -e "$LOG/two.build" || exit 10
        test "$lane" = three || sleep .2
    fi
    for i in $(seq 1 100); do test -e "$LOG/hold" || break; sleep .1; done
    if test -e "$LOG/error"; then exit 5; fi
    echo "$lane" > result
    ;;
 unit) test -e result ;;
 smoke) test ! -e "$LOG/fail" ;;
 review)
    cat > "$LOG/$lane.review"
    if test -e "$LOG/crash"; then
        # This private fixture is a direct child of the scheduler under test.
        case "$(ps -p "$PPID" -o comm=)" in
            *[Pp]ython*) kill -KILL "$PPID" ;;
            *) exit 99 ;;
        esac
    fi
    if test -e "$LOG/mutate"; then echo mutation >> result; fi
    if test -e "$LOG/verdict"; then cat "$LOG/verdict"; else echo APPROVE; fi
    ;;
esac
SH
    PROFILE="$(zsh "$DEV" factory profile --init)"
    cat >"$PROFILE" <<JSON
{"checks":{"unit":["sh","$HOME/adapter","unit"],"smoke":["sh","$HOME/adapter","smoke"]},
 "automation":{"jobs":2,"build":["sh","$HOME/adapter","build"],"review":["sh","$HOME/adapter","review"]}}
JSON
}
teardown() { teardown_tmux; }
factory() { run zsh "$DEV" factory "$@"; }
begin_task() { zsh "$DEV" factory begin 'fix ledger' --accept 'balanced cents'; }
lanes() {
    for lane in one two three; do git worktree add -q -b "$lane" "$CODE/$lane"; done
    zsh "$DEV" factory queue 'handover' 'fix ledger' 'ledger reports'
    paths=(--lane ../one --lane ../two --lane ../three)
}

@test "run progresses through checks and a fresh blind review exactly once" {
    begin_task
    zsh "$DEV" factory handoff private-note
    factory run --dry-run
    [ "$status" -eq 0 ] && [ ! -f "$LOG/calls" ]
    factory run
    [ "$status" -eq 0 ]
    [ "$(cat "$LOG/calls")" = $'main build\nmain unit\nmain smoke\nmain review' ]
    grep -q private-note "$LOG/main.build"
    grep -q 'balanced cents' "$LOG/main.review"
    ! grep -Eq 'private-note|builder-private' "$LOG/main.review"
    factory status --json
    [[ "$output" == *'"state": "approved"'* && "$output" == *'"unit": "working-tree"'* ]]
    factory resume
    [ "$status" -eq 0 ]
    factory run
    [ "$status" -ne 0 ]
    [ "$(wc -l < "$LOG/calls")" -eq 4 ]
}

@test "three queued goals use two slots, one goal per linked lane" {
    lanes
    touch "$LOG/barrier"
    factory run "${paths[@]}"
    [ "$status" -eq 0 ]
    grep -q handover "$LOG/one.build"
    grep -q 'fix ledger' "$LOG/two.build"
    grep -q 'ledger reports' "$LOG/three.build"
    awk '/review/{done++} /three build/{if (!done) exit 1}' "$LOG/calls"
    [ "$(wc -l < "$LOG/calls")" -eq 12 ]
    factory queue --json
    [ "$output" = '[]' ]
}

@test "validation is atomic for dirty, duplicate or foreign lanes" {
    lanes
    touch ../two/edit
    factory run "${paths[@]}"
    [ "$status" -ne 0 ]
    factory run --lane ../one --lane ../one
    [ "$status" -ne 0 ]
    make_repo foreign
    factory run --lane ../one --lane ../foreign
    [ "$status" -ne 0 ]
    factory queue
    [ "${#lines[@]}" -eq 3 ]
    [ ! -f "$LOG/calls" ]
}

@test "failed check blocks review and retry preserves successful steps" {
    begin_task
    touch "$LOG/fail"
    factory run
    [ "$status" -ne 0 ]
    [ ! -e "$LOG/main.review" ]
    rm "$LOG/fail"
    factory resume
    [ "$status" -ne 0 ]
    factory resume --retry
    [ "$status" -eq 0 ]
    [ "$(cat "$LOG/calls")" = $'main build\nmain unit\nmain smoke\nmain smoke\nmain review' ]
}

@test "pause before review, detect untracked changes and recheck without rebuilding" {
    begin_task
    factory run --through checks
    [ "$status" -eq 0 ]
    [ ! -e "$LOG/main.review" ]
    echo changed > result
    factory resume
    [ "$status" -ne 0 ]
    [ ! -e "$LOG/main.review" ]
    factory resume --recheck
    [ "$status" -eq 0 ]
    [ "$(grep -c build "$LOG/calls")" -eq 1 ]
    [ "$(grep -c unit "$LOG/calls")" -eq 2 ]
    echo changed_again > result
    factory status --json
    [[ "$output" == *'"state": "stale"'* ]]
}

@test "changes requested require an explicit fix and recheck, never automatic repair loops" {
    begin_task
    echo 'CHANGES: cents off at result:1' > "$LOG/verdict"
    factory run
    [ "$status" -ne 0 ]
    factory status
    [[ "$output" == *'cents off'* ]]
    rm "$LOG/verdict"
    factory resume --retry
    [ "$status" -ne 0 ]
    echo fixed > result
    factory resume --recheck
    [ "$status" -eq 0 ]
    [ "$(grep -c review "$LOG/calls")" -eq 2 ]
}

@test "unknown verdict and reviewer writes cannot approve" {
    begin_task
    echo 'maybe APPROVE' > "$LOG/verdict"
    factory run
    [ "$status" -ne 0 ]
    rm "$LOG/verdict"
    touch "$LOG/mutate"
    factory resume --retry
    [ "$status" -ne 0 ]
    factory status
    [[ "$output" != *approved* ]]
}

@test "externally managed and learning projects never start automated work" {
    begin_task
    for marker in bin/agent-grid .agents/skills/harness-task/SKILL.md .claude/skills/rcl-converge/SKILL.md .claude/learning-mode; do
        mkdir -p "$(dirname "$marker")"
        touch "$marker"
        git add "$marker" && git commit -qm marker
        factory run
        [ "$status" -ne 0 ]
        [[ "$output" == *"automation disabled"* ]]
        git rm -q "$marker" && git commit -qm removed
    done
    [ ! -f "$LOG/calls" ]
}

@test "Codex-only profile runs two ephemeral sessions with different permissions" {
    cat > "$PROFILE" <<'JSON'
{"automation":{"build":"codex","review":"codex"},"checks":{"unit":["test","-e","source"]}}
JSON
    cat > "$BATS_TEST_TMPDIR/stub-bin/codex" <<'SH'
#!/bin/sh
cat >/dev/null
echo "$*" >> "$LOG/calls"
case "$*" in
    "exec --ephemeral --sandbox workspace-write -") touch source ;;
    "exec --ephemeral --sandbox read-only -") echo APPROVE ;;
    *) exit 13 ;;
esac
SH
    begin_task
    factory run
    [ "$status" -eq 0 ]
    [ "$(wc -l < "$LOG/calls")" -eq 2 ]
    factory timeline --json
    printf '%s' "$output" | python3 -c '
import json,sys
events=json.load(sys.stdin)
assert [r["runner"] for r in events if r["state"]=="running"]==["codex","test","codex"]
assert events[-1]["state"]=="approved"'
}

@test "a second scheduler and task replacement cannot race an active lane" {
    begin_task
    touch "$LOG/hold"
    zsh "$DEV" factory run >"$LOG/output" 2>&1 &
    worker=$!
    for i in $(seq 1 120); do [ -f "$LOG/main.build" ] && break; sleep .1; done
    [ -f "$LOG/main.build" ]
    factory run
    [ "$status" -ne 0 ]
    factory begin replace --new
    [ "$status" -ne 0 ]
    rm "$LOG/hold"
    wait "$worker"
    [ "$(grep -c build "$LOG/calls")" -eq 1 ]
}

@test "loss of the scheduler during review leaves no inferred verdict or automatic replay" {
    begin_task
    touch "$LOG/crash"
    factory run
    [ "$status" -ne 0 ]
    rm "$LOG/crash"
    factory status --json
    [[ "$output" == *'"state": "interrupted"'* ]]
    factory resume
    [ "$status" -ne 0 ]
    [ "$(grep -c review "$LOG/calls")" -eq 1 ]
    factory resume --retry
    [ "$status" -eq 0 ]
    [ "$(grep -c review "$LOG/calls")" -eq 2 ]
    [ "$(grep -c build "$LOG/calls")" -eq 1 ]
}

@test "check definitions and staged edits invalidate saved evidence" {
    begin_task
    factory run --through checks
    [ "$status" -eq 0 ]
    git add result
    factory resume
    [ "$status" -ne 0 ]
    factory resume --recheck --through checks
    [ "$status" -eq 0 ]
    sed 's/"smoke":\[.*\]/"smoke":["true"]/' "$PROFILE" > "$PROFILE.tmp"
    mv "$PROFILE.tmp" "$PROFILE"
    factory resume
    [ "$status" -ne 0 ]
    [ ! -f "$LOG/main.review" ]
    factory resume --recheck
    [ "$status" -eq 0 ]
    [ "$(grep -c build "$LOG/calls")" -eq 1 ]
}

@test "invalid profiles and non-build tasks are refused without invoking commands" {
    factory begin teach --mode coach
    factory run
    [ "$status" -ne 0 ]
    for settings in '{"jobs":0}' '{"build":"codex","review":"codex","jobs":true}' '{"build":"echo hi","review":"codex"}'; do
        echo "{\"checks\":{\"quick\":[\"true\"]},\"automation\":$settings}" >"$PROFILE"
        factory doctor
        [ "$status" -ne 0 ]
    done
    [ ! -f "$LOG/calls" ]
}

@test "existing tmux popup reserves its lane even if the screen looks idle" {
    begin_task
    run_grid "$REPO"
    stamp="$(tmux show-options -wqv -t '=dev-sample-grid:1' @dev_ws_id)"
    [ -n "$stamp" ]
    tmux new-session -d -s existing
    tmux set-option -w -t '=existing:' @dev_popup_kind ai
    tmux set-option -w -t '=existing:' @dev_ws_id "$stamp"
    factory run
    [ "$status" -ne 0 ]
    [[ "$output" == *'in use'* ]]
    [ ! -f "$LOG/calls" ]
}

@test "a later manual check failure blocks a pending review" {
    begin_task
    factory run --through checks
    [ "$status" -eq 0 ]
    touch "$LOG/fail"
    factory check smoke
    [ "$status" -ne 0 ]
    factory resume
    [ "$status" -ne 0 ]
    [ ! -f "$LOG/main.review" ]
    rm "$LOG/fail"
    factory resume --recheck
    [ "$status" -eq 0 ]
    [ "$(grep -c build "$LOG/calls")" -eq 1 ]
}

@test "interrupted builder edits can go directly to checks after operator inspection" {
    begin_task
    touch "$LOG/error"
    factory run
    [ "$status" -ne 0 ]
    factory resume --recheck
    [ "$status" -ne 0 ]
    [ ! -f "$LOG/main.review" ]
    echo 'finished manually' >result
    factory resume --recheck
    [ "$status" -eq 0 ]
    [ "$(grep -c build "$LOG/calls")" -eq 1 ]
}

@test "multi-lane pause and resume across invocations skips builders and leaves extra goals queued" {
    lanes
    factory run --through build --lane ../one --lane ../two
    [ "$status" -eq 0 ]
    [ "$(wc -l < "$LOG/calls")" -eq 2 ]
    factory queue
    [[ "$output" == '3  ledger reports' ]]
    factory resume --lane ../two --lane ../one
    [ "$status" -eq 0 ]
    [ "$(grep -c build "$LOG/calls")" -eq 2 ]
    [ "$(grep -c review "$LOG/calls")" -eq 2 ]
    [ ! -f ../three/result ]
}

@test "oversized review output never gets parsed as a positive verdict" {
    begin_task
    printf 'APPROVE%2200s\n' ' ' > "$LOG/verdict"
    factory run
    [ "$status" -ne 0 ]
    [[ "$output" == *'Invalid verdict'* ]]
}

@test "missing reviewer stops preflight before paying for a build or claiming work" {
    lanes
    sed 's/"review":\["sh"/"review":["no-dsm-reviewer-available"/' "$PROFILE" >"$PROFILE.tmp"
    mv "$PROFILE.tmp" "$PROFILE"
    factory run "${paths[@]}"
    [ "$status" -ne 0 ]
    [[ "$output" == *'no-dsm-reviewer-available'* ]]
    factory queue
    [ "${#lines[@]}" -eq 3 ]
    [ ! -f "$LOG/calls" ]
}

@test "changing only the slot count does not consume another review" {
    begin_task
    factory run
    [ "$status" -eq 0 ]
    sed 's/"jobs":2/"jobs":1/' "$PROFILE" >"$PROFILE.tmp"
    mv "$PROFILE.tmp" "$PROFILE"
    factory resume
    [ "$status" -eq 0 ]
    [ "$(grep -c review "$LOG/calls")" -eq 1 ]
    factory recent --json
    [[ "$output" == *'"last_state": "approved"'* && "$output" != *'builder-private'* ]]
}

@test "graceful interruption stops the child and leaves waiting lanes resumable" {
    lanes
    sed 's/"jobs":2/"jobs":1/' "$PROFILE" >"$PROFILE.tmp"
    mv "$PROFILE.tmp" "$PROFILE"
    touch "$LOG/interrupt"
    factory run "${paths[@]}"
    [ "$status" -ne 0 ]
    [ "$(wc -l < "$LOG/calls")" -eq 1 ]
    [ ! -f ../one/result ]
    rm "$LOG/interrupt"
    factory resume --retry "${paths[@]}" --through build
    [ "$status" -eq 0 ]
    [ "$(grep -c build "$LOG/calls")" -eq 4 ]
}


@test "a failed scheduler check retains its exit for status and retro across a retry" {
    begin_task
    touch "$LOG/fail"
    factory run
    [ "$status" -ne 0 ]
    [ ! -e "$LOG/main.review" ]
    factory status --json
    echo "$output"
    [[ "$output" == *'"smoke": "failed"'* ]]
    factory retro --json
    python3 -c 'import json,sys; a=json.load(sys.stdin)["checks"]["smoke"]; assert (a["runs"],a["failures"],a["recovered_tasks"])==(1,1,0)' <<<"$output"
    rm "$LOG/fail"
    factory resume --retry
    [ "$status" -eq 0 ]
    factory retro --json
    python3 -c 'import json,sys; a=json.load(sys.stdin)["checks"]["smoke"]; assert (a["runs"],a["failures"],a["recovered_tasks"])==(2,1,1)' <<<"$output"
    [ "$(grep -c ' build$' "$LOG/calls")" -eq 1 ]
    [ "$(grep -c ' review$' "$LOG/calls")" -eq 1 ]
}
