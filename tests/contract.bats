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

@test "a profile without a contract keeps today's brief, doctor and refuses a report check" {
    use_profile '{"workflow":["Keep it small"]}'
    begin_task
    factory brief
    [ "$status" -eq 0 ]
    [[ "$output" != *"Delivery contract"* && "$output" != *"FINAL MESSAGE"* && "$output" != *"Bug-class"* ]]
    [[ "$output" == *"Return what changed"* ]]
    factory doctor
    [[ "$output" == *"Contract  off"* ]]
    good_report >report.md
    factory report --check report.md
    [ "$status" -ne 0 ] && [ "$status" -ne 6 ]
    [[ "$output" == *'"contract"'* ]]
}

@test "a complete report passes, is recorded without its body and shows in status" {
    use_profile '{"contract":"standard"}'
    begin_task
    good_report >report.md
    factory report --check report.md
    [ "$status" -eq 0 ]
    [[ "$output" == *"REPORT OK"* ]]
    factory status --json
    printf '%s' "$output" | python3 -c '
import json,sys
r=json.load(sys.stdin)["report"]
assert r["ok"] is True and r["missing"]==0 and len(r["digest"])==64, r'
    factory status
    [[ "$output" == *"Report OK"* ]]
    store="$(find "$XDG_STATE_HOME" -name tasks.sqlite3)"
    ! grep -a 'remainder was dropped' "$store"
}

@test "an incomplete report exits 6 with one MISSING line per gap" {
    use_profile '{"contract":"standard"}'
    begin_task
    good_report | python3 -c '
import sys
t=sys.stdin.read()
t=t.replace("### Owner questions\n","")
t=t.replace("- RED: test_shares failed with 100 != 101 because the remainder was dropped","- RED:")
t=t.replace("- Property tests: n/a: no invariant over generated inputs here","- Property tests: n/a")
t=t.replace("- Review: one finding fixed","- Review: <outcome>")
t=t.replace("- Read-back: issue re-read, no new comments\n","")
t=t.replace("4. class 4: not applicable, because nothing here\n","")
t=t.replace("7. class 7: not applicable, because nothing here","7. class 7: <applies, how | not applicable, because>")
sys.stdout.write(t)' >report.md
    factory report --check report.md
    [ "$status" -eq 6 ]
    [ "$(grep -c '^MISSING' <<<"$output")" -eq 7 ]
    for item in 'Owner questions' 'RED' 'Property tests' 'Review' 'Read-back' 'bug-class *4' 'bug-class *7'; do
        grep -E "^MISSING .*$item" <<<"$output"
    done
    [[ "$output" != *"REPORT OK"* ]]
    factory report --check report.md --json
    [ "$status" -eq 6 ]
    printf '%s' "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["ok"] is False and len(d["missing"])==7 and {"kind","item","reason"}<=set(d["missing"][0]), d'
    factory status --json
    [[ "$output" == *'"missing": 7'* ]]
}

@test "only the last lane report counts and a custom contract drives the labels and classes" {
    use_profile '{"contract":{"report":["Plan","Demo"],"bug_classes":["Totals add up"]}}'
    begin_task
    {
        printf '## Lane report (held)\n### Outcome\nheld\n'
        printf '## Lane report (final)\n### Outcome\nok\n### Proof\n- Plan: p\n- Demo: ran it\n'
        printf '### Bug-class checklist\n1. Totals add up: applies, tested against the ledger figure\n'
        printf '### What changed\nx\n### Owner questions\nnone\n### Open items\nnone\n'
    } >report.md
    factory report --check report.md
    [ "$status" -eq 0 ]
    factory brief
    [[ "$output" == *"- Demo: "* && "$output" == *"1. Totals add up"* && "$output" != *"- RED: "* ]]
    printf '## Lane report (later)\n### Outcome\nx\n' >>report.md
    factory report --check report.md
    [ "$status" -eq 6 ]
}

@test "report check refuses a missing or non-regular file without recording anything" {
    use_profile '{"contract":"standard"}'
    begin_task
    factory report --check missing.md
    [ "$status" -ne 0 ] && [ "$status" -ne 6 ]
    factory report --check .
    [ "$status" -ne 0 ] && [ "$status" -ne 6 ]
    factory status --json
    [[ "$output" == *'"report": null'* ]]
}

@test "changing the contract stales a saved automation step and a report without a task is not recorded" {
    printf '#!/bin/sh\ncat >/dev/null\necho changed >result\n' >"$BATS_TEST_TMPDIR/stub-bin/builder"
    chmod +x "$BATS_TEST_TMPDIR/stub-bin/builder"
    use_profile '{"contract":"standard","checks":{"t":["true"]},"automation":{"jobs":1,"build":["builder"],"review":["builder"]}}'
    good_report >"$HOME/report.md"
    factory report --check "$HOME/report.md"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Not recorded"* ]]
    begin_task
    factory run --through build
    [ "$status" -eq 0 ]
    factory status --json
    [[ "$output" == *'"state": "ready"'* ]]
    use_profile '{"contract":{"size_limit":100},"checks":{"t":["true"]},"automation":{"jobs":1,"build":["builder"],"review":["builder"]}}'
    factory status --json
    [[ "$output" == *'"state": "stale"'* ]]
}

@test "bug-class answers accept bold numbering and natural wording but not a bare n/a" {
    use_profile '{"contract":{"report":["Plan"],"bug_classes":["One","Two","Three"]}}'
    {
        printf '## Lane report\n### Outcome\nx\n### Proof\n- **Plan**: p\n### Bug-class checklist\n'
        printf '**1.** One: applies, covered by the totals test\n2. Two: does not apply, no writes\n3. Three: n/a\n'
        printf '### What changed\nx\n### Owner questions\nx\n### Open items\nx\n'
    } >report.md
    factory report --check report.md
    [ "$status" -eq 6 ]
    [ "$(grep -c '^MISSING' <<<"$output")" -eq 1 ]
    grep -E '^MISSING +bug-class +3' <<<"$output"
}

@test "size counts committed, staged, unstaged and untracked text lines against the limit" {
    use_profile '{"contract":{"size_limit":10}}'
    printf 'a\nb\nc\n' >tracked.txt
    git add tracked.txt && git commit -qm base
    begin_task
    factory status --json
    printf '%s' "$output" | python3 -c '
import json,sys
s=json.load(sys.stdin)["size"]
assert s=={"added":0,"deleted":0,"untracked":0,"changed":0,"limit":10,"over":False,"truncated":False}, s'
    printf 'one\ntwo\n' >committed.txt && git add committed.txt && git commit -qm c
    printf 'x\n' >>tracked.txt && git add tracked.txt
    printf 'a\nB\nc\nx\n' >tracked.txt
    printf 'u1\nu2\nu3\nu4\nu5' >new.txt
    printf '\0\1\2binary\n\n\n' >blob.bin
    factory status --json
    printf '%s' "$output" | python3 -c '
import json,sys
s=json.load(sys.stdin)["size"]
assert s=={"added":4,"deleted":1,"untracked":5,"changed":10,"limit":10,"over":False,"truncated":False}, s'
    factory status
    [[ "$output" == *"10 changed lines"* && "$output" != *"over size limit"* ]]
    printf '\nu6' >>new.txt
    factory status
    [[ "$output" == *"11 changed lines"* && "$output" == *"over size limit"* ]]
}

@test "without a contract size is shown but never flagged" {
    begin_task
    seq 1 700 >big.txt
    factory status --json
    printf '%s' "$output" | python3 -c '
import json,sys
s=json.load(sys.stdin)["size"]
assert s["changed"]==700 and s["limit"] is None and s["over"] is False, s'
    factory status
    [[ "$output" != *"over size limit"* ]]
}

@test "the board reports size numbers and flags an oversized lane for attention" {
    export SHELL=/bin/sh TERM=xterm-256color
    use_profile '{"contract":{"size_limit":5}}'
    git worktree add -q -b feat "$CODE/lane"
    run_grid "$REPO"
    (cd "$CODE/lane" && zsh "$DEV" factory begin 'Grow the export' --accept 'Rows match')
    seq 1 6 >"$CODE/lane/rows.txt"
    run zsh -c 'cd "$1" && zsh "$2" factory board --json' _ "$HOME" "$DEV"
    [ "$status" -eq 0 ]
    printf '%s' "$output" | python3 -c '
import json,sys
rows=json.load(sys.stdin)
r=next(x for x in rows if x["branch"]=="feat")
assert r["size"]["changed"]==6 and r["size"]["over"] is True and r["attention"]=="size", r
assert all("size" not in x or x["size"]["changed"]==0 for x in rows if x["branch"]!="feat")'
    run zsh -c 'cd "$1" && zsh "$2" factory board --attention --once' _ "$HOME" "$DEV"
    [[ "$output" == *"Grow the export"* && "$output" == *"6/5 lines over size limit"* ]]
}

@test "renames count their edits and a bad base leaves status readable" {
    seq 1 20 >moved.txt && git add moved.txt && git commit -qm base
    use_profile '{"contract":"standard"}'
    begin_task
    git mv moved.txt renamed.txt
    echo extra >>renamed.txt
    factory status --json
    printf '%s' "$output" | python3 -c '
import json,sys
s=json.load(sys.stdin)["size"]
assert (s["added"],s["deleted"],s["changed"])==(1,0,1), s'
    python3 -c 'import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.execute("UPDATE tasks SET base=?",("0"*40,)); c.commit()' "$(find "$XDG_STATE_HOME" -name tasks.sqlite3)"
    factory status --json
    [ "$status" -eq 0 ]
    [[ "$output" == *'"size": null'* ]]
}

@test "onboarding adds the standard contract only when asked and doctor shows its source" {
    printf '#!/bin/sh\nexit 0\n' >"$BATS_TEST_TMPDIR/stub-bin/bats"
    chmod +x "$BATS_TEST_TMPDIR/stub-bin/bats"
    mkdir tests && touch tests/a.bats && git add tests && git commit -qm t
    factory onboard --json
    printf '%s' "$output" | python3 -c 'import json,sys; assert "contract" not in json.load(sys.stdin)["proposal"]'
    plain="$(printf '%s' "$output" | python3 -c 'import json,sys; print(json.load(sys.stdin)["approval"])')"
    factory onboard --preview --contract
    [[ "$output" == *"Contract  standard"* ]]
    factory onboard --json --contract
    id="$(printf '%s' "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["proposal"]["contract"]=="standard"; print(d["approval"])')"
    [ "$id" != "$plain" ]
    factory onboard --approve "$plain" --contract
    [ "$status" -ne 0 ]
    [ ! -e "$PROFILE" ]
    factory onboard --approve "$id" --contract
    [ "$status" -eq 0 ]
    grep -F '"contract": "standard"' "$PROFILE"
    factory doctor
    [[ "$output" == *"Contract  standard"* && "$output" == *"600"* ]]
    factory doctor --json
    printf '%s' "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["contract_source"]=="standard" and d["contract"]["size_limit"]==600 and len(d["contract"]["bug_classes"])==18, d'
    use_profile '{"contract":{"size_limit":400,"account":"octo-dev"}}'
    factory doctor
    [[ "$output" == *"Contract  custom"* && "$output" == *"size_limit"* && "$output" == *"400"* && "$output" == *"octo-dev"* ]]
}

@test "the interactive setup saves the contract only on its own answer" {
    printf '#!/bin/sh\nexit 0\n' >"$BATS_TEST_TMPDIR/stub-bin/bats"
    chmod +x "$BATS_TEST_TMPDIR/stub-bin/bats"
    mkdir tests && touch tests/a.bats && git add tests && git commit -qm t
    local pane i
    pane="$(tmux new-session -d -P -F '#{pane_id}' -x 160 -y 30 -c "$REPO" -s setup "zsh '$DEV' factory onboard; echo setup-done; exec sleep 120")"
    for i in $(seq 1 100); do
        tmux capture-pane -p -t "$pane" | grep -Fq 'Save this profile?' && break
        sleep .1
    done
    tmux capture-pane -p -t "$pane" | grep -F 'c with the delivery contract'
    tmux send-keys -t "$pane" c Enter
    for i in $(seq 1 100); do
        tmux capture-pane -p -t "$pane" | grep -Fq setup-done && break
        sleep .1
    done
    tmux capture-pane -p -t "$pane" | grep -F 'Profile saved'
    grep -F '"contract": "standard"' "$PROFILE"
}

@test "contract answer cannot approve a different setup than the one displayed" {
    printf '{"scripts":{}}\n' >package.json
    git add package.json && git commit -qm manifest
    local pane i
    pane="$(tmux new-session -d -P -F '#{pane_id}' -x 160 -y 30 -c "$REPO" -s setup "zsh '$DEV' factory onboard; echo setup-done; exec sleep 120")"
    for i in $(seq 1 100); do
        tmux capture-pane -p -t "$pane" | grep -Fq 'Save this profile?' && break
        sleep .1
    done
    tmux capture-pane -p -t "$pane" | grep -F 'Automation off'
    printf '{"scripts":{"test":"node test.js"}}\n' >package.json
    tmux send-keys -t "$pane" c Enter
    for i in $(seq 1 100); do
        tmux capture-pane -p -t "$pane" | grep -Fq setup-done && break
        sleep .1
    done
    tmux capture-pane -p -t "$pane" | grep -F 'Setup changed'
    [ ! -e "$PROFILE" ]
}

@test "contract respects learner and controller ownership in briefs and stats" {
    use_profile '{"contract":"standard","linked_only":false}'
    for mode in coach teach; do
        factory begin learn --mode "$mode" --new
        [ "$status" -eq 0 ]
        factory brief
        [[ "$output" == *"Mode  $mode"* && "$output" != *"Commit by path"* && "$output" != *"FINAL MESSAGE"* ]]
        [[ "$output" != *"Require an independent review"* ]]
        factory brief --stats
        [[ "$output" == *'"contract_bytes": 0'* ]]
    done
    factory begin build --new
    for marker in .claude/learning-mode .agents/skills/rcl-converge/SKILL.md docs/rules/harness_workflow.md bin/agent-grid; do
        mkdir -p "$(dirname "$marker")"
        touch "$marker"
        factory brief
        [ "$status" -eq 0 ]
        [[ "$output" != *"independent review"* && "$output" != *"Commit by path"* && "$output" != *"FINAL MESSAGE"* ]]
        [[ "$output" != *"request review"* ]]
        factory brief --stats
        [[ "$output" == *'"contract_bytes": 0'* ]]
        unlink "$marker"
    done
}

@test "contract evidence stays inside the final report and its own sections" {
    use_profile '{"contract":{"report":["RED"],"bug_classes":["One"]}}'
    begin_task
    cat >report.md <<'MD'
## Lane report
### Outcome
- RED: wrong section
### Proof
```md
- RED: example only
```
### Bug-class checklist
1. applies, tested
### What changed
x
### Owner questions
none
## Other ticket
- RED: wrong ticket
### Open items
none
MD
    factory report --check report.md
    [ "$status" -eq 6 ]
    grep -E '^MISSING +proof +RED' <<<"$output"
    grep -E '^MISSING +heading +Open items' <<<"$output"
    good_report | sed 's/^### Proof$/### Proofreader/' >report.md
    factory report --check report.md
    [ "$status" -eq 6 ]
}

@test "contract edits invalidate report evidence without overwriting history" {
    use_profile '{"contract":"standard"}'
    begin_task
    good_report >report.md
    factory report --check report.md
    [ "$status" -eq 0 ]
    use_profile '{"contract":{"report":["Demo"]}}'
    factory status --json
    python3 -c 'import sys,json; r=json.load(sys.stdin)["report"]; assert r["stale"] and not r["ok"]' <<<"$output"
    factory status
    [[ "$output" == *"Report stale"* && "$output" != *"Report OK"* ]]
    use_profile '{"contract":"standard"}'
    factory status
    [[ "$output" == *"Report OK"* ]]
}

report_adapters() {
    cat >"$BATS_TEST_TMPDIR/stub-bin/builder" <<'SH'
#!/bin/sh
cat >"$HOME/build"
echo build >> "$HOME/calls"
echo changed >result
cat "$HOME/answer"
SH
    cat >"$BATS_TEST_TMPDIR/stub-bin/reviewer" <<'SH'
#!/bin/sh
cat >"$HOME/review"
echo review >> "$HOME/calls"
echo APPROVE
SH
    chmod +x "$BATS_TEST_TMPDIR/stub-bin/builder" "$BATS_TEST_TMPDIR/stub-bin/reviewer"
    use_profile '{"contract":"standard","checks":{"t":["sh","-c","echo check >> \"$HOME/calls\""]},"automation":{"jobs":1,"build":["builder"],"review":["reviewer"]}}'
    begin_task
}

@test "contract automation validates builder stdout and keeps evidence out of fresh review" {
    report_adapters
    good_report >"$HOME/answer"
    factory run
    [ "$status" -eq 0 ]
    factory status --json
    python3 -c 'import sys,json; d=json.load(sys.stdin); assert d["report"]["ok"] and d["execution"]["state"]=="approved"' <<<"$output"
    grep -q 'Bug-class checklist' "$HOME/review"
    run grep -E 'FINAL MESSAGE|remainder was dropped|answer each' "$HOME/review"
    [ "$status" -eq 1 ]
    run grep -a 'remainder was dropped' "$(find "$XDG_STATE_HOME" -name tasks.sqlite3)"
    [ "$status" -eq 1 ]
    [ "$(cat "$HOME/calls")" = $'build\ncheck\nreview' ]
}

@test "contract automation holds incomplete evidence and resumes without a second build" {
    report_adapters
    echo '## Lane report' >"$HOME/answer"
    factory run
    [ "$status" -eq 6 ]
    [ ! -f "$HOME/review" ]
    factory status --json
    python3 -c 'import sys,json; d=json.load(sys.stdin); assert not d["report"]["ok"] and d["execution"]["state"]=="ready"' <<<"$output"
    factory resume
    [ "$status" -eq 6 ]
    good_report >"$HOME/fixed"
    factory report --check "$HOME/fixed"
    [ "$status" -eq 0 ]
    factory resume
    [ "$status" -eq 0 ]
    [ "$(cat "$HOME/calls")" = $'build\ncheck\nreview' ]
}

@test "contract automation refuses oversized output even with a valid report prefix" {
    report_adapters
    good_report >"$HOME/answer"
    python3 -c 'print("x"*5000000)' >>"$HOME/answer"
    factory run
    [ "$status" -eq 6 ]
    [ ! -f "$HOME/review" ]
    factory status
    [[ "$output" == *"Report incomplete"* ]]
}
