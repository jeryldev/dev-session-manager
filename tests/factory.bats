#!/usr/bin/env bats
# Exercise the installed single-file CLI from real, disposable checkouts.
setup() {
    load test_helper
    isolate_tmux
    isolate_git
    REPO="$(make_repo "my project")"
    cp "$PROJECT_ROOT/dev.zsh" "$BATS_TEST_TMPDIR/dev"
    DEV="$BATS_TEST_TMPDIR/dev"
    cd "$REPO"
}

teardown() { teardown_tmux; }

factory() { run zsh "$DEV" factory "$@"; }
begin_task() {
    factory begin 'Fix cents' --accept 'Shares sum to 101 cents' "$@"
    [ "$status" -eq 0 ]
}
profile_path() {
    factory profile --init
    [ "$status" -eq 0 ]
    PROFILE="$output"
    [ -f "$PROFILE" ]
}

@test "doctor discovers project guidance and refuses to assume a main checkout is provisioned" {
    mkdir -p bin .agents/skills docs/rules .claude
    touch AGENTS.md CLAUDE.md mix.exs .claude/learning-mode
    printf '#!/bin/sh\ntouch ran\n' >bin/agent-grid
    chmod +x bin/agent-grid
    factory doctor --json
    [ "$status" -eq 0 ]
    printf '%s' "$output" | python3 -c '
import sys,json
d=json.load(sys.stdin)
assert set(["AGENTS.md","CLAUDE.md","docs/rules",".agents/skills"]) <= set(d["guidance"])
assert d["linked_only"] and not d["linked"] and d["learning_marker"]'
    factory begin "Build" --accept working
    [ "$status" -ne 0 ]
    [[ "$output" == *worktree* ]]
    begin_task --mode review
    factory check tests -- true
    [ "$status" -ne 0 ]
    [ ! -e ran ]
}

@test "doctor highlights masked provisioning and retired role references without printing hooks" {
    mkdir -p bin "$HOME/.claude/"{hooks,agents-retired,skills/feature-dev-workflow}
    touch bin/agent-grid "$HOME/.claude/agents-retired/old-reviewer.md"
    chmod +x bin/agent-grid
    echo 'mix compile' > "$HOME/.claude/hooks/elixir-stop-check.sh"
    echo 'use old-reviewer' > "$HOME/.claude/skills/feature-dev-workflow/SKILL.md"
    export DEV_WORKTREE_CREATE_CMD='bin/agent-grid worktree provision secret_value || true'
    factory doctor --claude
    [[ "$output" == *provision* && "$output" == *old-reviewer* && "$output" == *heavy* ]]
    [[ "$output" != *secret_value* ]]
}

@test "worktree-specific task, profile shared across linked worktrees, notes and archived runs" {
    profile_path
    echo '{"workflow":["Review the allocation ledger"]}' > "$PROFILE"
    begin_task
    factory handoff 'Inspect the remainder on row 4'
    [ "$status" -eq 0 ]
    git worktree add -q -b second "$CODE/other"
    cd "$CODE/other"
    factory status
    [[ "$output" != *"Fix cents"* ]]
    factory begin 'Other' --accept 'one result'
    factory brief
    [[ "$output" == *"Review the allocation ledger"* && "$output" != *"Inspect the remainder"* ]]
    cd "$REPO"
    factory begin 'Overwrite' --accept refusal
    [ "$status" -ne 0 ]
    factory brief --save
    [ "$status" -eq 0 ]
    [ -f "$output" ]
    grep -F 'Inspect the remainder on row 4' "$output"
    grep -F 'Shares sum to 101 cents' "$output"
    factory begin 'Next' --accept 'one' --new
    [ "$status" -eq 0 ]
    factory history
    [[ "$output" == *"Fix cents"* && "$output" == *Next* ]]
    [ -z "$(git status --porcelain)" ]
}

@test "factory captures red and green exit codes, never certifies dirty or changed HEAD" {
    begin_task
    factory check test -- sh -c 'exit 17'
    [ "$status" -eq 17 ]
    factory check test -- true
    [ "$status" -eq 0 ]
    factory status --json
    printf '%s' "$output" | python3 -c '
import json,sys
s=json.load(sys.stdin)
assert [r["exit"] for r in s["checks"]]==[17,0]
assert s["results"]["test"]=="passed"'
    touch new-file
    factory status --json
    [[ "$output" == *'"test": "stale"'* ]]
    factory check test -- true
    factory status --json
    [[ "$output" == *'"test": "working-tree"'* ]]
    git add new-file && git commit -qm next
    factory status --json
    [[ "$output" == *'"test": "stale"'* ]]
    factory check test -- true
    git commit -q --allow-empty -m more
    factory status --json
    [[ "$output" == *'"test": "stale"'* ]]
}

@test "named checks run as literal arguments from the root, no command substitution or overrides" {
    profile_path
    echo '{"checks":{"unit":["printf","%s","$(touch injected)"]}}' > "$PROFILE"
    factory profile --init
    [ "$status" -ne 0 ]
    begin_task
    mkdir nested && cd nested
    factory check unit -- true
    [ "$status" -ne 0 ]
    factory check unit
    [ "$status" -eq 0 ]
    [[ "$output" == *'$(touch injected)'* ]]
    [ ! -e "$REPO/injected" ]
    factory status --json
    [[ "$output" == *'"unit": "passed"'* ]]
    echo '{"checks":{"unit":["false"]}}' > "$PROFILE"
    factory status --json
    [[ "$output" == *'"unit": "stale"'* ]]
    factory check unit
    [ "$status" -eq 1 ]
}

@test "coach and teach modes distinguish learner-written code from a worked tutorial" {
    begin_task --mode coach
    factory brief
    [[ "$output" == *"learner writes"* && "$output" == *"predict"* ]]
    begin_task --mode teach --new
    factory brief
    [[ "$output" == *"tutorial"* && "$output" == *"expected output"* ]]
}

@test "practice hides the answer and only explicitly promoted lessons enter future briefs" {
    begin_task
    factory learn 'Round once after summing' --exercise 'Where should rounding happen?'
    [ "$status" -eq 0 ]
    factory practice
    [[ "$output" == *"Where should rounding happen?"* && "$output" != *"Round once"* ]]
    factory practice 1 --reveal
    [[ "$output" == *"Round once"* ]]
    factory practice 1 --grade good
    [ "$status" -eq 0 ]
    factory practice
    [[ "$output" != *"Where should rounding happen?"* ]]
    factory brief
    [[ "$output" != *"Round once"* ]]
    factory promote 1
    [ "$status" -eq 0 ]
    begin_task --new
    factory brief
    [[ "$output" == *"Round once"* ]]
    other="$(make_repo fresh)"
    cd "$other" && begin_task
    factory brief
    [[ "$output" != *"Round once"* ]]
    cd "$REPO"
    factory retire 1
    factory brief
    [[ "$output" != *"Round once"* ]]
}

@test "invalid profile settings and invalid flags fail closed" {
    profile_path
    echo '{"checks":{"test":"echo wrong"}}' > "$PROFILE"
    factory begin 'Build' --accept 'works'
    [ "$status" -ne 0 ]
    [[ "$output" == *"checks"* ]]
    echo '{"workfloww":[]}' > "$PROFILE"
    factory status
    [ "$status" -ne 0 ]
    factory status --typo
    [ "$status" -ne 0 ]
    [[ "$output" != *Traceback* ]]
}

@test "a tab gets the task from its own workspace, with the requested agent and review mode" {
    REPO="$(make_repo portal)"
    cd "$REPO"
    begin_task
    git worktree add -q -b feature "$CODE/feature"
    cat > "$BATS_TEST_TMPDIR/agent.sh" <<'SH'
stty -echo
printf '────\n❯ '
while IFS= read -r line; do
    printf '%s\n' "$line" > "$HOME/got"
    printf '\n❯ %s\n────\n❯ ' "$line"
done
SH
    export DEV_AGENT_LAUNCH_CMD="sh '$BATS_TEST_TMPDIR/agent.sh'"
    run_grid "$REPO"
    run zsh "$DEV" agent start 2 --factory --cmd codex
    [ "$status" -ne 0 ]
    [[ "$output" == *"No matching task"* ]]
    [ -z "$(tmux show-options -w -t '=dev-portal-grid:2' -qv @dev_ai_cmd)" ]
    cd "$CODE/feature"
    factory begin "Investigate reports" --accept 'Proof for a missing invoice'
    [ "$status" -eq 0 ]
    cd "$REPO"
    run zsh "$DEV" agent start 2 --cmd codex --factory --review
    echo "$output"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Delivered"* ]]
    file="$(sed 's/^Read and follow the instructions in //' "$HOME/got")"
    grep -F 'Investigate reports' "$file"
    grep -F 'Read only' "$file"
    ! grep -F 'Fix cents' "$file"
}

@test "retro distinguishes repeated failures across tasks and never promotes automatically" {
    begin_task
    factory check compile -- false
    factory check compile -- false
    factory check compile -- true
    factory learn "Review generated files" --exercise "What drifted?"
    factory retro --json
    [[ "$output" == *'"failed_tasks": 1'* ]]
    begin_task --new
    factory check compile -- false
    factory retro --json
    printf '%s' "$output" | python3 -c '
import json,sys
r=json.load(sys.stdin)
assert r["checks"]["compile"]=={"runs":4,"failures":3,"failed_tasks":2,"recovered_tasks":1}
assert r["lessons"]=={"candidate":1},r'
    factory brief
    [[ "$output" != *"Review generated files"* ]]
}

@test "a check changing branches cannot certify the original task" {
    begin_task
    git branch side
    factory check tests -- git switch -q side
    git switch -q main
    factory status --json
    [[ "$output" == *'"tests": "stale"'* ]]
}

@test "required project files gate builds, brief delivery and checks without reading the files" {
    profile_path
    echo '{"requires":["config/local.exs"]}' >"$PROFILE"
    factory doctor --json
    [[ "$output" == *'"missing": ["config/local.exs"]'* ]]
    factory begin 'new' --accept proof
    [ "$status" -ne 0 ]
    mkdir -p config
    echo 'do-not-include-contents' >config/local.exs
    begin_task
    factory brief
    [[ "$output" != *do-not-include-contents* ]]
    mv config/local.exs config/away
    factory check smoke -- touch ran
    [ "$status" -ne 0 ]
    [ ! -e ran ]
    factory brief --save
    [ "$status" -ne 0 ]
    factory brief --review
    [ "$status" -eq 0 ]
}

@test "a sourced install also supports custom tools, stdin and literal check arguments" {
    begin_task
    run zsh -c 'source "$1"; printf "blue\\n" | dev factory check input -- grep -x blue' _ "$DEV"
    [ "$status" -eq 0 ]
    [ "$output" = blue ]
    bats_require_minimum_version 1.5.0
    run -127 zsh "$DEV" factory check input -- definitely-not-a-real-dev-check-7
    [ "$status" -eq 127 ]
    factory status --json
    [[ "$output" == *'"input": "failed"'* ]]
}

@test "compact handoffs scope and bound optional lessons, drop duplicates and keep reviews independent" {
    begin_task --kind bug
    factory handoff "builder's private diagnosis"
    factory learn 'Check rounding' --scope cents --exercise why
    [ "$status" -eq 0 ]
    factory learn 'Unrelated' --scope handover --exercise why
    factory learn 'Check rounding' --scope cents --exercise why
    factory learn 'Check overflow' --scope bug --exercise why
    factory learn 'Project fallback' --exercise why
    factory learn "$(python3 -c "print('é'*260)")" --scope cents --exercise why
    for i in {1..6}; do factory promote "$i"; [ "$status" -eq 0 ]; done
    factory brief
    [ "$status" -eq 0 ]
    [ "$(grep -c 'Check rounding' <<<"$output")" -eq 1 ]
    [[ "$output" == *"Check overflow"* && "$output" != *Unrelated* && "$output" != *é* && "$output" != *fallback* ]]
    factory brief --stats
    printf '%s' "$output" | python3 -c 'import json,sys
s=json.load(sys.stdin)
assert 0<s["lesson_bytes"]<=512 and len(s["included_lessons"])==2 and len(s["omitted_lessons"])==4,s'
    factory brief --review --full
    [[ "$output" != *diagnosis* && "$output" != *rounding* && "$output" == *"Shares sum"* ]]
    factory begin 'handover' --new
    factory brief
    [[ "$output" == *Unrelated* && "$output" == *fallback* && "$output" != *rounding* && "$output" != *overflow* ]]
}
