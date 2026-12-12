"""Exercise the shipped scripting mods and generated dependency graphs in isolation.

Run after the native build and editor import. Supply a new report directory.
python tools/verify_mod_matrix.py --godot godot --output path/to/report --seconds 7200
"""
import argparse
import itertools
import json
import os
from pathlib import Path
import random
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = "globalThis.observed=0; game.on('sim.month', () => { globalThis.observed++; });"
MANIFEST = {"name": "Test", "version": "1.0", "main": "main.js"}
CONDITIONS = ["valid", "missing", "cycle", "throw", "malformed", "duplicate"]


def write_mod(path, name, info, body=SCRIPT):
    target = path / name
    target.mkdir(parents=True)
    (target / "info.json").write_text(json.dumps(info) if info else "{", encoding="utf-8")
    (target / "main.js").write_text(body, encoding="utf-8")


def catalogs(folder):
    cases = itertools.product([0, 1], ["0.1", "1.0", "999.0"], CONDITIONS)
    for i, (order, version, condition) in enumerate(cases):
        path = folder / f"{i:02}-{order}-{version}-{condition}"
        provider, consumer = ("z", "a") if order else ("a", "z")
        info = dict(MANIFEST, id="provider", gameVersion=version)
        if condition == "cycle":
            info["dependencies"] = ["consumer"]
        if condition == "malformed":
            info = None
        ok = version != "999.0" and condition not in ("cycle", "throw", "malformed")
        body = "throw new Error('test');" if condition == "throw" else SCRIPT
        write_mod(path, provider, info, body)
        dependency = "absent" if condition == "missing" else "provider"
        write_mod(path, consumer, dict(MANIFEST, id="consumer", dependencies=[dependency]))
        write_mod(path, "solo", dict(MANIFEST, id="solo"))
        states = {
            provider: "RUNNING" if ok else "FAILED",
            consumer: "RUNNING" if ok and condition != "missing" else "WAITING",
            "solo": "RUNNING",
        }
        if condition == "cycle" and version != "999.0":
            states[consumer] = "FAILED"
        if condition == "duplicate":
            # A too-new manifest cannot reserve its ID against a compatible provider.
            write_mod(path, "zz", dict(MANIFEST, id="provider"))
            states["zz"] = "FAILED" if ok else "RUNNING"
            states[consumer] = "RUNNING"
        (path / "expected.json").write_text(json.dumps(states), encoding="utf-8")


def random_graphs(folder):
    rng = random.Random(1765)
    for i in range(24):
        path = folder / f"dag-{i:02}"
        expected = {}
        nodes = [f"node-{n}" for n in range(8)]
        names = nodes.copy()
        rng.shuffle(names)
        available = set()
        for j, node in enumerate(nodes):
            deps = rng.sample(nodes[:j], rng.randrange(min(j, 3) + 1))
            if rng.random() < 0.15:
                deps.append("absent")
            ok = all(d in available for d in deps)
            if ok:
                available.add(node)
            write_mod(path, names[j], dict(MANIFEST, id=node, dependencies=deps))
            expected[names[j]] = "RUNNING" if ok else "WAITING"
        (path / "expected.json").write_text(json.dumps(expected), encoding="utf-8")


def verify(folder, seconds):
    rows = [json.loads(line) for line in (folder / "results.jsonl").read_text(encoding="utf-8").splitlines()]
    for cycle in range(2):
        if {r["mask"] for r in rows if r.get("cycle") == cycle} != set(range(128)):
            raise RuntimeError(f"Incomplete subset coverage in pass {cycle}")
    if len({r["generated"] for r in rows if "generated" in r}) != 60:
        raise RuntimeError("Incomplete synthetic coverage")
    end = rows[-1]
    if end.get("completed", 0) < 2 or end["elapsed_ms"] < seconds * 1000 or end["errors"]:
        raise RuntimeError(end)
    print("PASS", end)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default="godot")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--seconds", type=int, default=0)
    args = parser.parse_args()
    if args.seconds < 0:
        parser.error("--seconds must be nonnegative")
    folder = args.output.resolve()
    folder.mkdir(parents=True)
    shutil.copytree(ROOT / "examples/mods", folder / "examples", ignore=shutil.ignore_patterns("reports"))
    catalogs(folder / "generated")
    random_graphs(folder / "generated")
    env = dict(os.environ, APPDATA=str(folder), LOCALAPPDATA=str(folder), XDG_DATA_HOME=str(folder),
               TEMP=str(folder), TMP=str(folder), TMPDIR=str(folder),
               XDG_CONFIG_HOME=str(folder), XDG_CACHE_HOME=str(folder), HOME=str(folder),
               RS_SCRATCH=str(folder), RS_SECONDS=str(args.seconds), RS_MULTIPLAYER_URL="http://127.0.0.1:1")
    cmd = [args.godot, "--headless", "--audio-driver", "Dummy", "--path", ROOT / "game",
           "--script", Path(__file__).with_name("mod_matrix.gd").resolve(), "--", "--api-test-profile=benchmark"]
    with (folder / "engine.log").open("wb") as stream:
        subprocess.run(cmd, env=env, stdout=stream, stderr=subprocess.STDOUT, timeout=args.seconds + 300, check=True)
    output = (folder / "engine.log").read_text(encoding="utf-8", errors="replace")
    if "SCRIPT ERROR:" in output or "MOD_MATRIX " not in output:
        raise RuntimeError(f"Check {folder / 'engine.log'}")
    verify(folder, args.seconds)


if __name__ == "__main__":
    main()
