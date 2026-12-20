#!/usr/bin/env bats
# The opt-in delivery contract: profile, brief, report check and size signal.
# Disposable checkouts only. No provider, tracker or GitHub call is made.
export BATS_TEST_TIMEOUT=80

setup() {
    load test_helper
    isolate_tmux
    isolate_git
    DEV="$PROJECT_ROOT/dev.zsh"
    REPO="$(make_repo "contract app")"
    cd "$REPO"
    PROFILE="$(zsh "$DEV" factory profile | head -1)"
    mkdir -p "$(dirname "$PROFILE")"
}

teardown() { teardown_tmux; }

factory() { run zsh "$DEV" factory "$@"; }
use_profile() { printf '%s' "$1" >"$PROFILE"; }
begin_task() {
    factory begin 'Split shares' --accept 'Shares sum to the total'
    [ "$status" -eq 0 ]
}

# A complete report in the template's shape, for the standard contract.
good_report() {
    cat <<'MD'
# Plan
Some plan text.

## Lane report (Split shares, 2026-12-20)
### Outcome
Branch feat/shares, one commit.
### Proof
- Plan: plan.md, read first: CONTRIBUTING.md
- RED: test_shares failed with 100 != 101 because the remainder was dropped
- Mutations: 2 run, 2 killed: drop remainder, swap rounding
- Property tests: n/a: no invariant over generated inputs here
- Verification: ran the CLI and read the totals
- Test compile or Build: build OK
- Checks: all green
- Review: one finding fixed
- Read-back: issue re-read, no new comments
### Bug-class checklist (for this change)
MD
    local i
    for i in $(seq 1 18); do echo "$i. class $i: not applicable, because nothing here"; done
    cat <<'MD'
### What changed
One function.
### Owner questions
None.
### Open items
None.
MD
}

@test "contract values are validated and unknown keys are refused by name" {
    begin_task
    for bad in '"strict"' '7' '{"size_limit":"600"}' '{"size_limit":0}' '{"size_limit":true}' \
               '{"report":[]}' '{"report":["RED",""]}' '{"report":["a:b"]}' '{"bug_classes":"x"}' \
               '{"account":"bad login!"}' '{"notes_dir":"/abs"}' '{"notes_dir":"../up"}' \
               '{"hand_back":-1}' '{"handback":1}'; do
        use_profile "{\"contract\":$bad}"
        factory status
        [ "$status" -ne 0 ]
        [[ "$output" == *contract* ]]
    done
    use_profile '{"contract":{"handback":1}}'
    factory status
    [[ "$output" == *handback* && "$output" == *hand_back* ]]
    use_profile '{"contract":{}}'
    factory status
    [ "$status" -eq 0 ]
}

@test "the standard contract adds ordered steps, the checklist, the size limit and the report template" {
    use_profile '{"contract":"standard"}'
    begin_task
    factory brief
    [ "$status" -eq 0 ]
    printf '%s\n' "$output" >brief.txt
    python3 - brief.txt <<'PY'
import re,sys
text=open(sys.argv[1]).read()
order=["Plan before code","failing test first","Implement","mutation","real artifact","project checks",
       "independent review","Commit by path","GitHub account","manual QA","Read the ticket or issue back","Hand back"]
steps=text[text.find("Delivery contract"):]
pos=[steps.find(w) for w in order]
assert all(p>=0 for p in pos) and pos==sorted(pos), list(zip(order,pos))
assert "600 changed lines" in text and "350000" in text
items=re.findall(r"^(\d+)\. ", text.split("Bug-class checklist")[1].split("FINAL MESSAGE")[0], re.M)
assert items==[str(i) for i in range(1,19)], items
tpl=text.split("FINAL MESSAGE")[1]
for h in ["### Outcome","### Proof","### Bug-class checklist","### What changed","### Owner questions","### Open items"]:
    assert h in tpl, h
for label in ["Plan","RED","Mutations","Property tests","Verification","Test compile or Build","Checks","Review","Read-back"]:
    assert "- "+label+": " in tpl, label
assert "Return what changed" not in text
assert "No account is configured" in text
PY
    factory brief --review
    [[ "$output" == *"Bug-class checklist"* && "$output" != *"FINAL MESSAGE"* && "$output" != *"Commit by path"* ]]
}

@test "the account gate names only a configured login and notes are named only when Git ignores them" {
    use_profile '{"contract":{"account":"octo-dev","notes_dir":"notes"}}'
    begin_task
    factory brief
    [[ "$output" == *"octo-dev"* && "$output" != *"notes/"* && "$output" == *"not ignored"* ]]
    echo 'notes/' >.git/info/exclude
    factory brief
    [[ "$output" == *"notes/"* && "$output" != *"not ignored"* ]]
    [[ "$output" == *"Never name"* ]]
}

@test "brief stats count the contract section" {
    use_profile '{}'
    begin_task
    factory brief --stats
    without="$(printf '%s' "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["contract_bytes"]==0; print(d["bytes"])')"
    use_profile '{"contract":"standard"}'
    factory brief --stats
    printf '%s' "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["contract_bytes"]>500 and d["bytes"]>=int(sys.argv[1])+d["contract_bytes"]-60, d' "$without"
}

@test "an automated build brief carries only the checklist and the report template" {
    cat >"$BATS_TEST_TMPDIR/stub-bin/builder" <<'SH'
#!/bin/sh
cat >"$HOME/build"
echo changed >result
SH
    printf '#!/bin/sh\ncat >/dev/null\necho APPROVE\n' >"$BATS_TEST_TMPDIR/stub-bin/reviewer"
    chmod +x "$BATS_TEST_TMPDIR/stub-bin/builder" "$BATS_TEST_TMPDIR/stub-bin/reviewer"
    use_profile '{"contract":"standard","checks":{"t":["true"]},"automation":{"jobs":1,"build":["builder"],"review":["reviewer"]}}'
    begin_task
    factory run --through build
    [ "$status" -eq 0 ]
    grep -F 'Bug-class checklist' "$HOME/build"
    grep -F 'FINAL MESSAGE' "$HOME/build"
    ! grep -F 'Commit by path' "$HOME/build"
    ! grep -F 'Plan before code' "$HOME/build"
}
