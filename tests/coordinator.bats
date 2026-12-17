#!/usr/bin/env bats
# prefix S, the grid's coordinator (and the dashboard key binding next to it)
# (plan Phase 4b, US-33, D16, D14).

export BATS_TEST_TIMEOUT="${BATS_TEST_TIMEOUT:-60}"

setup() {
    load test_helper
    DEV_ZSH="$PROJECT_ROOT/dev.zsh"
    isolate_tmux
    isolate_git
    unset DEV_AI_CMD DEV_AI_ARGS DEV_KEY_COORDINATOR DEV_KEY_OVERVIEW
    # Agents that stay up without calling a model.
    export DEV_AGENT_LAUNCH_CMD="exec sleep 600"
}

teardown() {
    teardown_tmux
}

grid_with_feat() {
    REPO="$(make_repo "${1:-myrepo}")"
    git -C "$REPO" worktree add -q -b feat "$CODE/${1:-myrepo}-feat"
    run_grid "$REPO"
}

pane_of() { tmux display-message -p -t "$1" '#{pane_id}'; }

# What prefix S runs; no client in tests, so only the popup step is skipped.
press_coordinator() {
    run zsh "$DEV_ZSH" __coordinator "$1" "" </dev/null
}

coordinators() {
    local id name
    tmux list-sessions -F '#{session_id}|#{session_name}' | while IFS='|' read -r id name; do
        [ -n "$(text_opt -t "$id" @dev_coordinator_of)" ] && echo "${id}|${name}|$(text_opt -t "$id" @dev_coordinator_of)"
    done
    return 0
}

@test "prefix S from any tab reaches the same coordinator" {
    # US-33.1/33.2
    grid_with_feat
    press_coordinator "$(pane_of '=dev-myrepo-grid:1')"
    local first; first="$(coordinators)"
    press_coordinator "$(pane_of '=dev-myrepo-grid:2')"
    [ "$(coordinators)" = "$first" ]
    [ "$(coordinators | wc -l | tr -d ' ')" -eq 1 ]
}

@test "the coordinator works from the repo root and knows its grid" {
    # US-33.10
    grid_with_feat
    press_coordinator "$(pane_of '=dev-myrepo-grid:2')"
    local name; name="$(coordinators | cut -d'|' -f2)"
    [ "$(tmux show-environment -t "=$name" DEV_GRID)" = "DEV_GRID=$REPO" ]
    [ "$(text_opt -w -t "=$name:" @dev_workspace)" = "$REPO" ]
}

@test "the coordinator resumes the same conversation after a rebuild" {
    # US-33.8: a session id derived from the grid, never stored.
    grid_with_feat
    press_coordinator "$(pane_of '=dev-myrepo-grid:1')"
    local name sid; name="$(coordinators | cut -d'|' -f2)"
    sid="$(tmux show-options -w -t "=$name:" -v @dev_agent_sid)"
    [[ "$sid" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-5 ]]
    tmux kill-server
    run_grid "$REPO"
    press_coordinator "$(pane_of '=dev-myrepo-grid:1')"
    [ "$(tmux show-options -w -t "=$name:" -v @dev_agent_sid)" = "$sid" ]
}

@test "prefix S outside a grid creates nothing" {
    # US-33.6
    start_isolated_server dev-plain
    press_coordinator "$(pane_of '=dev-plain:')"
    [ -z "$(coordinators)" ]
}

@test "prefix S inside a worker's popup reaches the same grid's coordinator" {
    # US-33.5
    grid_with_feat
    # nodisplay: the session prefix t would make, without a client to show it.
    local script; script="$(zsh -c 'source "$1" 2>/dev/null; _dev_popup_script term sh "" nodisplay' _ "$DEV_ZSH" </dev/null)"
    tmux run-shell -t "$(pane_of '=dev-myrepo-grid:2')" "$script"
    local popup; popup="$(tmux list-sessions -F '#{session_name}' | grep '^term-')"
    [ -n "$popup" ]
    press_coordinator "$(pane_of "=${popup}:")"
    [ "$(coordinators | wc -l | tr -d ' ')" -eq 1 ]
    [ "$(coordinators | cut -d'|' -f3)" = "$REPO" ]
}

@test "prefix S inside the coordinator stays there" {
    # US-33.4
    grid_with_feat
    press_coordinator "$(pane_of '=dev-myrepo-grid:1')"
    local name; name="$(coordinators | cut -d'|' -f2)"
    press_coordinator "$(pane_of "=${name}:")"
    [[ "$output" == *"Already in the coordinator"* ]]
    [ "$(coordinators | wc -l | tr -d ' ')" -eq 1 ]
}

@test "two grids have two coordinators" {
    # US-33.7
    grid_with_feat myrepo
    grid_with_feat other
    press_coordinator "$(pane_of '=dev-myrepo-grid:1')"
    press_coordinator "$(pane_of '=dev-other-grid:1')"
    [ "$(coordinators | wc -l | tr -d ' ')" -eq 2 ]
}

@test "two presses at once still make one coordinator" {
    # US-33.3: the loser's new-session fails as a duplicate and attaches.
    grid_with_feat
    local p1 p2; p1="$(pane_of '=dev-myrepo-grid:1')"; p2="$(pane_of '=dev-myrepo-grid:2')"
    # Wait on these two only: a bare `wait` also waits on bats' own timeout
    # watchdog, which runs in the background, and so never returns first.
    local a b
    zsh "$DEV_ZSH" __coordinator "$p1" "" </dev/null &>/dev/null & a=$!
    zsh "$DEV_ZSH" __coordinator "$p2" "" </dev/null &>/dev/null & b=$!
    wait "$a" "$b"
    [ "$(coordinators | wc -l | tr -d ' ')" -eq 1 ]
}

@test "the grid's own lookups never mistake the coordinator for the grid" {
    grid_with_feat
    press_coordinator "$(pane_of '=dev-myrepo-grid:1')"
    run zsh -c 'cd "$1" && source "$2" 2>/dev/null; dev grid status' _ "$REPO" "$DEV_ZSH" </dev/null
    [[ "$output" == *"myrepo-feat"* ]]
}

@test "dev grid kill takes the coordinator with it" {
    coordinator_showing claude-2.1.286-idle.txt
    grid_with_feat
    press_coordinator "$(pane_of '=dev-myrepo-grid:1')"
    wait_coordinator_state idle
    run zsh -c 'cd "$1" && source "$2" 2>/dev/null; dev grid kill' _ "$REPO" "$DEV_ZSH" </dev/null
    [ -z "$(coordinators)" ]
}

# ─── the coordinator in grid kill and reset ───

# A coordinator that shows a captured screen and stays up. Before the grid is
# built: agents take their environment from the tmux server's.
coordinator_showing() {
    export DEV_AGENT_LAUNCH_CMD="awk 'NF { last = NR } { line[NR] = \$0 } END { for (i = 1; i <= last; i++) print line[i] }' '$PROJECT_ROOT/tests/fixtures/agent-screens/$1'; exec sleep 600"
}

coordinator_name() { coordinators | cut -d'|' -f2; }

wait_coordinator_state() {
    local i
    for i in $(seq 1 100); do
        [ "$(tmux capture-pane -p -t "=$(coordinator_name):" 2>/dev/null |
            zsh -c 'source "$1" 2>/dev/null; _dev_agent_screen_state' _ "$DEV_ZSH")" = "$1" ] && return 0
        sleep 0.2
    done
    return 1
}

grid_kill() {
    run zsh -c 'cd "$1" && source "$2" 2>/dev/null; shift 2; dev grid kill "$@"' _ "$REPO" "$DEV_ZSH" "$@" </dev/null
}

agent_cmd() {
    run zsh -c 'cd "$1" && source "$2" 2>/dev/null; shift 2; dev agent "$@"' _ "$REPO" "$DEV_ZSH" "$@" </dev/null
}

@test "grid kill refuses while the coordinator is busy, off a terminal" {
    coordinator_showing claude-2.1.286-working.txt
    grid_with_feat
    press_coordinator "$(pane_of '=dev-myrepo-grid:1')"
    wait_coordinator_state working
    grid_kill
    [ "$status" -ne 0 ]
    [[ "$output" == *"coordinator"*"working"*"--force"* ]]
    tmux has-session -t '=dev-myrepo-grid'
    [ -n "$(coordinators)" ]
}

@test "grid kill --fresh gives the coordinator a new conversation" {
    grid_with_feat
    press_coordinator "$(pane_of '=dev-myrepo-grid:1')"
    local name before; name="$(coordinator_name)"
    before="$(tmux show-options -w -t "=${name}:" -v @dev_agent_sid)"
    grid_kill --fresh --force
    [ "$status" -eq 0 ]
    [[ "$output" == *"claude --resume ${before}"* ]]
    run_grid "$REPO"
    press_coordinator "$(pane_of '=dev-myrepo-grid:1')"
    local after; after="$(tmux show-options -w -t "=${name}:" -v @dev_agent_sid)"
    [[ "$after" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-5 ]]
    [ "$after" != "$before" ]
}

@test "dev agent reset coordinator refuses a running coordinator without --force" {
    grid_with_feat
    press_coordinator "$(pane_of '=dev-myrepo-grid:1')"
    local name before; name="$(coordinator_name)"
    before="$(tmux show-options -w -t "=${name}:" -v @dev_agent_sid)"
    agent_cmd reset coordinator
    [ "$status" -ne 0 ]
    [[ "$output" == *"coordinator"*"--force"* ]]
    [ "$(tmux show-options -w -t "=${name}:" -v @dev_agent_sid)" = "$before" ]
}

@test "dev agent reset coordinator --force starts it anew in a new conversation" {
    grid_with_feat
    press_coordinator "$(pane_of '=dev-myrepo-grid:1')"
    local name before tab2; name="$(coordinator_name)"
    before="$(tmux show-options -w -t "=${name}:" -v @dev_agent_sid)"
    tab2="$(tmux show-options -w -t '=dev-myrepo-grid:2' -v @dev_agent_sid)"
    agent_cmd reset coordinator --force
    [ "$status" -eq 0 ]
    [[ "$output" == *"claude --resume ${before}"* ]]
    [ -z "$(coordinators)" ]
    press_coordinator "$(pane_of '=dev-myrepo-grid:1')"
    [ "$(tmux show-options -w -t "=${name}:" -v @dev_agent_sid)" != "$before" ]
    # The tabs keep their conversations.
    [ "$(tmux show-options -w -t '=dev-myrepo-grid:2' -v @dev_agent_sid)" = "$tab2" ]
}

@test "reset of a coordinator that never ran offers no old conversation" {
    grid_with_feat
    agent_cmd reset coordinator
    [ "$status" -eq 0 ]
    [[ "$output" == *"new conversation"* ]]
    [[ "$output" != *"--resume"* ]]
}

@test "after reset, an agy coordinator starts without --continue once" {
    # The tmux server's environment is the agents': set before it starts.
    unset DEV_AGENT_LAUNCH_CMD
    export DEV_AI_CMD=agy
    grid_with_feat
    press_coordinator "$(pane_of '=dev-myrepo-grid:1')"
    agent_cmd reset coordinator --force
    [ "$status" -eq 0 ]
    press_coordinator "$(pane_of '=dev-myrepo-grid:1')"
    local i screen
    for i in $(seq 1 50); do
        screen="$(tmux capture-pane -p -t "=$(coordinator_name):")"
        [[ "$screen" == *"stub agy"* ]] && break
        sleep 0.1
    done
    [[ "$screen" == *"stub agy --mode auto"* ]]
    [[ "$screen" != *"--continue"* ]]
}

@test "prefix S and prefix O are bound, and stay off a user's keys" {
    start_isolated_server
    tmux bind-key O display-message mine
    zsh -c 'source "$1"' _ "$DEV_ZSH" </dev/null
    [[ "$(tmux list-keys -T prefix | awk '$4 == "S"')" == *"__coordinator"* ]]
    [[ "$(tmux list-keys -T prefix | awk '$4 == "O"')" == *"display-message mine"* ]]
}

@test "prefix a inside the coordinator does not open its conversation twice" {
    grid_with_feat
    press_coordinator "$(pane_of '=dev-myrepo-grid:1')"
    local name sid; name="$(coordinators | cut -d'|' -f2)"
    sid="$(tmux show-options -w -t "=${name}:" -v @dev_agent_sid)"
    tmux new-session -d -s "ai-${name}-claude"
    tmux set-option -w -t "=ai-${name}-claude:" @dev_origin "$(pane_of "=${name}:")"
    # Without the fake launcher, so the claude command (and any sid) shows.
    run env DEV_AGENT_LAUNCH_CMD= zsh -c 'source "$1" 2>/dev/null; _dev_agent_command "$2"' _ "$DEV_ZSH" "$(pane_of "=ai-${name}-claude:")" </dev/null
    [[ "$output" == *claude* ]]
    [[ "$output" != *"$sid"* ]]
}

@test "prefix O and prefix S outside a grid say why, and exit cleanly" {
    # A non-zero exit from a key's run-shell makes tmux dump "... returned 1"
    # over the user's window; the display-message is the whole answer.
    start_isolated_server dev-plain
    run zsh "$DEV_ZSH" __dashboard "$(pane_of '=dev-plain:')" "" </dev/null
    [ "$status" -eq 0 ]
    [[ "$output" == *"No grid here"* ]]
    run zsh "$DEV_ZSH" __coordinator "$(pane_of '=dev-plain:')" "" </dev/null
    [ "$status" -eq 0 ]
    [[ "$output" == *"No grid here"* ]]
}

# What prefix 1-9 runs inside an agent popup; no client in tests.
press_switch() {
    run zsh "$DEV_ZSH" __switch "$1" "" "$2" </dev/null
}

@test "a digit in a popup whose grid is gone says so" {
    grid_with_feat
    tmux new-session -d -s orphan
    # A parent id that no longer exists, as after the grid was killed.
    tmux set-option -t '=orphan:' @dev_parent '$999'
    press_switch 1 "$(tmux display-message -p -t '=orphan:' '#{session_id}')"
    [[ "$output" == *"This popup's tabs are gone"* ]]
}

@test "a digit in a popup with no client showing its grid says so" {
    grid_with_feat
    tmux new-session -d -s popup
    tmux set-option -t '=popup:' @dev_parent "$(tmux display-message -p -t '=dev-myrepo-grid:' '#{session_id}')"
    press_switch 1 "$(tmux display-message -p -t '=popup:' '#{session_id}')"
    [[ "$output" == *"No client shows dev-myrepo-grid"* ]]
}
