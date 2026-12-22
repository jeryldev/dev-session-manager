#!/usr/bin/env python3
"""Agent Grid external worktree bridge for dev factory managed, protocol 2.

Install outside all checkouts. The owner supplies a trusted preparation
executable for the isolated dev database. Never run a numbered slot command.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time


def require(condition):
    if not condition:
        raise ValueError("Controller precondition failed.")


def git(root, *args):
    result = subprocess.run(["git", "--no-optional-locks", *args], cwd=root, capture_output=True,
                            stdin=subprocess.DEVNULL, check=True, timeout=45)
    return os.fsdecode(result.stdout).rstrip("\n")


def clean(lane, common, branch, head):
    admin = Path(git(lane, "rev-parse", "--absolute-git-dir")).resolve()
    require(admin.parent == common / "worktrees" and (lane / ".git").is_file())
    require(git(lane, "rev-parse", "--show-toplevel") == str(lane))
    require(git(lane, "rev-parse", "HEAD") == head and git(lane, "branch", "--show-current") == (branch or ""))
    require(not git(lane, "status", "--porcelain=v1", "--untracked-files=normal"))
    require(not any(x[:1].islower() or x.startswith("S ") for x in git(lane, "ls-files", "-v", "-z").split("\0")))
    require(not any((admin / name).exists() for name in ("MERGE_HEAD", "REVERT_HEAD", "BISECT_START",
                    "index.lock", "HEAD.lock", "CHERRY_PICK_HEAD", "rebase-apply", "rebase-merge", "sequencer")))
    require(not (lane / ".claude/learning-mode").exists())


# Runs in the approved checkout, inside the project's own heavy gate. Check
# the effective configuration in the same VM that invokes the existing alias.
SEED_GUARD = r"""
:dev = Mix.env()
:allocator_one = Mix.Project.config()[:app]
[AllocatorOne.Repo] = Application.fetch_env!(:allocator_one, :ecto_repos)
db = System.fetch_env!("DSM_DEV_DB")
true = Regex.match?(~r/^allocator_one_wt_[1-9][0-9]*_dev$/, db)
check = fn ->
  now = System.system_time(:second)
  true = now <= String.to_integer(System.fetch_env!("DSM_DEADLINE"))
  expected = System.fetch_env!("DSM_BASE") <> "\n"
  {^expected, 0} = System.cmd("git", ["rev-parse", "HEAD"])
  {"", 0} = System.cmd("git", ["branch", "--show-current"])
  {"", 0} = System.cmd("git", ["status", "--porcelain", "--untracked-files=normal"])
  cfg = AllocatorOne.Repo.config()
  ^db = Keyword.fetch!(cfg, :database)
  true = cfg[:hostname] in ["localhost", "127.0.0.1", "::1"]
  5432 = cfg[:port]
  true = Enum.all?([:url, :socket, :socket_dir, :endpoints, :configure], &is_nil(cfg[&1]))
  cfg
end
cfg = check.()
{:ok, _} = Application.ensure_all_started(:postgrex)
opts = Keyword.take(cfg, [:hostname, :port, :username, :password])
{:ok, conn} = Postgrex.start_link(Keyword.put(opts, :database, "postgres"))
sql = "SELECT EXISTS(SELECT 1 FROM pg_database WHERE datname=$1), NOT EXISTS(SELECT 1 FROM pg_stat_activity WHERE datname=$1)"
%{rows: [[true, true]]} = Postgrex.query!(conn, sql, [db])
:ok = GenServer.stop(conn)
^cfg = check.()
Mix.Task.run("ecto.reset")
IO.puts("DSM_PREPARED " <> System.fetch_env!("DSM_REQUEST"))
"""


def seed_dev(lane, database, start, key, deadline):
    for name in ("config/dev.agent-grid.local.exs", "bin/agent-grid"):
        path = lane / name
        require(path.is_file() and path.resolve() == path)
    require(not any(os.getenv(k) for k in ("AGENT_GRID_SLOT", "AGENT_GRID_WORKER_ID", "DATABASE_URL",
                                          "MIX_TEST_PARTITION", "PGSERVICE", "PGHOST", "PGDATABASE")))
    env = dict(os.environ, MIX_ENV="dev", DSM_DEV_DB=database, DSM_BASE=start,
               DSM_REQUEST=key, DSM_DEADLINE=str(deadline))
    run = subprocess.run(["bin/agent-grid", "heavy", "--", "mix", "eval", SEED_GUARD],
                         stdin=subprocess.DEVNULL, capture_output=True, cwd=lane, env=env,
                         timeout=480, check=True)
    require(("DSM_PREPARED " + key).encode() in run.stdout.splitlines())


def transition(request, prepare, seed):
    require(request["version"] == 2 and request["repository"] == "allocator-one/allocator-one")
    require(request["kind"] == "external" and request["base"] == "main")
    require(not any(os.getenv(x) for x in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR")))
    key = request.pop("request_id")
    start = request.pop("start")
    deadline = request.pop("expires")
    require(type(deadline) is int and time.time() <= deadline <= time.time()+1800)
    require(hashlib.sha256(json.dumps(request, sort_keys=True).encode()).hexdigest() == key)
    require(re.fullmatch(r"[0-9a-f]{40}", start))
    op, head, branch, target = (request[k] for k in ("operation", "head", "branch", "target"))
    require(op in ("reset", "park", "stack", "resume"))
    ticket = r"IO-[1-9][0-9]*/[a-z0-9]+(?:-[a-z0-9]+)*"
    require((op == "park" and target is None) or (op != "park" and re.fullmatch(ticket, target)))
    require((branch is None and op == "reset") or re.fullmatch(ticket, branch))
    require((op == "resume") == (branch == target))
    primary = Path.cwd()
    common = primary / ".git"
    grid = primary / ".agent-grid"
    registry = grid / "external-worktrees"
    lane = Path(request["workspace"])
    require(lane == lane.resolve() and not lane.is_relative_to(grid) and lane != primary)
    require(common.is_dir() and not common.is_symlink() and registry.resolve() == registry)
    require((primary / "bin/agent-grid").is_file() and not (primary / ".claude/learning-mode").exists())
    require(re.fullmatch(r"external:[1-9][0-9]*", request["lane"]))
    index = request["lane"].split(":")[1]
    database = f"allocator_one_wt_{index}_dev"
    # Use the same atomic directory lock as agent-grid-worktree provision.
    lock = grid / "external-worktrees.lock"
    lock.mkdir()
    try:
        entries = list(registry.glob("*.env"))
        require(1 <= len(entries) <= 3)
        for entry in entries:
            require(entry.is_file() and not entry.is_symlink() and entry.stat().st_size <= 16384)
        entry = registry / (index + ".env")
        require(entry in entries)
        lines = entry.read_text().splitlines()
        require([line for line in lines if line.startswith("path=")] == [f"path={lane}"])
        require([line for line in lines if line.startswith("database=")] == [f"database={database}"])
        for other in entries:
            if other != entry:
                require(not {f"path={lane}", f"database={database}"}.intersection(other.read_text().splitlines()))
        clean(lane, common, branch, head)
        if op in ("reset", "park"):
            require(git(lane, "rev-parse", "refs/remotes/origin/main") == start)
            require(re.fullmatch(r"[0-9a-f]{40}", request["merge"]))
            git(lane, "merge-base", "--is-ancestor", request["merge"], start)
        else:
            require(head == start and not request["merge"])
        checkout = ("checkout", "--no-overwrite-ignore", "--no-recurse-submodules")
        if op == "reset" and not seed:
            require(prepare and prepare.is_absolute() and not prepare.is_symlink() and prepare.is_file())
            prepare = prepare.resolve()
            require(not prepare.is_relative_to(primary) and not prepare.is_relative_to(lane))
            require(os.access(prepare, os.X_OK))
        if op in ("park", "reset"):
            git(lane, *checkout, "--detach", start)
            clean(lane, common, None, start)
        if op == "reset" and seed:
            seed_dev(lane, database, start, key, deadline)
            clean(lane, common, None, start)
        elif op == "reset":
            # Only the owner's lane-specific hook may touch the dev database.
            payload = dict(request, request_id=key, database=database, start=start)
            result = subprocess.run([str(prepare)], input=json.dumps(payload).encode(), cwd=lane,
                                    capture_output=True, timeout=480, check=True)
            answer = json.loads(result.stdout)
            require(answer == dict(request_id=key, database=database, state="prepared"))
            clean(lane, common, None, start)
        if op in ("reset", "stack"):
            git(lane, *checkout, "--no-track", "-b", target, start)
        clean(lane, common, target, start)
        return dict(request_id=key, state="completed", head=start, branch=target)
    finally:
        lock.rmdir()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--seed-dev", action="store_true",
                      help="authorize the isolated local dev DB reset through Agent Grid heavy and mix ecto.reset")
    mode.add_argument("--prepare", type=Path, help="absolute, approved external lane preparation executable")
    args = parser.parse_args()
    try:
        print(json.dumps(transition(json.load(sys.stdin), args.prepare, args.seed_dev)))
    except (KeyError, ValueError, TypeError, OSError, subprocess.SubprocessError):
        sys.exit("Controller could not confirm handoff. Inspect the lane before recovery.")
