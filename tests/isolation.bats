#!/usr/bin/env bats
# The suite must not read the developer's own settings or write their state.

export BATS_TEST_TIMEOUT="${BATS_TEST_TIMEOUT:-60}"

setup() {
    load test_helper
}

@test "a developer's exported DEV_* settings do not reach the tests" {
    export DEV_WINDOWS=one DEV_GRID_CMD=false DEV_KEY_AGENT=z DEV_WORKTREE_REMOVE_CMD=false
    isolate_tmux
    [ -z "$(compgen -e | grep '^DEV_')" ]
}

@test "state is written under the test's directory, not the developer's" {
    export XDG_STATE_HOME=/should/not/be/used
    isolate_tmux
    [[ "$XDG_STATE_HOME" == "$BATS_TEST_TMPDIR"/* ]]
}

@test "an agent opened without a launcher runs a stub, never a real tool" {
    isolate_tmux
    local tool
    for tool in claude agy kimi codex; do
        [ "$(command -v "$tool")" = "$BATS_TEST_TMPDIR/stub-bin/$tool" ]
    done
}

@test "isolated startup recovers once only when tmux exits before creating a session" {
    isolate_tmux
    cat > "$BATS_TEST_TMPDIR/stub-bin/tmux" <<'SH'
#!/bin/sh
if [ "$1" = has-session ]; then [ "$FAIL" = live ]; exit $?; fi
echo "$*" >> "$HOME/starts"
if [ "$FAIL" = once ] && [ "$(wc -l < "$HOME/starts")" -gt 1 ]; then exit 0; fi
if [ "$FAIL" = other ]; then echo "bad option" >&2; exit 2; fi
echo "server exited unexpectedly" >&2
exit 1
SH
    chmod +x "$BATS_TEST_TMPDIR/stub-bin/tmux"
    hash -r
    export FAIL=once
    run start_isolated_server keep
    [ "$status" -eq 0 ]
    [ "$(grep -cx -- '-f /dev/null new-session -d -s keep' "$HOME/starts")" -eq 2 ]
    : > "$HOME/starts"
    export FAIL=always
    run start_isolated_server keep
    [ "$status" -eq 1 ]
    [[ "$output" == *"server exited unexpectedly"* ]]
    [ "$(wc -l < "$HOME/starts")" -eq 2 ]
    : > "$HOME/starts"
    export FAIL=live
    run start_isolated_server keep
    [ "$status" -eq 1 ]
    [ "$(wc -l < "$HOME/starts")" -eq 1 ]
    : > "$HOME/starts"
    export FAIL=other
    run start_isolated_server keep
    [ "$status" -eq 2 ]
    [[ "$output" == *"bad option"* ]]
    [ "$(wc -l < "$HOME/starts")" -eq 1 ]
}
