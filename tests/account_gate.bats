#!/usr/bin/env bats
# The account check: one read-only identity query against the contract's login.
# A stub gh stands first on PATH. No real GitHub call is made.
export BATS_TEST_TIMEOUT=80

setup() {
    load test_helper
    isolate_tmux
    isolate_git
    DEV="$PROJECT_ROOT/dev.zsh"
    REPO="$(make_repo "account app")"
    cd "$REPO"
    PROFILE="$(zsh "$DEV" factory profile | head -1)"
    mkdir -p "$(dirname "$PROFILE")"
    CALLS="$BATS_TEST_TMPDIR/gh-calls"
}

teardown() { teardown_tmux; }

factory() { run zsh "$DEV" factory "$@"; }
use_profile() { printf '%s' "$1" >"$PROFILE"; }
begin_task() {
    factory begin 'Post the release note' --accept 'Posted as the right account'
    [ "$status" -eq 0 ]
}

# A stub gh that records its arguments, then runs the given shell body.
stub_gh() {
    cat >"$BATS_TEST_TMPDIR/stub-bin/gh" <<SH
#!/bin/sh
printf '%s\n' "\$*" >>"$CALLS"
$1
SH
    chmod +x "$BATS_TEST_TMPDIR/stub-bin/gh"
}

# PATH without any gh: each directory holding one is mirrored without it.
hide_gh() {
    rm -f "$BATS_TEST_TMPDIR/stub-bin/gh"
    local dir entry mirror new="" n=0
    local IFS=:
    for dir in $PATH; do
        if [ -x "$dir/gh" ] && [ ! -d "$dir/gh" ]; then
            n=$((n + 1)); mirror="$BATS_TEST_TMPDIR/nogh$n"; mkdir -p "$mirror"
            for entry in "$dir"/*; do
                [ "${entry##*/}" = gh ] || ln -s "$entry" "$mirror/${entry##*/}"
            done
            dir="$mirror"
        fi
        new="${new:+$new:}$dir"
    done
    export PATH="$new"
    ! command -v gh >/dev/null
}

@test "a matching login passes, is recorded and shows in status" {
    use_profile '{"contract":{"account":"octo-dev"}}'
    begin_task
    stub_gh 'echo Octo-Dev'
    factory account
    [ "$status" -eq 0 ]
    [ "$output" = "ACCOUNT OK Octo-Dev" ]
    [ "$(cat "$CALLS")" = "api user --jq .login" ]
    factory status
    [[ "$output" == *"Account OK · Octo-Dev"* ]]
    factory status --json
    printf '%s' "$output" | python3 -c '
import json,sys
a=json.load(sys.stdin)["account"]
assert a["outcome"]=="ok" and a["expected"]=="octo-dev" and a["actual"]=="Octo-Dev" and a["recorded"]>0, a'
}

@test "a different login exits 7 naming both and the board asks for attention" {
    export SHELL=/bin/sh TERM=xterm-256color
    use_profile '{"contract":{"account":"octo-dev"}}'
    git worktree add -q -b feat "$CODE/lane"
    run_grid "$REPO"
    stub_gh 'echo someone-else'
    (cd "$CODE/lane" && zsh "$DEV" factory begin 'Post the release note' --accept 'Right account')
    run zsh -c 'cd "$1" && zsh "$2" factory account' _ "$CODE/lane" "$DEV"
    [ "$status" -eq 7 ]
    [ "$output" = "ACCOUNT MISMATCH expected octo-dev got someone-else" ]
    run zsh -c 'cd "$1" && zsh "$2" factory status' _ "$CODE/lane" "$DEV"
    [[ "$output" == *"Account mismatch · expected octo-dev, got someone-else"* ]]
    run zsh -c 'cd "$1" && zsh "$2" factory board --json' _ "$HOME" "$DEV"
    [ "$status" -eq 0 ]
    printf '%s' "$output" | python3 -c '
import json,sys
rows=json.load(sys.stdin)
r=next(x for x in rows if x["branch"]=="feat")
assert r["attention"]=="account" and r["account"]["outcome"]=="mismatch", r
assert all(x.get("attention")!="account" for x in rows if x["branch"]!="feat")'
    run zsh -c 'cd "$1" && zsh "$2" factory board --attention --once' _ "$HOME" "$DEV"
    [[ "$output" == *"Post the release note"* && "$output" == *"account"* ]]
}

@test "a passing check after a mismatch clears the board's attention" {
    use_profile '{"contract":{"account":"octo-dev"}}'
    begin_task
    stub_gh 'echo someone-else'
    factory account
    [ "$status" -eq 7 ]
    stub_gh 'echo octo-dev'
    factory account
    [ "$status" -eq 0 ]
    factory status --json
    printf '%s' "$output" | python3 -c '
import json,sys
assert json.load(sys.stdin)["account"]["outcome"]=="ok"'
}

@test "no gh on PATH fails closed with exit 8" {
    use_profile '{"contract":{"account":"octo-dev"}}'
    begin_task
    hide_gh
    factory account
    [ "$status" -eq 8 ]
    [[ "$output" == "ACCOUNT UNVERIFIED"*"gh"*"not found"* ]]
    factory status
    [[ "$output" == *"Account unverified · missing"* ]]
}

@test "gh failing exits 8 and its error output is not repeated" {
    use_profile '{"contract":{"account":"octo-dev"}}'
    begin_task
    stub_gh 'echo "secret-looking detail" >&2; exit 4'
    factory account
    [ "$status" -eq 8 ]
    [[ "$output" == "ACCOUNT UNVERIFIED"*"exit 4"* ]]
    [[ "$output" != *"secret-looking"* ]]
    # A login printed by a failing gh is not trusted.
    stub_gh 'echo octo-dev; exit 1'
    factory account
    [ "$status" -eq 8 ]
    [[ "$output" == "ACCOUNT UNVERIFIED failed"* ]]
}

@test "a gh that hangs times out with exit 8" {
    use_profile '{"contract":{"account":"octo-dev"}}'
    begin_task
    stub_gh 'exec sleep 60'
    factory account
    [ "$status" -eq 8 ]
    [[ "$output" == "ACCOUNT UNVERIFIED"*"timed out"* ]]
}

@test "empty or non-login output is unreadable, never a pass" {
    use_profile '{"contract":{"account":"octo-dev"}}'
    begin_task
    stub_gh 'true'
    factory account
    [ "$status" -eq 8 ]
    [[ "$output" == "ACCOUNT UNVERIFIED"*"no login"* ]]
    stub_gh 'printf "octo-dev\nextra\n"'
    factory account
    [ "$status" -eq 8 ]
    [[ "$output" != *"octo-dev"* && "$output" != *"extra"* ]]
    stub_gh 'echo "octo dev"'
    factory account
    [ "$status" -eq 8 ]
    [[ "$output" != *"octo dev"* ]]
    factory status --json
    printf '%s' "$output" | python3 -c '
import json,sys
assert json.load(sys.stdin)["account"]["outcome"]=="unreadable"'
}

@test "without a configured account gh is never called" {
    stub_gh 'echo octo-dev'
    use_profile '{"contract":"standard"}'
    begin_task
    factory account
    [ "$status" -eq 8 ]
    [[ "$output" == "ACCOUNT UNVERIFIED"*"contract.account"* ]]
    use_profile '{}'
    factory account
    [ "$status" -eq 8 ]
    [ ! -e "$CALLS" ]
}

@test "json output and no record without a task" {
    use_profile '{"contract":{"account":"octo-dev"}}'
    stub_gh 'echo octo-dev'
    factory account --json
    [ "$status" -eq 0 ]
    printf '%s' "$output" | python3 -c '
import json,sys
lines=[l for l in sys.stdin.read().splitlines() if l.startswith("{")]
d=json.loads(lines[-1])
assert d=={"ok":True,"outcome":"ok","expected":"octo-dev","actual":"octo-dev","recorded":False}, d'
    [[ "$output" == *"Not recorded: no task on this branch."* ]]
}

@test "the brief's account step names the command only when an account is set" {
    use_profile '{"contract":{"account":"octo-dev"}}'
    begin_task
    factory brief
    [[ "$output" == *"run dev factory account right before each gh write"* && "$output" == *"octo-dev"* ]]
    use_profile '{"contract":"standard"}'
    factory brief
    [[ "$output" != *"dev factory account"* && "$output" == *"No account is configured"* ]]
}

@test "a store that cannot be written still prints the result and keeps the exit" {
    use_profile '{"contract":{"account":"octo-dev"}}'
    begin_task
    store="$(find "${XDG_STATE_HOME:-$HOME/.local/state}/dev-session-manager" -name tasks.sqlite3 | head -1)"
    [ -n "$store" ]
    chmod 444 "$store"
    stub_gh 'echo octo-dev'
    factory account
    chmod 644 "$store"
    [ "$status" -eq 0 ]
    [[ "$output" == *"ACCOUNT OK octo-dev"* ]]
    [[ "$output" == *"Not recorded: the task store could not be written."* ]]
    stub_gh 'echo someone-else'
    chmod 444 "$store"
    factory account
    chmod 644 "$store"
    [ "$status" -eq 7 ]
}

@test "contract login change invalidates the status and board account result" {
    export SHELL=/bin/sh TERM=xterm-256color
    use_profile '{"contract":{"account":"octo-dev"}}'
    git worktree add -q -b feat "$CODE/lane"
    run_grid "$REPO"
    cd "$CODE/lane"
    begin_task
    stub_gh 'echo Octo-Dev'
    factory account
    [ "$status" -eq 0 ]
    use_profile '{"contract":{"account":"another-login"}}'
    factory status
    [[ "$output" == *"Account stale"* && "$output" != *"Account OK"* ]]
    factory board --json
    python3 -c 'import sys,json; r=next(x for x in json.load(sys.stdin) if x["branch"]=="feat"); assert r["account"]["outcome"]=="stale" and r["attention"]=="account"' <<<"$output"
    use_profile '{"contract":{"account":"OCTO-dev"}}'
    factory status
    [[ "$output" == *"Account OK"* ]]
    [ "$(wc -l <"$CALLS")" -eq 1 ]
}

@test "account persistence handles commit contention and read-only upgrade without losing the gh result" {
    use_profile '{"contract":{"account":"octo-dev"}}'
    begin_task
    stub_gh 'echo someone-else'
    store="$(find "$XDG_STATE_HOME" -name tasks.sqlite3)"
    python3 - "$store" "$DEV" <<'PY'
import json, sqlite3, subprocess, sys
db = sqlite3.connect(sys.argv[1])
db.execute("BEGIN")
db.execute("SELECT * FROM accounts").fetchall()
p = subprocess.run(["zsh",sys.argv[2],"factory","account","--json"], capture_output=True, text=True)
db.rollback()
assert p.returncode == 7 and not json.loads(p.stdout)["recorded"], p
assert not db.execute("SELECT * FROM accounts").fetchall()
db.execute("DROP TABLE accounts")
db.execute("DROP TABLE reports")
db.commit()
PY
    chmod 444 "$store"
    factory account
    chmod 644 "$store"
    [ "$status" -eq 7 ]
    [[ "$output" == *"ACCOUNT MISMATCH"* && "$output" == *"Not recorded"* ]]
    [ "$(wc -l <"$CALLS")" -eq 2 ]
}
