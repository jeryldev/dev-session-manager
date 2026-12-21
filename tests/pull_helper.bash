setup_pull() {
    isolate_tmux
    isolate_git
    DEV="$PROJECT_ROOT/dev.zsh"
    ROOT="$(make_repo app)"
    cd "$ROOT"
    git remote add origin git@github.com:Org/App.git
    git switch -qc topic
    export HEAD_SHA="$(git rev-parse HEAD)" BASE_SHA="$(printf 'b%.0s' {1..40})" MERGE_SHA="$(printf 'c%.0s' {1..40})"
    export RECEIPT="$HOME/receipt.json" NOW="$(date +%s)"
    export GH_BIN="$BATS_TEST_TMPDIR/stub-bin/gh"
    cat > "$GH_BIN" <<'SH'
#!/bin/sh
echo "$@" >> "$HOME/calls"
case "$*" in
 "api --hostname github.com --method GET repos/org/app/pulls?state=open&head=org:topic") cat "$HOME/open" ;;
 "api --hostname github.com --method GET repos/org/app/pulls/7") cat "$HOME/pr" ;;
 "api --hostname github.com --method GET repos/org/app/actions/runs?head_sha="*) cat "$HOME/runs" ;;
 *) exit 33 ;;
esac
SH
    chmod +x "$GH_BIN"
    cat > "$HOME/pr" <<JSON
{"number":7,"state":"open","merged":false,"merged_at":null,"merge_commit_sha":"$MERGE_SHA",
 "head":{"ref":"topic","sha":"$HEAD_SHA","repo":{"full_name":"Org/App"}},
 "base":{"ref":"main","sha":"$BASE_SHA","repo":{"full_name":"Org/App"}},"body":"PRIVATE_PR_BODY"}
JSON
    cat > "$HOME/runs" <<JSON
{"total_count":2,"workflow_runs":[
 {"id":77,"pull_requests":[{"number":7}],"head_branch":"topic","head_sha":"$HEAD_SHA","event":"pull_request","run_attempt":2,"conclusion":"success","status":"completed"},
 {"id":78,"head_branch":"v1","head_sha":"$HEAD_SHA","event":"push","run_attempt":1,"conclusion":"failure","status":"completed"}]}
JSON
    cat > "$RECEIPT" <<JSON
{"version":1,"repository":"org/app","pr":7,"head":"$HEAD_SHA","base":"main","base_sha":"$BASE_SHA",
 "source":"controller","observed_at":$((NOW-30)),"policy":"rules-1",
 "ticket":{"id":"T-8","state":"open","revision":"r2","comment":"c1","seen":{"revision":"r2","comment":"c1"},"readback":"merge","questions":false,"scope":true},
 "ci":[{"run":77,"attempt":2,"checks":{"unit":"success"}}],
 "review":{"state":"approved","gate":"passed","receipt":"review-9","round":2,"limit":4}}
JSON
}
factory() { run zsh "$DEV" factory "$@"; }
refresh() { zsh "$DEV" factory follow 7 --refresh --json; }
import_snapshot() { zsh "$DEV" factory follow 7 --import "$RECEIPT" --json; }
change() {
    python3 - "$1" "$2" <<'PY'
import json,sys,os
p=sys.argv[1]
d=json.load(open(p))
exec(sys.argv[2])
with open(p,"w") as f:json.dump(d,f)
PY
}
merged() {
    change "$HOME/pr" 'd.update(state="closed",merged=True,merged_at="2026-01-01T00:00:00Z")'
    refresh
    change "$RECEIPT" 'd.update(merge=os.environ["MERGE_SHA"],qa={"state":"posted","receipt":"comment-123","environment":"staging"});d["ticket"].update(state="closed",readback="closed")'
}
