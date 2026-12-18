#!/usr/bin/env bats

setup() {
    load test_helper
    isolate_tmux
    isolate_git
    DEV="$PROJECT_ROOT/dev.zsh"
    REPO="$(make_repo 'sample app')"
    cd "$REPO"
    STUB="$BATS_TEST_TMPDIR/stub-bin"
    for tool in codex claude kimi agy npm pnpm yarn mix cargo go swift make bats; do
        printf '#!/bin/sh\necho "%s" >> "$HOME/invoked"\nexit 33\n' "$tool" >"$STUB/$tool"
        chmod +x "$STUB/$tool"
    done
    PROFILE="$(zsh "$DEV" factory profile | head -1)"
}

teardown() { teardown_tmux; }

factory() { run zsh "$DEV" factory "$@"; }
preview() {
    factory onboard --json "$@"
    [ "$status" -eq 0 ]
    PLAN="$output"
    ID="$(printf '%s' "$PLAN" | python3 -c 'import json,sys; print(json.load(sys.stdin)["approval"])')"
    [ -n "$ID" ]
}
approve() {
    factory onboard --approve "$ID" "$@"
    [ "$status" -eq 0 ]
    [ -s "$PROFILE" ]
}
track() {
    git add -- "$@"
    git commit -qm setup
}
node_app() {
    echo '{"scripts":{"test":"echo private-script; touch invoked"}}' > package.json
    touch pnpm-lock.yaml
    track package.json pnpm-lock.yaml
}

@test "preview is local and passive, names available tools and one package-manager test" {
    node_app
    echo 'private guidance' > AGENTS.md
    echo '@AGENTS.md' > CLAUDE.md
    preview
    [[ "$PLAN" != *"private guidance"* && "$PLAN" != *"private-script"* ]]
    printf '%s' "$PLAN" | python3 -c '
import json,sys
p=json.load(sys.stdin)
assert p["state"]=="proposed" and p["guidance"]==["AGENTS.md"]
assert set(p["tools"])=={"claude","kimi","agy","codex"}
s=p["proposal"]
assert s["checks"]=={"test":["pnpm","test"]} and s["workflow"]==[]
assert s["automation"]=={"build":"codex","review":"codex","jobs":2}'
    [ ! -e "$PROFILE" ]
    [ ! -e "$HOME/invoked" ]
    [ ! -e invoked ]
    [ ! -e "$XDG_STATE_HOME/dev-session-manager" ]
    factory run --dry-run
    [[ "$output" == *"onboard"* && "$output" == *'pnpm test'* ]]
    [ ! -e "$PROFILE" ]
}

@test "one approval is private, clone-wide and never dispatches an agent" {
    node_app
    preview
    approve
    python3 -c 'import sys,os; assert os.stat(sys.argv[1]).st_mode & 0o777 == 0o600' "$PROFILE"
    git worktree add -qb other "$CODE/other"
    cd "$CODE/other"
    factory onboard --json
    [[ "$output" == *'"state": "configured"'* ]]
    factory begin 'Fix report'
    factory run --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"2 slot"* && "$output" == *"test"* ]]
    [ ! -e "$HOME/invoked" ]
    [ -z "$(git status --porcelain)" ]
}

@test "stale, cross-clone and wrong-mode approvals cannot install a new plan" {
    node_app
    preview
    factory onboard --approve "$ID" --manual
    [ "$status" -ne 0 ]
    echo '{"scripts":{"test":"changed"}}' >package.json
    factory onboard --approve "$ID"
    [ "$status" -ne 0 ]
    [ ! -e "$PROFILE" ]
    preview
    cd "$(make_repo different)"
    node_app
    factory onboard --approve "$ID"
    [ "$status" -ne 0 ]
    [ ! -d "$XDG_CONFIG_HOME/dev-session-manager/factory" ]
}

@test "pre-existing profiles are never overwritten or exposed by onboarding" {
    node_app
    preview
    mkdir -p "$(dirname "$PROFILE")"
    echo '{"checks":{"custom":["echo","private"]}}' >"$PROFILE"
    cp "$PROFILE" "$HOME/before"
    factory onboard --approve "$ID"
    [[ "$output" != *private* ]]
    factory onboard --json
    [[ "$output" == *configured* && "$output" != *private* ]]
    cmp "$PROFILE" "$HOME/before"
}

@test "agent grid, harness and RCL reuse the primary checkout policy from a linked lane" {
    git worktree add -qb topic "$CODE/lane"
    mkdir -p bin .agents/skills/{grid-controller,harness-task,rcl-converge}
    touch .agents/skills/{grid-controller,harness-task,rcl-converge}/SKILL.md mix.exs
    printf '#!/bin/sh\ntouch "$HOME/invoked"\n' >bin/agent-grid
    printf '#!/bin/sh\n# --dry-run\ntouch "$HOME/invoked"\n' >bin/guarded-merge
    chmod +x bin/agent-grid bin/guarded-merge
    echo 'config/test.agent-grid.local.exs' >bin/agent-grid-worktree
    echo 'Use bin/agent-grid heavy -- for mix test.guard and mix quality' >AGENTS.md
    track bin .agents AGENTS.md mix.exs
    cd "$CODE/lane"
    preview
    printf '%s' "$PLAN" | python3 -c '
import json,sys
p=json.load(sys.stdin)
assert p["owner"]=="agent-grid" and p["harness"] and p["rcl"]
s=p["proposal"]
assert s["linked_only"] and s["guarded_merge"] and not s["automation"]
assert "config/test.agent-grid.local.exs" in s["requires"]
assert s["checks"] and all(cmd[:3]==["bin/agent-grid","heavy","--"] for cmd in s["checks"].values())'
    approve
    factory queue 'new task'
    [ "$status" -ne 0 ]
    factory run
    [ "$status" -ne 0 ]
    [ ! -e "$HOME/invoked" ]
}

@test "learning markers apply across linked worktrees and keep learning human-led" {
    touch mix.exs
    track mix.exs
    mkdir .claude
    touch .claude/learning-mode
    git worktree add -qb topic "$CODE/lane"
    cd "$CODE/lane"
    preview
    approve
    factory begin 'Study a feature'
    [[ "$output" == *teach* ]]
    factory doctor --json
    [[ "$output" == *'"learning_marker": true'* && "$output" == *'"automation_jobs": 0'* ]]
    [ ! -e "$HOME/invoked" ]
}

@test "standalone harness or RCL work cannot acquire an automatic reviewer" {
    node_app
    for marker in .agents/skills/harness-task/SKILL.md .claude/skills/rcl-converge/SKILL.md; do
        mkdir -p "$(dirname "$marker")"
        touch "$marker"
        preview
        [[ "$PLAN" == *'"automation": null'* ]]
        rm "$marker"
    done
}

@test "untracked manifests, conflicting lockfiles and placeholder tests do not enable automation" {
    echo '{"scripts":{"test":"touch invoked"}}' >package.json
    preview
    [[ "$PLAN" == *'"checks": {}'* && "$PLAN" == *'"automation": null'* ]]
    touch package-lock.json yarn.lock
    track package.json package-lock.json yarn.lock
    preview
    [[ "$PLAN" == *'"automation": null'* ]]
    git rm -q yarn.lock
    echo '{"scripts":{"test":"echo \"Error: no test specified\" && exit 1"}}' >package.json
    track package.json
    preview
    [[ "$PLAN" == *'"automation": null'* ]]
    [ ! -f invoked ]
}

@test "manual selection retains checks and needs no provider" {
    node_app
    preview --manual
    approve --manual
    factory doctor --json
    [[ "$output" == *'"automation_jobs": 0'* && "$output" == *'"checks": ["test"]'* ]]
    [ ! -e "$HOME/invoked" ]
}

@test "missing providers or missing runners stay manual without installing anything" {
    node_app
    # Use a private PATH so a developer's global CLI cannot satisfy the probe.
    local subset="$BATS_TEST_TMPDIR/tools"
    mkdir -p "$subset"
    for tool in git zsh python3 dirname basename uname; do ln -s "$(command -v "$tool")" "$subset/$tool"; done
    ln -s "$STUB/claude" "$subset/claude"
    ln -s "$STUB/pnpm" "$subset/pnpm"
    PATH="$subset" preview
    [[ "$PLAN" == *'"tools": ["claude"]'* && "$PLAN" == *'"automation": null'* ]]
    ln -s "$STUB/codex" "$subset/codex"
    rm "$subset/pnpm"
    PATH="$subset" preview
    [[ "$PLAN" == *"Missing executable pnpm"* && "$PLAN" == *'"automation": null'* ]]
    [ ! -e "$HOME/invoked" ]
}

@test "stack rules use one project-level entry point and decline ambiguous defaults" {
    touch go.mod
    track go.mod
    preview
    [[ "$PLAN" == *'["go", "test", "./..."]'* ]]
    touch Cargo.toml
    track Cargo.toml
    preview
    [[ "$PLAN" == *'"automation": null'* ]]
    printf 'test:\n\ttouch ran\n' >Makefile
    track Makefile
    preview
    [[ "$PLAN" == *'"checks": {"test": ["make", "test"]}'* ]]
    [ ! -e ran ]
    [ ! -e "$HOME/invoked" ]
}

@test "two approvals race safely, never replacing another profile or starting a job" {
    node_app
    preview
    zsh "$DEV" factory onboard --approve "$ID" >"$HOME/first" 2>&1 &
    first=$!
    zsh "$DEV" factory onboard --approve "$ID" >"$HOME/second" 2>&1 &
    second=$!
    passed=0
    if wait "$first"; then passed=$((passed + 1)); fi
    if wait "$second"; then passed=$((passed + 1)); fi
    [ "$passed" -eq 1 ]
    python3 -c 'import json,sys; assert json.load(open(sys.argv[1]))["checks"]["test"]==["pnpm","test"]' "$PROFILE"
    [ ! -e "$HOME/invoked" ]
}

@test "an existing local profile cannot bypass a newly detected controller or primary learning marker" {
    node_app
    preview
    approve
    git worktree add -qb topic "$CODE/other"
    mkdir -p .claude bin
    cd "$CODE/other"
    factory begin 'test'
    touch "$REPO/.claude/learning-mode"
    factory run
    [ "$status" -ne 0 ]
    [[ "$output" == *'automation disabled'* ]]
    rm "$REPO/.claude/learning-mode"
    touch "$REPO/bin/agent-grid"
    factory run
    [ "$status" -ne 0 ]
    [ ! -e "$HOME/invoked" ]
}

@test "a documented Harness workflow without local skills still owns assignments" {
    mkdir -p docs/rules
    touch docs/rules/harness_workflow.md mix.exs
    track docs mix.exs
    preview
    [[ "$PLAN" == *'"harness": true'* && "$PLAN" == *'"automation": null'* ]]
    approve
    factory queue 'duplicate'
    [ "$status" -ne 0 ]
}

@test "an unknown grid protocol cannot fall back to direct project tests" {
    mkdir -p bin
    touch bin/agent-grid mix.exs
    printf '#!/bin/sh\ntouch ran\n' >bin/test
    chmod +x bin/test
    track bin mix.exs
    preview
    [[ "$PLAN" == *'"owner": "agent-grid"'* && "$PLAN" == *'"checks": {}'* && "$PLAN" == *'"automation": null'* ]]
    [ ! -e ran ]
}

@test "Swift, Rust, Python and Bats use one stack-specific check" {
    touch Package.swift
    track Package.swift
    preview
    [[ "$PLAN" == *'["swift", "test"]'* ]]
    git rm -q Package.swift
    touch Cargo.toml
    track Cargo.toml
    preview
    [[ "$PLAN" == *'["cargo", "test"]'* ]]
    git rm -q Cargo.toml
    mkdir tests
    touch tests/test_example.py pyproject.toml uv.lock
    track tests pyproject.toml uv.lock
    preview
    [[ "$PLAN" == *'["uv", "run", "pytest"]'* ]]
    git rm -q tests/test_example.py pyproject.toml uv.lock
    mkdir -p tests
    touch tests/example.bats
    track tests
    preview
    [[ "$PLAN" == *'["bats", "tests/"]'* ]]
    [ ! -e "$HOME/invoked" ]
}

@test "approval refuses a modified manifest even when the proposed command is unchanged" {
    node_app
    preview
    echo '{"scripts":{"test":"new test"}}' >package.json
    factory onboard --approve "$ID"
    [ "$status" -ne 0 ]
    [ ! -e "$PROFILE" ]
    [ ! -e "$HOME/invoked" ]
}

@test "noninteractive invocation never treats piped input as consent or runs the queued work" {
    node_app
    factory queue 'Pending'
    run zsh "$DEV" factory onboard <<< y
    [ "$status" -eq 0 ]
    [[ "$output" == *'--approve'* ]]
    run zsh "$DEV" factory run <<< y
    [ "$status" -ne 0 ]
    [ ! -e "$PROFILE" ]
    [ ! -e "$HOME/invoked" ]
    factory queue
    [[ "$output" == *Pending* ]]
}

@test "onboarding follows no symlink to an external manifest or guard" {
    mkdir bin
    printf '{"scripts":{"test":"private"}}' > "$HOME/file"
    ln -s "$HOME/file" package.json
    track package.json
    preview
    [[ "$PLAN" == *'"automation": null'* ]]
    printf '#!/bin/sh\n# --dry-run\n' >"$HOME/command"
    chmod +x "$HOME/command"
    ln -s "$HOME/command" bin/guarded-merge
    touch bin/agent-grid
    track bin
    preview
    [[ "$PLAN" == *'"guarded_merge": false'* ]]
}

@test "interactive first run asks once, cancels cleanly and only saves when accepted" {
    node_app
    local pane i
    pane="$(tmux new-session -d -P -F '#{pane_id}' -x 125 -y 30 -c "$REPO" -s setup "zsh '$DEV' factory run; echo first-done; zsh '$DEV' factory onboard; echo second-done; exec sleep 120")"
    for i in $(seq 1 100); do
        tmux capture-pane -p -t "$pane" | grep -Fq 'Save this profile?' && break
        sleep .1
    done
    tmux capture-pane -p -t "$pane" | grep -F 'pnpm test'
    tmux send-keys -t "$pane" Enter
    for i in $(seq 1 100); do
        tmux capture-pane -p -t "$pane" | grep -Fq first-done && break
        sleep .1
    done
    tmux capture-pane -p -t "$pane" | grep -F 'Cancelled'
    [ ! -e "$PROFILE" ]
    tmux send-keys -t "$pane" y Enter
    for i in $(seq 1 100); do
        tmux capture-pane -p -t "$pane" | grep -Fq second-done && break
        sleep .1
    done
    tmux capture-pane -p -t "$pane" | grep -F 'Profile saved'
    [ -s "$PROFILE" ]
    [ ! -e "$HOME/invoked" ]
    [ ! -e "$XDG_STATE_HOME/dev-session-manager" ]
}

@test "a generated profile feeds one build, one test and one fresh review without copying scripts or guidance" {
    node_app
    echo 'never include this in the request' > AGENTS.md
    ln -s AGENTS.md CLAUDE.md
    track AGENTS.md CLAUDE.md
    cat > "$STUB/codex" <<'SH'
#!/bin/sh
case "$*" in
    *workspace-write*) cat > "$HOME/build"; echo build >>"$HOME/invoked"; touch result ;;
    *read-only*) cat > "$HOME/review"; echo review >>"$HOME/invoked"; echo APPROVE ;;
    *) exit 1 ;;
esac
SH
    printf '#!/bin/sh\ntest "$1" = test && test -e result && echo test >> "$HOME/invoked"\n' > "$STUB/pnpm"
    preview
    approve
    factory begin 'Return one row'
    [ ! -e "$HOME/invoked" ]
    factory run
    [ "$status" -eq 0 ]
    factory resume
    [ "$status" -eq 0 ]
    [ "$(cat "$HOME/invoked")" = $'build\ntest\nreview' ]
    [ "$(grep -c 'AGENTS.md' "$HOME/build")" -eq 1 ]
    ! grep -E 'CLAUDE.md|never include|private-script' "$HOME/build" "$HOME/review"
    [ ! -e invoked ]
}

@test "setup reports masked provisioning without disclosing or invoking the hook" {
    mkdir bin
    touch bin/agent-grid
    export DEV_WORKTREE_CREATE_CMD='bin/agent-grid worktree provision sensitive-input || true'
    preview
    [[ "$PLAN" == *"mask a provisioning"* && "$PLAN" != *"sensitive-input"* ]]
}

@test "Bun runs the declared script and placeholder or malformed Node manifests stay manual" {
    echo '{"packageManager":"bun@1","scripts":{"test":"custom-verify"}}' >package.json
    track package.json
    preview
    [[ "$PLAN" == *'["bun", "run", "test"]'* ]]
    echo '{"scripts":{"test":"exit 0"}}' >package.json
    preview
    [[ "$PLAN" == *'"checks": {}'* ]]
    echo '{"scripts":' >package.json
    preview
    [[ "$PLAN" == *'"automation": null'* ]]
    [ ! -e "$HOME/invoked" ]
}

@test "Python projects require an available test runner before enabling agents" {
    mkdir tests
    touch tests/test_sample.py
    track tests
    preview
    [[ "$PLAN" == *'["pytest"]'* ]]
}

@test "a tracked repository test script takes precedence without being executed by discovery" {
    node_app
    mkdir bin
    printf '#!/bin/sh\ntouch ran\n' >bin/test
    chmod +x bin/test
    track bin/test
    preview
    [[ "$PLAN" == *'"checks": {"test": ["bin/test"]}'* ]]
    approve
    [ ! -e ran ]
    [ ! -e "$HOME/invoked" ]
}
