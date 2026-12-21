#!/usr/bin/env bats
# Multiple real grids, factory records and a real terminal. Never contact a provider.
export BATS_TEST_TIMEOUT=80

setup() {
    load test_helper
    isolate_tmux
    isolate_git
    DEV="$PROJECT_ROOT/dev.zsh"
    export SHELL=/bin/sh TERM=xterm-256color
    ONE="$(make_repo alpha)"
    TWO="$(make_repo beta)"
    FEAT="$CODE/feature one"
    git -C "$ONE" worktree add -q -b feat "$FEAT"
    run_grid "$ONE"
    run_grid "$TWO"
}

teardown() {
    if [ -n "${CLIENT:-}" ]; then kill "$CLIENT" 2>/dev/null || true; fi
    teardown_tmux
}

task() {
    (cd "$FEAT" && zsh "$DEV" factory begin 'Fix duplicate payouts' --accept 'One posting per request' "$@")
}

board() {
    run zsh -c 'cd "$1" && shift && zsh "$@"' _ "$HOME" "$DEV" factory board "$@" </dev/null
}

@test "board spans grids from outside a repo and reports failed checks without leaking notes" {
    task
    (cd "$FEAT" && zsh "$DEV" factory handoff 'private detail')
    (cd "$FEAT" && zsh "$DEV" factory check smoke -- false) || true
    board --json
    [ "$status" -eq 0 ]
    [[ "$output" != *"private detail"* ]]
    printf '%s' "$output" | python3 -c '
import json,sys
rows=json.load(sys.stdin)
assert len(rows)==3 and {r["project"] for r in rows}=={"alpha","beta"},rows
r=next(row for row in rows if row["branch"]=="feat")
assert r["path"]==sys.argv[1] and r["goal"]=="Fix duplicate payouts"
assert r["results"]["smoke"]=="failed" and r["attention"]=="failed",r
' "$FEAT"
    board --attention --once
    [[ "$output" == *"Fix duplicate payouts"* && "$output" != *beta* ]]
    [ -z "$(git -C "$TWO" status --porcelain)" ]
}

@test "board keeps the task identity after a renumber and marks evidence stale" {
    task
    (cd "$FEAT" && zsh "$DEV" factory check test -- true)
    tmux swap-window -s '=dev-alpha-grid:1' -t '=dev-alpha-grid:2'
    touch "$FEAT/untracked"
    board --attention --json
    [ "$status" -eq 0 ]
    printf '%s' "$output" | python3 -c '
import sys,json
row,=json.load(sys.stdin)
assert row["attention"]=="stale" and row["tab"]==1 and row["branch"]=="feat",row'
}

@test "bug, performance, refactor and feature playbooks survive handoff and protect read-only review" {
    for pair in "bug:reproducer" "performance:baseline" "refactor:parity" "feature:acceptance"; do
        task --kind "${pair%:*}" --new
        run zsh -c 'cd "$1" && zsh "$2" factory brief --review' _ "$FEAT" "$DEV"
        [ "$status" -eq 0 ]
        [[ "$output" == *"Read only"* && "$output" == *"${pair#*:}"* ]]
    done
}

@test "the board omits ordinary tmux sessions and handles missing workspaces" {
    tmux new-session -d -s unrelated
    git -C "$ONE" worktree remove "$FEAT"
    board --attention --json
    [ "$status" -eq 0 ]
    printf '%s' "$output" | python3 -c '
import json,sys
r,=json.load(sys.stdin)
assert r["attention"]=="missing" and r["tab"]==2,r'
}

wait_text() {
    local i
    for i in $(seq 1 100); do
        tmux capture-pane -p -t "$PANE" 2>/dev/null | grep -qF "$1" && return 0
        sleep .15
    done
    tmux capture-pane -p -t "$PANE" || true
    return 1
}

@test "interactive board searches tasks, opens a brief and a task diff, and exits cleanly" {
    task
    echo 'one payment' >"$FEAT/postings"
    git -C "$FEAT" add postings
    git -C "$FEAT" commit -qm post
    PANE="$(tmux new-session -P -F '#{pane_id}' -d -s board -x 128 -y 32 "zsh '$DEV' factory board; echo BOARD_EXIT; exec sleep 120")"
    wait_text 'Fix duplicate payouts'
    tmux send-keys -t "$PANE" / d u p l i c a t e Enter
    wait_text 'One posting per request'
    tmux send-keys -t "$PANE" b
    wait_text 'Verification history'
    tmux send-keys -t "$PANE" d
    wait_text '+one payment'
    tmux resize-window -t "$PANE" -x 69 -y 19
    wait_text '+one payment'
    tmux send-keys -t "$PANE" q
    wait_text 'BOARD_EXIT'
}

@test "the factory shortcut opens the board and Enter goes to the right project" {
    local keys="$BATS_TEST_TMPDIR/keys" screen="$BATS_TEST_TMPDIR/screen" i
    mkfifo "$keys"
    python3 "$PROJECT_ROOT/tests/pty_client.py" "$keys" "$screen" 150 44 -- tmux attach-session -t '=dev-alpha-grid' &
    CLIENT=$!
    for i in {1..80}; do [ -n "$(tmux list-clients)" ] && break; sleep .1; done
    tmux list-keys -T prefix | grep -q '__board '
    printf '\002F' > "$keys"
    for i in {1..80}; do
        PANE="$(tmux list-panes -a -F '#{session_name} #{pane_id}' | awk '/^dlg-/ {print $2;exit}')"
        [ -n "$PANE" ] && break
        sleep .15
    done
    wait_text 'beta'
    tmux send-keys -t "$PANE" / b e t a Enter Enter
    for i in {1..100}; do
        if [ "$(tmux list-clients -F '#{session_name}')" = dev-beta-grid ]; then return 0; fi
        sleep .15
    done
    tmux list-clients -F '#{session_name}'
    return 1
}

@test "new task wizard, handoff and cancelled send operate on the selected worktree" {
    PANE="$(tmux new-session -P -F '#{pane_id}' -d -s board -x 122 -y 34 "zsh '$DEV' factory board; exec sleep 120")"
    wait_text 'feature one'
    tmux send-keys -t "$PANE" / f e a t Enter N
    wait_text '1 bug'
    tmux send-keys -t "$PANE" 1
    wait_text 'Goal'
    tmux send-keys -t "$PANE" f i x Space r a c e Enter
    wait_text 'Acceptance'
    tmux send-keys -t "$PANE" n o Space r a c e Enter b m
    wait_text 'fix race'
    tmux send-keys -t "$PANE" h
    wait_text 'Handoff'
    tmux send-keys -t "$PANE" l o c k Enter
    wait_text 'Handoff saved'
    tmux send-keys -t "$PANE" s 2
    wait_text 'Send build'
    tmux send-keys -t "$PANE" n q
    (cd "$FEAT" && zsh "$DEV" factory status --json) | python3 -c '
import json,sys
s=json.load(sys.stdin)
assert s["task"]["kind"]=="bug" and s["task"]["risk"]=="medium" and s["handoffs"]==["lock"],s'
    [ -z "$(tmux list-sessions -F '#{session_name}' | grep '^ai-')" ]
}

@test "board verification streams a named check in the chosen workspace and returns to the result" {
    task
    local profile
    profile="$(cd "$FEAT" && zsh "$DEV" factory profile --init)"
    echo '{"checks":{"smoke":["git","branch","--show-current"]}}' > "$profile"
    PANE="$(tmux new-session -P -F '#{pane_id}' -d -s checks -x 120 -y 34 "zsh '$DEV' board; exec sleep 120")"
    wait_text 'Fix duplicate payouts'
    tmux send-keys -t "$PANE" / p a y o u t s Enter v
    wait_text 'Check (smoke)'
    tmux send-keys -t "$PANE" s m o k e Enter
    wait_text 'Run smoke in alpha/feat?'
    tmux send-keys -t "$PANE" y
    wait_text 'Press Enter to return'
    tmux capture-pane -p -t "$PANE" | grep -x feat
    tmux send-keys -t "$PANE" Enter
    wait_text 'smoke   passed'
    tmux send-keys -t "$PANE" q
}

@test "confirmed review dispatch uses the chosen tool and the selected task" {
    task --kind bug
    cat > "$BATS_TEST_TMPDIR/reviewer" <<'SH'
stty -echo
printf '────\n❯ '
while IFS= read -r line; do
    printf '%s\n' "$line" > "$HOME/delivered"
    printf '\n❯ %s\n────\n❯ ' "$line"
done
SH
    export DEV_AGENT_LAUNCH_CMD="sh '$BATS_TEST_TMPDIR/reviewer'"
    zsh -c 'source "$1"' _ "$DEV" </dev/null
    PANE="$(tmux new-session -P -F '#{pane_id}' -d -s review -x 120 -y 34 "zsh '$DEV' board; exec sleep 120")"
    wait_text 'Fix duplicate payouts'
    tmux send-keys -t "$PANE" / p a y o u t s Enter r 2
    wait_text 'Send review #1 to codex?'
    [ ! -f "$HOME/delivered" ]
    tmux send-keys -t "$PANE" y
    wait_text 'Delivered'
    local brief
    brief="$(sed 's/^Read and follow the instructions in //' "$HOME/delivered")"
    grep -F 'Read only' "$brief"
    grep -F 'minimal reproducer' "$brief"
    [ "$(tmux show-options -w -t '=dev-alpha-grid:2' -qv @dev_ai_cmd)" = codex ]
    tmux send-keys -t "$PANE" q
}

@test "rechecking one selection reads only that stable window after it moves" {
    local sid wid
    sid="$(tmux display-message -p -t '=dev-alpha-grid:2' '#{session_id}')"
    wid="$(tmux display-message -p -t '=dev-alpha-grid:2' '#{window_id}')"
    tmux swap-window -s '=dev-alpha-grid:2' -t '=dev-alpha-grid:1'
    run zsh "$DEV" __board_rows "$sid" "$wid"
    [ "$status" -eq 0 ]
    [ "${#lines[@]}" -eq 1 ]
    [[ "$output" == *"$FEAT"* ]]
}

@test "quick task accepts a single goal, supports cancel and local-only with no provider" {
    PANE="$(tmux new-session -P -F '#{pane_id}' -d -s quick -x 120 -y 26 "zsh '$DEV' board; exec sleep 120")"
    wait_text 'feature one'
    tmux send-keys -t "$PANE" / f e a t Enter n
    wait_text 'Goal'
    tmux send-keys -t "$PANE" c a n c e l Enter
    wait_text 'local'
    tmux send-keys -t "$PANE" Escape
    sleep .2
    [ ! -e "$XDG_STATE_HOME/dev-session-manager/factory" ]
    tmux send-keys -t "$PANE" n r e s u m e Enter
    wait_text 'local'
    tmux send-keys -t "$PANE" l
    wait_text 'Task 1'
    (cd "$FEAT" && zsh "$DEV" factory status --json) | grep -q '"acceptance": "resume"'
    ! tmux list-sessions -F '#{session_name}' | grep '^ai-'
    tmux send-keys -t "$PANE" q
}

@test "quick send uses the selected agent without a picker, refreshes stay passive" {
    export DEV_AI_CMD=codex
    cat >"$BATS_TEST_TMPDIR/quick-agent" <<'SH'
stty -echo
printf '────\n❯ '
while IFS= read -r msg; do
    printf '%s\n' "$msg" >>"$HOME/quick-sends"
    printf '\n❯ %s\n────\n❯ ' "$msg"
done
SH
    export DEV_AGENT_LAUNCH_CMD="sh '$BATS_TEST_TMPDIR/quick-agent'"
    zsh -c 'source "$1"' _ "$DEV" </dev/null
    PANE="$(tmux new-session -P -F '#{pane_id}' -d -s quick -x 120 -y 28 "zsh '$DEV' board; exec sleep 120")"
    wait_text 'feature one'
    tmux send-keys -t "$PANE" / f e a t Enter n t r a c k Enter
    wait_text "s send to codex"
    [ ! -e "$HOME/quick-sends" ]
    tmux send-keys -t "$PANE" s
    wait_text "Brief delivered"
    grep -F 'track' "$(sed 's/^Read and follow the instructions in //' "$HOME/quick-sends")"
    tmux send-keys -t "$PANE" Space R
    wait_text "RECENT"
    [ "$(wc -l <"$HOME/quick-sends")" -eq 1 ]
    tmux send-keys -t "$PANE" q
}

@test "queue selection and PR guard stay local until explicit confirmation" {
    local profile
    profile="$(cd "$ONE" && zsh "$DEV" factory profile --init)"
    echo '{"guarded_merge":true}' > "$profile"
    mkdir -p "$ONE/bin"
    printf '#!/bin/sh\necho "guard $*" | tee "$HOME/guard"\n' > "$ONE/bin/guarded-merge"
    chmod +x "$ONE/bin/guarded-merge"
    PANE="$(tmux new-session -P -F '#{pane_id}' -d -s ctl -x 120 -y 30 "zsh '$DEV' board; exec sleep 120")"
    wait_text 'feature one'
    tmux send-keys -t "$PANE" / f e a t Enter + l a n e Enter t
    wait_text 'QUEUE'
    wait_text '1  lane'
    tmux send-keys -t "$PANE" t 1 Enter
    wait_text 'Task 1'
    tmux send-keys -t "$PANE" p 3 2 Enter
    wait_text 'Run bin/guarded-merge 32 --dry-run'
    [ ! -e "$HOME/guard" ]
    tmux send-keys -t "$PANE" y
    wait_text 'guard 32 --dry-run'
    [ -e "$HOME/guard" ]
    tmux send-keys -t "$PANE" q
}

@test "recent tasks can be inspected on the empty board after all grids close" {
    task
    tmux new-session -d -s unrelated
    tmux kill-session -t '=dev-alpha-grid'
    tmux kill-session -t '=dev-beta-grid'
    PANE="$(tmux new-session -P -F '#{pane_id}' -d -s recent -x 90 -y 24 "zsh '$DEV' board; exec sleep 120")"
    wait_text 'No grids open'
    tmux send-keys -t "$PANE" R
    wait_text 'Fix duplicate payouts'
    tmux send-keys -t "$PANE" Escape
    wait_text 'No grids open'
    tmux send-keys -t "$PANE" q
}

@test "repeated passive snapshots never invoke providers trackers checks or merge helpers" {
    local profile tool
    profile="$(cd "$ONE" && zsh "$DEV" factory profile --init)"
    echo '{"guarded_merge":true,"checks":{"unit":["unit-sentinel"]}}' > "$profile"
    mkdir -p "$ONE/bin" "$ONE/.agents/skills/harness-task" "$ONE/.agents/skills/rcl-converge"
    touch "$ONE/.agents/skills/"{harness-task,rcl-converge}/SKILL.md
    for tool in gh infraone codex claude kimi agy unit-sentinel; do
        printf '#!/bin/sh\necho called >> "$HOME/unwanted"\nexit 91\n' >"$BATS_TEST_TMPDIR/stub-bin/$tool"
        chmod +x "$BATS_TEST_TMPDIR/stub-bin/$tool"
    done
    cp "$BATS_TEST_TMPDIR/stub-bin/gh" "$ONE/bin/guarded-merge"
    for i in 1 2 3; do
        board --json
        [ "$status" = 0 ]
        [[ "$output" == *'"rcl": true'* ]]
    done
    [ ! -e "$HOME/unwanted" ]
    [ ! -e "$XDG_STATE_HOME/dev-session-manager/factory" ]
}

@test "one project and one tab are identified in the board heading" {
    tmux kill-session -t '=dev-alpha-grid'
    PANE="$(tmux new-session -P -F '#{pane_id}' -d -s heading -x 100 -y 24 "zsh '$DEV' board; exec sleep 120")"
    wait_text '1 project   1 tab   0 working'
    tmux send-keys -t "$PANE" q
}

@test "board confirms automation, shows the verdict and never repeats it on refresh" {
    task
    local profile
    profile="$(cd "$FEAT" && zsh "$DEV" factory profile --init)"
    cat > "$profile" <<'JSON'
{"automation":{"build":["touch","result"],"review":["echo","APPROVE"]},
 "checks":{"smoke":["test","-f","result"]}}
JSON
    PANE="$(tmux new-session -P -F '#{pane_id}' -d -s execute -x 120 -y 34 "zsh '$DEV' board; exec sleep 120")"
    wait_text 'Fix duplicate payouts'
    tmux send-keys -t "$PANE" / p a y o u t s Enter x
    wait_text 'Confirm run'
    [ ! -f "$FEAT/result" ]
    tmux send-keys -t "$PANE" y
    wait_text 'Press Enter to return'
    [ -f "$FEAT/result" ]
    tmux send-keys -t "$PANE" Enter
    wait_text 'review · approved'
    tmux send-keys -t "$PANE" q
    board --json
    [[ "$output" == *'"state": "approved"'* && "$output" != *'"touch"'* ]]
    echo edit >> "$FEAT/result"
    board --attention --json
    [[ "$output" == *'"state": "stale"'* ]]
}

@test "first x shows setup, Esc cancels, o approves once without starting work" {
    local profile
    profile="$(cd "$FEAT" && zsh "$DEV" factory profile | head -1)"
    echo '{"scripts":{"test":"touch ran"}}' > "$FEAT/package.json"
    git -C "$FEAT" add package.json
    git -C "$FEAT" commit -qm node
    PANE="$(tmux new-session -P -F '#{pane_id}' -d -s setup -x 120 -y 34 "zsh '$DEV' board; exec sleep 120")"
    wait_text 'feature one'
    tmux send-keys -t "$PANE" / f e a t Enter x
    wait_text 'PROJECT SETUP'
    wait_text 'npm test'
    tmux send-keys -t "$PANE" Escape
    wait_text 'o review project setup'
    [ ! -f "$profile" ]
    tmux send-keys -t "$PANE" o
    wait_text 'PROJECT SETUP'
    tmux send-keys -t "$PANE" y
    wait_text 'Profile saved'
    tmux send-keys -t "$PANE" o
    wait_text 'Already configured'
    tmux send-keys -t "$PANE" q
    [ -f "$profile" ]
    [ ! -e "$FEAT/ran" ]
    [ ! -e "$XDG_STATE_HOME/dev-session-manager/factory" ]
    (cd "$ONE" && zsh "$DEV" factory doctor --json) | grep '"configured": true'
}

@test "setup refuses to save if the check changes under the board preview" {
    local profile
    profile="$(cd "$FEAT" && zsh "$DEV" factory profile | head -1)"
    echo '{"scripts":{"test":"echo original"}}' > "$FEAT/package.json"
    git -C "$FEAT" add package.json
    git -C "$FEAT" commit -qm node
    PANE="$(tmux new-session -P -F '#{pane_id}' -d -s drift -x 120 -y 34 "zsh '$DEV' board; exec sleep 120")"
    wait_text 'feature one'
    tmux send-keys -t "$PANE" / f e a t Enter o
    wait_text 'PROJECT SETUP'
    echo '{"scripts":{"test":"touch unexpected"}}' > "$FEAT/package.json"
    tmux send-keys -t "$PANE" y
    wait_text 'Setup changed'
    tmux send-keys -t "$PANE" q
    [ ! -e "$profile" ]
    [ ! -e "$FEAT/unexpected" ]
}

@test "setup offers manual checks without enrolling the detected builder" {
    local profile
    profile="$(cd "$FEAT" && zsh "$DEV" factory profile | head -1)"
    echo '{"scripts":{"test":"touch ran"}}' > "$FEAT/package.json"
    git -C "$FEAT" add package.json
    git -C "$FEAT" commit -qm node
    PANE="$(tmux new-session -P -F '#{pane_id}' -d -s manual -x 120 -y 34 "zsh '$DEV' board; exec sleep 120")"
    wait_text 'feature one'
    tmux send-keys -t "$PANE" / f e a t Enter o
    wait_text 'PROJECT SETUP'
    tmux send-keys -t "$PANE" m
    wait_text 'Manual checks selected'
    tmux send-keys -t "$PANE" y
    wait_text 'Profile saved'
    tmux send-keys -t "$PANE" q
    python3 -c 'import json,sys
p=json.load(open(sys.argv[1]))
assert p["checks"]=={"test":["npm","test"]} and p["automation"] is None' "$profile"
    [ ! -e "$FEAT/ran" ]
}

@test "board shows every local worktree and cached PRs without requiring another grid or agent" {
    git -C "$ONE" remote add origin git@github.com:example/app.git
    git -C "$ONE" worktree add -q -b extra "$CODE/extra"
    PANE="$(tmux new-session -P -F '#{pane_id}' -d -s board -x 135 -y 35 "zsh '$DEV' factory board; echo BOARD_EXIT; exec sleep 120")"
    wait_text 'alpha'
    tmux send-keys -t "$PANE" w
    wait_text 'Local worktrees'
    wait_text 'extra'
    tmux send-keys -t "$PANE" P
    wait_text 'No tracked PRs'
    tmux send-keys -t "$PANE" u
    wait_text 'Dedicated lane approval'
    tmux send-keys -t "$PANE" q
    wait_text 'BOARD_EXIT'
}

@test "a normal project session can inspect lanes without opening a DSM grid" {
    start_isolated_server
    tmux kill-session -t '=dev-alpha-grid'
    tmux kill-session -t '=dev-beta-grid'
    PANE="$(tmux new-session -P -F '#{pane_id}' -d -s plain -c "$ONE" -x 106 -y 25 "zsh '$DEV' board; echo BOARD_EXIT; exec sleep 120")"
    wait_text 'No grids open'
    tmux send-keys -t "$PANE" w
    wait_text 'Local worktrees'
    wait_text 'feat  '
    tmux send-keys -t "$PANE" Escape
    wait_text 'No grids open'
    tmux send-keys -t "$PANE" q
    wait_text 'BOARD_EXIT'
}

@test "board refresh reads only the chosen PR once and cached view stays offline" {
    git -C "$ONE" remote add origin git@github.com:demo/example.git
    cat > "$BATS_TEST_TMPDIR/stub-bin/gh" <<'SH'
#!/bin/sh
echo "$@" >> "$HOME/requests"
test "$*" = 'api --hostname github.com --method GET repos/demo/example/pulls/31' || exit 1
sha=$(git rev-parse HEAD)
cat <<JSON
{"number":31,"state":"closed","merged":false,"merged_at":null,
"head":{"ref":"main","sha":"$sha","repo":{"full_name":"demo/example"}},
"base":{"ref":"release","sha":"$sha","repo":{"full_name":"demo/example"}}}
JSON
SH
    chmod +x "$BATS_TEST_TMPDIR/stub-bin/gh"
    PANE="$(tmux new-session -P -F '#{pane_id}' -d -s refresh -x 124 -y 32 "zsh '$DEV' board; echo END_BOARD; exec sleep 120")"
    wait_text 'alpha'
    tmux send-keys -t "$PANE" f Escape
    wait_text 'WORKSPACES'
    [ ! -f "$HOME/requests" ]
    tmux send-keys -t "$PANE" f 3 1 Enter
    wait_text '#31 closed'
    tmux send-keys -t "$PANE" w
    wait_text 'Local worktrees'
    tmux send-keys -t "$PANE" P
    wait_text '#31 closed'
    [ "$(wc -l <"$HOME/requests")" -eq 1 ]
    tmux send-keys -t "$PANE" q
    wait_text 'END_BOARD'
}
