#!/usr/bin/env bats
# Real Git histories and isolated tmux windows. No network, credentials or model.

setup() {
    load test_helper
    isolate_tmux
    isolate_git
    REPO="$(make_repo)"
    FEAT="$CODE/myrepo-feat"
    git -C "$REPO" worktree add -q -b feat "$FEAT"
    run_grid "$REPO"
}

teardown() { teardown_tmux; }

manager() {
    run zsh -c 'cd "$1" && shift && zsh "$@"' _ "$REPO" "$PROJECT_ROOT/dev.zsh" "$@" </dev/null
}

agent_screen() {
    local id fixture="${2:-$PROJECT_ROOT/tests/fixtures/agent-screens/$1}"
    id="$(tmux show-options -w -t '=dev-myrepo-grid:2' -v @dev_ws_id)"
    tmux new-session -d -s worker -x 150 -y 48 "cat '$fixture'; exec sleep 300"
    tmux set-option -t '=worker:' @dev_parent "$(tmux display-message -p -t '=dev-myrepo-grid:' '#{session_id}')"
    tmux set-option -w -t '=worker:' @dev_popup_kind ai
    tmux set-option -w -t '=worker:' @dev_ws_id "$id"
    tmux set-option -t '=worker:' @dev_agent_tool "${1%%-*}"
    local i
    for i in {1..50}; do
        if tmux capture-pane -p -t '=worker:' | grep -q '[^[:space:]]'; then return; fi
        sleep .1
    done
    return 1
}

@test "remove --yes will not send a working agent's worktree to a cleanup hook" {
    agent_screen codex-working.txt
    export DEV_WORKTREE_REMOVE_CMD="touch '$BATS_TEST_TMPDIR/called'; git worktree remove {path}"
    manager grid remove 2 --yes
    [ "$status" -ne 0 ]
    [[ "$output" == *working*--force* ]]
    [ ! -e "$BATS_TEST_TMPDIR/called" ]
    tmux has-session -t '=worker'
    manager grid remove 2 --yes --force
    [ "$status" -eq 0 ]
    [ ! -d "$FEAT" ]
}

@test "prune keeps an unreadable agent and accepts --force and --dry-run in either order" {
    agent_screen codex "$PROJECT_ROOT/tests/fixtures/agent-screens/unknown-screen.txt"
    git -C "$REPO" worktree remove "$FEAT"
    manager grid prune
    [ "$status" -ne 0 ]
    [[ "$output" == *--force* ]]
    for flags in '--force --dry-run' '--dry-run --force'; do
        manager grid prune $flags
        [ "$status" -eq 0 ]
        tmux has-session -t '=worker'
    done
    manager grid prune --force
    [ "$status" -eq 0 ]
    [ "$(windows dev-myrepo-grid)" = "1 myrepo" ]
}

@test "a cleanup hook returning success without removing the worktree keeps the tab" {
    export DEV_WORKTREE_REMOVE_CMD=true
    manager grid remove 2 --yes
    [ "$status" -ne 0 ]
    [[ "$output" == *"still exists"* ]]
    [ -d "$FEAT" ]
    [[ "$(windows dev-myrepo-grid)" == *"2 myrepo-feat"* ]]
}

@test "a cleanup hook cannot discard files hidden by status.showUntrackedFiles" {
    git -C "$FEAT" config status.showUntrackedFiles no
    touch "$FEAT/draft"
    export DEV_WORKTREE_REMOVE_CMD="touch '$BATS_TEST_TMPDIR/called'"
    manager grid remove 2 --yes
    [ "$status" -ne 0 ]
    [[ "$output" == *uncommitted* ]]
    [ ! -e "$BATS_TEST_TMPDIR/called" ]
}

@test "lane status shows exact divergence, HEAD and the running tool without changing default JSON" {
    git -C "$FEAT" branch -u main feat
    git -C "$FEAT" commit -q --allow-empty -m 'work'
    git -C "$REPO" commit -q --allow-empty -m 'other'
    git -C "$REPO" commit -q --allow-empty -m 'more'
    agent_screen codex-idle.txt
    manager agent status --lanes --json
    [ "$status" -eq 0 ]
    printf '%s\n' "$output" | python3 -c '
import json,sys
root, child = map(json.loads,sys.stdin)
assert root["upstream"] is None and root["ahead"] is None and root["behind"] is None,root
assert child["head"] == sys.argv[1] and child["tool"] == "codex",child
assert (child["upstream"], child["ahead"], child["behind"]) == ("main",1,2),child
' "$(git -C "$FEAT" rev-parse HEAD)"
    manager agent status --lanes
    [[ "$output" == *"codex"*"+1/-2"* ]]
    manager agent status --json
    [[ "$output" != *'"ahead"'* ]]
}

@test "an untracked branch, detached checkout and missing workspace do not invent a base" {
    git -C "$FEAT" switch -q --detach
    manager agent status --json --lanes
    printf '%s\n' "$output" | python3 -c '
import json,sys
row=list(map(json.loads,sys.stdin))[1]
assert row["head"] == sys.argv[1] and row["upstream"] is None and row["ahead"] is None and row["behind"] is None,row
' "$(git -C "$FEAT" rev-parse HEAD)"
    git -C "$REPO" worktree remove "$FEAT"
    manager agent status --lanes --attention --json
    printf '%s\n' "$output" | python3 -c '
import json,sys
row=json.load(sys.stdin)
assert row["tab"] == 2 and row["head"] is None and row["attention"] == "missing",row'
}

@test "attention filters clean tabs and reports a waiting agent even after the default changes" {
    manager agent status --attention --json
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    agent_screen codex-waiting.txt
    manager agent status --json --attention --lanes
    [ "$status" -eq 0 ]
    printf '%s\n' "$output" | python3 -c '
import json,sys
row=json.load(sys.stdin)
assert row["tab"] == 2 and row["tool"] == "codex" and row["attention"] == "waiting",row'
}

@test "status refuses a misspelled flag instead of returning unfiltered results" {
    manager agent status --json --attenton
    [ "$status" -ne 0 ]
    [[ "$output" == *"--attenton"* ]]
}

@test "a missing worktree only closes its tab and cannot prune unrelated registrations" {
    git -C "$REPO" worktree add -q -b parked "$CODE/parked"
    mv "$CODE/parked" "$CODE/offline"
    git -C "$REPO" worktree remove "$FEAT"
    manager grid remove 2 --yes
    [ "$status" -eq 0 ]
    git -C "$REPO" worktree list --porcelain | grep -Fx "worktree $CODE/parked"
}

@test "the dashboard shows the running tool and the actual upstream divergence" {
    git -C "$FEAT" branch -u main feat
    git -C "$REPO" commit -q --allow-empty -m advance
    agent_screen codex-working.txt
    run zsh -c 'source "$1"; _dev_dashboard_frame dev-myrepo-grid 120 2' _ "$PROJECT_ROOT/dev.zsh" </dev/null
    [[ "$output" == *"feat · clean"*"+0/-1"*"WORKING · codex"* ]]
}

@test "attention includes high context at 90 percent, without treating a lower reading as urgent" {
    local level
    for level in 89 90 100; do
        sed "s/ctx:7%/ctx:${level}%/" "$PROJECT_ROOT/tests/fixtures/agent-screens/claude-2.1.286-idle-after-reply.txt" > "$BATS_TEST_TMPDIR/context"
        agent_screen claude "$BATS_TEST_TMPDIR/context"
        manager agent status --attention --lanes --json
        [ "$status" -eq 0 ]
        if [ "$level" = 89 ]; then
            [ -z "$output" ]
        else
            [[ "$output" == *'"attention":"context"'* ]]
        fi
        tmux kill-session -t '=worker'
    done
}

@test "attention alone shows the reason and the tracked branch" {
    git -C "$FEAT" branch -u main feat
    git -C "$REPO" commit -q --allow-empty -m advance
    manager agent status --attention
    [ "$status" -eq 0 ]
    [[ "$output" == *"+0/-1"*"behind"*"main"* ]]
}

@test "DevLanes uses the buffer's grid and opens only the selected worktree in Snacks" {
    command -v nvim >/dev/null || skip "Neovim required"
    nvim --headless -u NONE -i NONE -c 'if !has("nvim-0.10") | cquit | endif' -c qa || skip "Neovim 0.10 required"
    agent_screen codex-waiting.txt
    cp "$PROJECT_ROOT/dev.zsh" "$BATS_TEST_TMPDIR/stub-bin/dev"
    chmod +x "$BATS_TEST_TMPDIR/stub-bin/dev"
    cat > "$BATS_TEST_TMPDIR/picker.lua" <<'LUA'
local plugin, repo, feat = arg[1], arg[2], arg[3]
vim.api.nvim_buf_set_name(0, repo .. "/example.ex")
local selected, error_message, count
vim.notify = function(msg) error_message = msg end
package.loaded.snacks = { picker = { files = function(opts) selected = opts.cwd end } }
vim.ui.select = function(items, opts, pick)
  count = #items
  local item = items[count]
  local text = opts.format_item(item)
  assert(text:find("codex") and text:find("waiting"), text)
  pick(item)
end
dofile(plugin)
for i, cmd in ipairs({ "DevLanes!", "DevLanes" }) do
  selected = nil
  vim.cmd(cmd)
  assert(vim.wait(8000, function() return selected or error_message end), "no result")
  assert(not error_message, error_message)
  assert(count == i and selected == feat, vim.inspect({ count, selected }))
end
LUA
    run nvim --headless -u NONE -i NONE -l "$BATS_TEST_TMPDIR/picker.lua" "$PROJECT_ROOT/contrib/dev-lanes.lua" "$REPO" "$FEAT"
    echo "$output"
    [ "$status" -eq 0 ]
}

@test "close and remove refuse ambiguous targets instead of acting on the last tab" {
    manager grid close 1 2
    [ "$status" -ne 0 ]
    manager grid remove 1 2 --yes
    [ "$status" -ne 0 ]
    [ -d "$FEAT" ]
    [[ "$(windows dev-myrepo-grid)" == *"2 myrepo-feat"* ]]
}

@test "sync refuses unknown options even after a valid option" {
    git -C "$REPO" worktree add -q -b later "$CODE/later"
    manager grid sync --dry-ru
    [ "$status" -ne 0 ]
    manager grid sync --dry-run --typo
    [ "$status" -ne 0 ]
    [[ "$(windows dev-myrepo-grid)" != *later* ]]
}

@test "status and cleanup follow the agent pane even when an idle split has focus" {
    agent_screen codex-working.txt
    local pane split i
    pane="$(tmux display-message -p -t '=worker:' '#{pane_id}')"
    tmux set-option -t '=worker:' @dev_agent_pane "$pane"
    # Simulate a pre-existing split. The default popup hook blocks new ones.
    tmux set-hook -gu 'after-split-window[98]'
    tmux split-window -t "$pane" "cat '$PROJECT_ROOT/tests/fixtures/agent-screens/codex-idle.txt'; exec sleep 300"
    split="$(tmux display-message -p -t '=worker:' '#{pane_id}')"
    [ "$pane" != "$split" ]
    for i in {1..50}; do
        if tmux capture-pane -p -t "$split" | grep -q '›'; then break; fi
        sleep .1
    done
    tmux capture-pane -p -t "$split" | grep -q '›'
    manager agent status --lanes --json
    [[ "$output" == *'"agent":"working"'* ]]
    manager grid remove 2 --yes
    [ "$status" -ne 0 ]
    [ -d "$FEAT" ]
    tmux kill-pane -t "$pane"
    manager agent status --attention --json
    [[ "$output" == *'"attention":"unknown"'* ]]
}
