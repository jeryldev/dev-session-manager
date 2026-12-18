#!/usr/bin/env bats
# Local workflows, no network or provider calls.
setup() {
    load test_helper
    isolate_tmux
    isolate_git
    DEV="$PROJECT_ROOT/dev.zsh"
    REPO="$(make_repo pilot)"
    cd "$REPO"
}
teardown() { teardown_tmux; }
factory() { run zsh "$DEV" factory "$@"; }

@test "status and history do not create a database or profile when browsing" {
    factory status --json
    [ "$output" = '{"task": null}' ]
    factory history
    [ "$status" -eq 0 ]
    [ ! -e "$XDG_STATE_HOME/dev-session-manager/factory" ]
    [ ! -e "$XDG_CONFIG_HOME/dev-session-manager/factory" ]
}

@test "one-line goal is stored as acceptance once and profile mode stays local to this clone" {
    factory profile --init
    echo '{"mode":"teach"}' > "$output"
    factory begin "Keep busy tabs during prune"
    [ "$status" -eq 0 ]
    factory brief
    [[ "$output" == *tutorial* ]]
    [ "$(grep -c 'Keep busy tabs' <<<"$output")" -eq 1 ]
    factory status --json
    [[ "$output" == *'"acceptance": "Keep busy tabs during prune"'* ]]
    factory begin "Audit" --mode build --kind investigate --new
    [[ "$output" == *review* ]]
    cd "$(make_repo second)"
    factory begin "Fix totals"
    [[ "$output" == *build* ]]
}

@test "compact brief collapses aliases and repeated checks while preserving full local history" {
    echo 'guidance body must stay local' >AGENTS.md
    ln -s AGENTS.md CLAUDE.md
    factory begin "Fix rounding" --accept "Total is exact"
    factory handoff "Old detail"
    factory handoff "Current state and outstanding blockers"
    for i in 1 2 3; do factory check totals -- false; done
    factory check totals -- true
    factory brief
    [ "$status" -eq 0 ]
    [[ "$output" == *AGENTS.md* && "$output" != *CLAUDE.md* && "$output" != *'guidance body'* ]]
    [[ "$output" == *'Current state'* && "$output" != *'Old detail'* && "$output" == *'--full'* ]]
    [[ "$output" == *'exit 0'* && "$output" != *'exit 1'* ]]
    factory brief --full
    [[ "$output" == *'Old detail'* && "$output" == *'exit 1'* ]]
    factory brief --stats
    printf '%s' "$output" | python3 -c 'import json,sys
d=json.load(sys.stdin)
assert 0 < d["bytes"] < d["full_bytes"] and d["omitted_checks"] == 3 and d["omitted_handoffs"] == 1'
    factory status --json
    [[ "$output" == *'Old detail'* ]]
}

@test "Agent Grid and Harness keep ownership of delivery without running scripts or copying playbooks" {
    mkdir -p bin .agents/skills/{grid-controller,harness-task,rcl-converge}
    touch .agents/skills/{grid-controller,harness-task,rcl-converge}/SKILL.md
    printf '#!/bin/sh\ntouch "$HOME/ran"\n' >bin/agent-grid
    chmod +x bin/agent-grid
    git add bin .agents && git commit -qm managed
    git worktree add -qb lane "$CODE/lane"
    cd "$CODE/lane"
    factory doctor --json
    [[ "$output" == *'"owner": "agent-grid"'* && "$output" == *'"harness": true'* && "$output" == *'"rcl": true'* ]]
    factory begin 'Check balances' --accept 'Never duplicate money'
    [ "$status" -eq 0 ]
    factory brief
    [[ "$output" == *'Agent Grid'* && "$output" == *'harness-task'* && "$output" != *'implement the smallest fix'* ]]
    run_grid "$REPO"
    run zsh "$DEV" agent start 2 --factory --cmd codex
    [ "$status" -ne 0 ]
    [[ "$output" == *'Agent Grid'* ]]
    [ ! -e "$HOME/ran" ]
    ! tmux list-sessions -F '#{session_name}' | grep '^ai-'
    run zsh "$DEV" board --json
    [[ "$output" == *'"owner": "agent-grid"'* ]]
}

fake_agent() {
    cat >"$BATS_TEST_TMPDIR/fake" <<'SH'
stty -echo
echo started >>"$HOME/starts"
printf '────\n❯ '
while IFS= read -r msg; do
    printf '%s\n' "$msg" >>"$HOME/sends"
    if [ ! -f "$HOME/silent" ]; then
        printf '\n❯ %s\n────\n❯ ' "$msg"
    fi
done
SH
    export DEV_AGENT_LAUNCH_CMD="sh '$BATS_TEST_TMPDIR/fake'"
    run_grid "$REPO"
    factory begin "Fix totals" --accept "Rows sum to total"
    [ "$status" -eq 0 ]
}

@test "racing starts, duplicate sends and changed handoffs send the same work only once" {
    fake_agent
    zsh "$DEV" agent start 1 --factory --cmd codex >"$HOME/first" 2>&1 &
    first=$!
    zsh "$DEV" agent start 1 --factory --cmd codex >"$HOME/second" 2>&1 &
    second=$!
    wait "$first" || true
    wait "$second" || true
    cat "$HOME/first" "$HOME/second"
    [ "$(grep -c started "$HOME/starts")" = 1 ]
    [ "$(wc -l <"$HOME/sends")" -eq 1 ]
    run zsh "$DEV" agent start 1 --factory
    [[ "$output" == *'Already delivered'* ]]
    [ "$(wc -l <"$HOME/sends")" -eq 1 ]
    factory handoff "Inspect cents"
    run zsh "$DEV" agent start 1 --factory
    [ "$status" -eq 0 ]
    [ "$(wc -l <"$HOME/sends")" -eq 2 ]
    run zsh "$DEV" agent start 1 --factory --resend
    [ "$status" -eq 0 ]
    [ "$(wc -l <"$HOME/sends")" -eq 3 ]
    factory status --json
    [[ "$output" == *'"delivery"'* && "$output" == *'"delivered"'* ]]
    [[ "$output" != *'Read and follow'* ]]
}

@test "an unconfirmed delivery is held across CLI restarts until explicitly retried" {
    fake_agent
    touch "$HOME/silent"
    run zsh "$DEV" agent start 1 --factory
    [ "$status" -ne 0 ]
    [[ "$output" == *'Not confirmed'* ]]
    factory handoff 'New detail'
    run zsh "$DEV" agent start 1 --factory
    [ "$status" -ne 0 ]
    [[ "$output" == *'unconfirmed'* && "$output" == *'--resend'* ]]
    [ "$(wc -l <"$HOME/sends")" -eq 1 ]
    mv "$HOME/silent" "$HOME/retry"
    run zsh "$DEV" agent start 1 --factory --resend
    [ "$status" -eq 0 ]
    [ "$(wc -l <"$HOME/sends")" -eq 2 ]
}

@test "local queue ignores duplicate pasted lines across worktrees, taking one never dispatches" {
    printf 'Fix overpayment\n\nReport refunds\nFix overpayment\n' | zsh "$DEV" factory queue --stdin
    factory queue --json
    [ "$status" -eq 0 ]
    printf '%s' "$output" | python3 -c 'import json,sys
assert [r["goal"] for r in json.load(sys.stdin)] == ["Fix overpayment","Report refunds"]'
    git worktree add -qb second "$CODE/lane"
    cd "$CODE/lane"
    factory take 2 --mode coach
    [ "$status" -eq 0 ]
    [[ "$output" == *'Report refunds'* && "$output" == *coach* ]]
    factory take 1
    [ "$status" -ne 0 ]
    cd "$REPO"
    factory take 2
    [ "$status" -ne 0 ]
    factory queue --json
    [[ "$output" == *'Fix overpayment'* && "$output" != *'Report refunds'* ]]
    factory status --json
    [ "$output" = '{"task": null}' ]
    factory recent --json
    printf '%s' "$output" | python3 -c 'import json,sys
r,=json.load(sys.stdin)
assert r["branch"]=="second" and r["goal"]=="Report refunds"'
    [ -z "$(tmux list-sessions 2>/dev/null || true)" ]
}

@test "managed repositories direct new assignments to the existing controller" {
    mkdir -p bin && touch bin/agent-grid
    factory queue 'Do not duplicate the tracker'
    [ "$status" -ne 0 ]
    [[ "$output" == *'Agent Grid'* ]]
    [ ! -e "$XDG_STATE_HOME/dev-session-manager/factory" ]
}

@test "recent survives a closed grid and omits archived tasks and private notes" {
    factory begin "Old goal"
    factory begin "Resume task" --new
    factory handoff 'secret note'
    factory check repro -- false
    run_grid "$REPO"
    tmux kill-session -t '=dev-pilot-grid'
    cd "$HOME"
    factory recent --json
    [ "$status" = 0 ]
    [[ "$output" == *'Resume task'* && "$output" != *'Old goal'* && "$output" != *'secret note'* ]]
    printf '%s' "$output" | python3 -c 'import json,sys
r,=json.load(sys.stdin)
assert r["last_check"]=="repro" and r["exit"]==1'
    [ -z "$(tmux list-sessions 2>/dev/null || true)" ]
}

@test "guarded PR status delegates only an explicit dry run from a trusted primary checkout" {
    mkdir -p bin
    cat >bin/guarded-merge <<'SH'
#!/bin/sh
printf '%s %s\n' "$PWD" "$*" >>"$HOME/guard-calls"
[ "$#" = 2 ] && [ "$2" = --dry-run ] || exit 99
echo "Existing guard for $1"
[ "$1" = 7 ]
SH
    chmod +x bin/guarded-merge
    git add bin && git commit -qm fixture
    git worktree add -qb review "$CODE/review"
    cd "$CODE/review"
    echo "exit 99" > bin/guarded-merge
    factory gate 7
    [ "$status" -ne 0 ]
    [[ "$output" == *guarded_merge* ]]
    factory profile --init
    echo '{"guarded_merge":true}' > "$output"
    factory doctor --json
    [[ "$output" == *'"guarded_merge": true'* ]]
    factory status
    factory gate --wait
    [ "$status" -ne 0 ]
    factory gate -1
    [ "$status" -ne 0 ]
    [ ! -e "$HOME/guard-calls" ]
    factory gate 7
    [ "$status" -eq 0 ]
    [[ "$output" == *'Existing guard for 7'* ]]
    [ "$(cat "$HOME/guard-calls")" = "$REPO 7 --dry-run" ]
    factory gate 8
    [ "$status" -eq 1 ]
    [[ "$output" == *'Existing guard for 8'* ]]
    [ ! -e "$XDG_STATE_HOME/dev-session-manager/factory" ]
}

@test "no agent receives a stale brief after the target HEAD moves during launch" {
    fake_agent
    mv "$BATS_TEST_TMPDIR/fake" "$BATS_TEST_TMPDIR/show-prompt"
    printf 'git commit -q --allow-empty -m changed && exec sh "%s/show-prompt"\n' "$BATS_TEST_TMPDIR" >"$BATS_TEST_TMPDIR/fake"
    run zsh "$DEV" agent start 1 --factory
    echo "$output"
    [ "$(git log -1 --format=%s)" = changed ]
    [ "$status" -ne 0 ]
    [[ "$output" == *'Workspace changed'* ]]
    [ ! -e "$HOME/sends" ]
}

@test "a task cannot be replaced while its brief is starting an agent" {
    fake_agent
    mv "$BATS_TEST_TMPDIR/fake" "$BATS_TEST_TMPDIR/show-prompt"
    cat >"$BATS_TEST_TMPDIR/fake" <<'SH'
touch "$HOME/starting"
while [ ! -f "$HOME/proceed" ]; do sleep .05; done
exec sh "$(dirname "$0")/show-prompt"
SH
    zsh "$DEV" agent start 1 --factory >"$HOME/out" 2>&1 3>&- &
    pid=$!
    for i in {1..100}; do [ -e "$HOME/starting" ] && break; sleep .1; done
    [ -e "$HOME/starting" ]
    factory begin "Different task" --new
    touch "$HOME/proceed"
    wait "$pid"
    [ "$status" -ne 0 ]
    [[ "$output" == *'delivery is in progress'* ]]
    factory status
    [[ "$output" == *'Fix totals'* ]]
}

@test "compact history never grows beyond full history for short repeated checks" {
    factory begin "Two runs"
    factory check compile -- true
    factory check compile -- true
    factory brief --stats
    printf '%s' "$output" | python3 -c 'import json,sys
r=json.load(sys.stdin)
assert r["bytes"] <= r["full_bytes"], r'
}

@test "pure instruction forwarding is collapsed while provider-specific instructions stay separate" {
    echo 'Root instructions' >AGENTS.md
    echo '@AGENTS.md' >CLAUDE.md
    factory begin "Forward only once"
    factory brief
    [[ "$output" == *AGENTS.md* && "$output" != *CLAUDE.md* ]]
    echo 'Specific instructions' >>CLAUDE.md
    factory brief
    [[ "$output" == *AGENTS.md* && "$output" == *CLAUDE.md* ]]
}
