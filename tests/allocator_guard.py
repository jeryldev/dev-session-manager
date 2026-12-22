"""Optional Mix integration check. A disposable app with a fake Repo and no DB dependencies."""
import os
import runpy
from pathlib import Path
import subprocess
import tempfile
import time

guard = runpy.run_path(str(Path(__file__).resolve().parents[1] / "contrib/allocator-one-handoff.py"))["SEED_GUARD"]
project = """
defmodule Fixture.MixProject do
  use Mix.Project
  def project do
    [app: :allocator_one, version: "0.1.0", aliases: ["ecto.reset": [&record/1]]]
  end
  defp record(_), do: File.write!("reset.called", "ok")
end
"""
fakes = """
defmodule AllocatorOne.Repo do
  def config, do: [database: System.fetch_env!("FAKE_DB"), hostname: System.fetch_env!("FAKE_HOST"), port: 5432]
end
defmodule Postgrex do
  def start_link(database: "postgres", hostname: _, port: _), do: Agent.start_link(fn -> nil end)
  def query!(_, _, [_]), do: %{rows: [[true, System.fetch_env!("IDLE") == "yes"]]}
end
"""
setup = """
Application.put_env(:allocator_one, :ecto_repos, [AllocatorOne.Repo])
:application.load({:application, :postgrex, [vsn: ~c"1", modules: [], applications: [:kernel, :stdlib]]})
"""
with tempfile.TemporaryDirectory() as folder:
    lane = Path(folder)
    (lane / "mix.exs").write_text(project)
    (lane / "lib").mkdir()
    (lane / "lib/stub.ex").write_text(fakes)
    (lane / ".gitignore").write_text("_build/\n")
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=lane, text=True).strip()
    git("init", "-q")
    git("add", ".")
    git("-c", "user.name=test", "-c", "user.email=test@example.test", "commit", "-qm", "mock")
    git("checkout", "-q", "--detach")
    env = dict(os.environ, MIX_ENV="dev", DSM_BASE=git("rev-parse", "HEAD"), DSM_REQUEST="test",
               DSM_DEV_DB="allocator_one_wt_4_dev", DSM_DEADLINE=str(int(time.time()) + 120),
               FAKE_DB="allocator_one_wt_4_dev", FAKE_HOST="localhost", IDLE="yes")
    for case in ({"FAKE_DB": "allocator_one_wt_5_dev"}, {"FAKE_HOST": "example.org"}, {"IDLE": "no"},
                 {"DSM_BASE": "0" * 40}, {"DSM_DEADLINE": "1"}, {}):
        r = subprocess.run(["mix", "eval", setup + guard], env={**env, **case}, cwd=lane,
                           capture_output=True, text=True, timeout=45)
        assert (lane / "reset.called").exists() == (not case), (case, r.stderr)
        assert ("DSM_PREPARED test" in r.stdout) == (not case), (case, r.stderr)
        assert (r.returncode == 0) == (not case), (case, r.stderr)
        print("ok", next(iter(case), "isolated reset"))
