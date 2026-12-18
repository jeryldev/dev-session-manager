#!/usr/bin/env bats
# Key bindings (plan Phase 3a, US-34, D17): bound once per change, never over
# a key someone else bound, and configurable.

export BATS_TEST_TIMEOUT="${BATS_TEST_TIMEOUT:-60}"

setup() {
    load test_helper
    DEV_ZSH="$PROJECT_ROOT/dev.zsh"
    isolate_tmux
    unset DEV_AI_CMD DEV_KEY_AGENT DEV_KEY_AGENT_SWITCH DEV_KEY_TERM DEV_KEY_GIT DEV_KEY_KB DEV_KEY_NEW
    start_isolated_server
}

teardown() {
    teardown_tmux
}

load_dev() { run zsh -c 'source "$1"' _ "$DEV_ZSH" </dev/null; }

dev_cmd() { run zsh -c 'source "$1" 2>/dev/null; shift; dev "$@"' _ "$DEV_ZSH" "$@" </dev/null; }

prefix_key() { tmux list-keys -T prefix | awk -v k="$1" '$4 == k'; }

# A PATH with only the tools dev needs, so kb and lazygit are absent whatever
# this machine has installed.
path_without_extras() {
    local dir="$BATS_TEST_TMPDIR/base-path" tool found
    mkdir -p "$dir"
    for tool in zsh sh tmux awk sed grep tr cksum cat mkdir mv rm sort od head tail cut wc env; do
        found="$(type -P "$tool")" && ln -sf "$found" "$dir/$tool"
    done
    printf '%s' "$dir"
}

# The shape v2.3.0 bound `prefix a` with, before any of this.
LEGACY_A='SESSION="ai-#{session_name}-#{window_index}-#{window_name}-claude"; tmux has-session -t "$SESSION" 2>/dev/null || tmux new-session -d -s "$SESSION" -c "#{pane_current_path}" "claude --enable-auto-mode"; tmux display-popup -w 90% -h 90% -b single -E "tmux attach-session -t $SESSION"'

@test "a new shell on an unchanged machine binds nothing" {
    # Plan 3a / review D5: binding ran on every shell start.
    load_dev
    tmux unbind-key -T prefix j
    load_dev
    [ -z "$(prefix_key j)" ]
}

@test "dev reload binds again regardless" {
    load_dev
    tmux unbind-key -T prefix j
    dev_cmd reload
    [[ "$(prefix_key j)" == *"display-popup"* ]]
}

@test "a changed setting rebinds on the next shell" {
    # Story C: an overnight change must take effect without a reload. The
    # first shell must not see the machine's own lazygit, or nothing changes.
    local base; base="$(path_without_extras)"
    run env PATH="$base" zsh -c 'source "$1"' _ "$DEV_ZSH" </dev/null
    [[ "$(prefix_key g)" != *"lazygit"* ]]
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    printf '#!/bin/sh\n' > "$BATS_TEST_TMPDIR/bin/lazygit"; chmod +x "$BATS_TEST_TMPDIR/bin/lazygit"
    run env PATH="$BATS_TEST_TMPDIR/bin:$base" zsh -c 'source "$1"' _ "$DEV_ZSH" </dev/null
    [[ "$(prefix_key g)" == *"lazygit"* ]]
}

@test "a key the user bound is left alone, and the conflict is reported" {
    # US-34.2
    tmux bind-key a display-message mine
    load_dev
    [[ "$(prefix_key a)" == *"display-message mine"* ]]
    [[ "$output" == *"prefix a"*"display-message mine"* ]]
}

@test "a user's repeatable binding is recognised as theirs" {
    # bind-key -r shifts list-keys' columns; matched by column, it looked free.
    tmux bind-key -r a display-message mine
    load_dev
    [[ "$(tmux list-keys -T prefix | grep -- '-T prefix *a ')" == *"display-message mine"* ]]
}

@test "a key bound by an older dev is upgraded" {
    # US-34.3 / review H1: 2.3.x bindings carry no marker but have a shape.
    tmux bind-key a run-shell "$LEGACY_A"
    load_dev
    [[ "$(prefix_key a)" == *"__agent"* ]]
}

@test "a configured key is used instead of the default" {
    # US-34.4
    export DEV_KEY_AGENT=V
    load_dev
    [[ "$(prefix_key V)" == *"__agent"* ]]
    [ -z "$(prefix_key a)" ]
}

@test "moving a key releases the old one dev had bound" {
    load_dev
    [[ "$(prefix_key a)" == *"__agent"* ]]
    export DEV_KEY_AGENT=V
    load_dev
    [ -z "$(prefix_key a)" ]
    [[ "$(prefix_key V)" == *"__agent"* ]]
}

@test "two actions on one key is a configuration error" {
    # US-34.5
    export DEV_KEY_AGENT=j
    load_dev
    [[ "$output" == *"prefix j"* ]]
    [ "$(tmux list-keys -T prefix | awk '$4 == "j"' | wc -l | tr -d ' ')" -eq 1 ]
}

@test "once the user frees a key, dev reload takes it" {
    # US-34.6
    tmux bind-key a display-message mine
    load_dev
    tmux unbind-key -T prefix a
    dev_cmd reload
    [[ "$(prefix_key a)" == *"__agent"* ]]
}

@test "dev help lists each key and says which are not bound" {
    # US-34.7
    tmux bind-key a display-message mine
    load_dev
    dev_cmd help
    [[ "$output" == *"Prefix a"*"not bound"* ]]
    [[ "$output" == *"Prefix j"*"Terminal"* ]]
}

@test "a key setting that is not a key is refused" {
    dev_cmd config set key_agent "ab"
    [ "$status" -ne 0 ]
    [[ "$output" == *"not a tmux key"* ]]
}

@test "a user's own popup binding with dev's flags is never taken for dev's" {
    # The user's cheatsheet and worktree-manager keys use the same
    # display-popup flags as dev's popups. Only dev's own text marks a
    # binding as dev's, so moving a dev key never unbinds them.
    tmux bind-key h run-shell 'tmux display-popup -w 90% -h 90% -b single -E "less -R ~/cheatsheet.md"'
    tmux bind-key T run-shell 'tmux display-popup -w 90% -h 90% -b single -E "my-manager.sh"'
    export DEV_KEY_AGENT=V
    load_dev
    [[ "$(prefix_key h)" == *"cheatsheet.md"* ]]
    [[ "$(prefix_key T)" == *"my-manager.sh"* ]]
}

@test "prefix 1-9 go to a tab, or from inside an agent to that tab's agent" {
    # Owner decision 2026-10-20: the digits follow context.
    load_dev
    local digit
    for digit in 1 5 9; do
        [[ "$(prefix_key "$digit")" == *"__switch ${digit} "*"select-window -t :=${digit}"* ]]
    done
    [[ "$(prefix_key 1)" == *'#{==:#{@dev_popup_kind},ai}'* ]]
    [[ "$(prefix_key 1)" == *'#{==:#{@dev_popup_kind},coordinator}'* ]]
}

@test "a digit the user bound is left alone" {
    tmux bind-key 3 display-message mine
    load_dev
    [[ "$(prefix_key 3)" == *"display-message mine"* ]]
    [[ "$(prefix_key 4)" == *"__switch 4 "* ]]
}

@test "a dev key set to a digit keeps its action there" {
    export DEV_KEY_AGENT=3
    load_dev
    [[ "$(prefix_key 3)" == *"__agent"* ]]
    [[ "$(prefix_key 4)" == *"__switch 4 "* ]]
}

@test "tmux 3.8's own prefix g (its move menu) is replaced, like the stock digits" {
    # tmux 3.8 binds prefix g to switch-client -T move by default; dev's git
    # popup has had g since 2.1. Bound here so every tmux version shows it.
    tmux bind-key g switch-client -T move
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    printf '#!/bin/sh\n' > "$BATS_TEST_TMPDIR/bin/lazygit"; chmod +x "$BATS_TEST_TMPDIR/bin/lazygit"
    run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" zsh -c 'source "$1"' _ "$DEV_ZSH" </dev/null
    [[ "$(prefix_key g)" == *"lazygit"* ]]
    [[ "$output" != *"prefix g"* ]]
}

@test "an ai_cmd with flags in it leaves the agent key unbound and says where flags go" {
    export DEV_AI_CMD='claude --x'
    load_dev
    [ -z "$(prefix_key a)" ]
    [[ "$output" == *"DEV_AI_ARGS"* ]]
}

@test "prefix A is bound to the per-tab agent switcher by default, and configurable via key_agent_switch" {
    load_dev
    [[ "$(prefix_key A)" == *"__dialog"*"Switch AI tool"* ]]
    export DEV_KEY_AGENT_SWITCH=V
    load_dev
    [ -z "$(prefix_key A)" ]
    [[ "$(prefix_key V)" == *"__dialog"*"Switch AI tool"* ]]
}

@test "prefix A is left alone when the user bound it" {
    tmux bind-key A display-message mine
    load_dev
    [[ "$(prefix_key A)" == *"display-message mine"* ]]
    [[ "$output" == *"prefix A"*"display-message mine"* ]]
}

@test "the factory shortcut respects an existing F and can move to another key" {
    tmux bind-key F display-message mine
    load_dev
    [[ "$(prefix_key F)" == *"display-message mine"* ]]
    [[ "$output" == *"prefix F"* ]]
    export DEV_KEY_FACTORY=V
    load_dev
    [[ "$(prefix_key V)" == *"__board "* ]]
    [[ "$(prefix_key F)" == *"display-message mine"* ]]
}
