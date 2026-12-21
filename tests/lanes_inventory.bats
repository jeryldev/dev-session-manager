#!/usr/bin/env bats
setup() {
    load test_helper
    isolate_tmux
    isolate_git
    DEV="$PROJECT_ROOT/dev.zsh"
    ROOT="$(make_repo sample)"
    cd "$ROOT"
    OTHER="$CODE/lane with spaces"
    git worktree add -q --detach "$OTHER" HEAD
}
teardown() { teardown_tmux; }
inventory() { run zsh "$DEV" factory lanes --json; }
managed() {
    mkdir -p bin .agent-grid/{external-worktrees,worktrees,locks}
    printf '#!/bin/sh\ntouch "$HOME/unexpected"\n' >bin/agent-grid
    chmod +x bin/agent-grid
    echo .agent-grid/ > .gitignore
    git add bin/agent-grid .gitignore
    git commit -qm managed
    printf 'path=%s\ndatabase=secret\nextra=$(touch "$HOME/unexpected")\n' "$OTHER" >.agent-grid/external-worktrees/4.env
    git worktree add -q -b demo .agent-grid/worktrees/agent-grid-4
}
@test "inventory separates external 4 from slot 4 from a detached checkout without running project code" {
    managed
    touch .agent-grid/locks/agent-grid-4.lock.json
    cd "$OTHER"
    inventory
    [ "$status" -eq 0 ]
    [[ "$output" != *secret* ]]
    printf %s "$output" | python3 -c '
import sys,json
rows=json.load(sys.stdin)
assert len(rows)==3, rows
r={v["id"]:v for v in rows}
assert r["external:4"]["branch"] is None and "detached" in r["external:4"]["holds"]
assert "controller lock" in r["slot:4"]["holds"]
assert r["slot:4"]["branch"]=="demo" and r["primary"]["owner"]=="agent-grid"'
    run zsh "$DEV" factory reuse --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"external:4"* && "$output" == *"Never use numbered slot"* ]]
    [ ! -e "$HOME/unexpected" ]
    [ ! -d "$XDG_STATE_HOME/dev-session-manager/factory" ]
}
@test "inventory preserves Git paths and flags dirty locked and missing lanes outside tmux" {
    git worktree lock "$OTHER"
    touch "$OTHER/file"
    inventory
    [ "$status" -eq 0 ]
    printf %s "$output" | python3 -c '
import sys,json
r=next(v for v in json.load(sys.stdin) if v["path"]==sys.argv[1])
assert r["kind"]=="linked" and {"dirty","git lock"}<=set(r["holds"]),r' "$OTHER"
    mv "$OTHER" "$CODE/moved"
    inventory
    [[ "$output" == *unavailable* ]]
    [ -f "$CODE/moved/file" ]
}
@test "stale and ambiguous external registrations are held and never probed as Git checkouts" {
    managed
    printf 'path=%s\n' "$CODE/not registered" >.agent-grid/external-worktrees/1.env
    cp .agent-grid/external-worktrees/{4,5}.env
    ln -s /dev/null .agent-grid/external-worktrees/9.env
    inventory
    [ "$status" -eq 0 ]
    printf %s "$output" | python3 -c '
import sys,json
rows=json.load(sys.stdin)
assert any("ambiguous registry" in r["holds"] for r in rows), rows
assert any("stale registry" in r["holds"] for r in rows)
assert any("invalid registry" in r["holds"] for r in rows)'
    [ ! -e "$HOME/unexpected" ]
}
@test "inventory detects no upstream, unpushed commits and a live popup without exposing pane text" {
    git -C "$OTHER" switch -qc feature
    git -C "$OTHER" branch -u main
    git -C "$OTHER" commit -qm ahead --allow-empty
    start_isolated_server
    tmux set-option -w @dev_workspace "$OTHER"
    tmux set-option -w @dev_popup_kind ai
    tmux set-option -w @dev_ws_id lane
    inventory
    [ "$status" -eq 0 ]
    [[ "$output" == *"agent popup"* && "$output" == *"ahead"* && "$output" == *"no upstream"* ]]
}
