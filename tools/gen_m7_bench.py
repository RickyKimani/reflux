# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = ["pythonnet==3.0.5", "chemicals==1.5.2", "mpmath==1.3.0", "thermo==0.6.1"]
# ///
"""Write testdata/m7_bench.json: M7's speed (step 15, D21, criterion 13),
reflux against ChemSep LITE 8.50 and DWSIM 9.0.5 in one session.
tools/benchmarks.vsh adds it to docs/benchmarks.md.

Run from the repository root, on Windows with ChemSep LITE and DWSIM 9
installed and V on the PATH:

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m7_bench.py

A few minutes, most of it DWSIM's.

- One solve of step 0's depropanizer (testdata/flowsheets/depropanizer.toml's
  column; ChemSep's case, tools/gen_m7_chemsep.py's): reflux by D7's
  strategy at 1e-12; ChemSep's gf-col2.exe at its default accuracy, 1e-6,
  its own time (its log of timing's initialisation and simulation, in
  whole milliseconds) and the run's wall time (the program's start and its
  report included); DWSIM's Naphtali–Sandholm at its default tolerances.
- The same column's reflux ratio from 1.5 to 4 in 50 points, the
  distillate's propane at each: reflux's study, warm (each point from its
  neighbour) and cold, on 1 and 4 workers; DWSIM's 50 solves in a loop, each
  setting the condenser's spec, because its sensitivity form can't vary a
  column's spec (the column's PROP_DC_3 reads none after SetCondenserSpec).
  DWSIM runs last, its loop in a thread: warm from R = 2.827 its solve at
  2.878 never returns, so a point not done in 120 s is recorded as where it
  hung, its points before it timed.

reflux is tools/bench_m7.v built with gcc -prod, each time the best of three
runs after an untimed one, before ChemSep's runs and again after. Timings vary from run to run, so this can't reproduce its output byte
for byte.
"""

import datetime
import json
import os
import pathlib
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parents[1]
OUT = ROOT / "testdata" / "m7_bench.json"
sys.path.insert(0, str(ROOT / "tools"))
sys.path.insert(0, str(ROOT / "spike" / "chemsep"))
import gen_m3_bench as gb  # noqa: E402  the machine's name
import gen_m7_chemsep as gc  # noqa: E402
import gen_m7_dwsim as gdw  # noqa: E402
import sep  # noqa: E402

REPEATS = 3
FILE = "testdata/flowsheets/depropanizer.toml"
STUDIES = [("warm", 1, 1), ("cold", 1, 0), ("warm, 4 workers", 4, 1)]
POINTS = [1.5 + 2.5 * k / 49 for k in range(50)]
HANG_S = 120.0


def build(tmp):
    exe = pathlib.Path(tmp) / "bench_m7.exe"
    env = dict(os.environ, V_C_ERROR_BUG_REPORT_DISABLED="1")
    subprocess.run(["v", "-prod", "-cc", "gcc", "-nocache", "-o", str(exe), "tools/bench_m7.v"], cwd=ROOT,
                   check=True, env=env)
    info = json.loads(subprocess.run([str(exe), "--build"], capture_output=True, text=True, check=True).stdout)
    return exe, info


def bench(exe, *args):
    r = subprocess.run([str(exe), *map(str, args)], cwd=ROOT, capture_output=True, text=True)
    out = json.loads(r.stdout)
    if out["error"]:
        raise RuntimeError(f"bench_m7 {' '.join(map(str, args))}: {out['error']}")
    return out


def reflux_round(exe):
    r = {"solve": {"ms": bench(exe, "solve", FILE, 10)["ms"]}, "study": {}}
    for label, workers, warm in STUDIES:
        out = bench(exe, "study", FILE, workers, warm, REPEATS)
        r["study"][label] = {"ms": out["ms"], "propane": out["values"]}
        print(f"  reflux, the study {label}: {min(out['ms']):.0f} ms", flush=True)
    print(f"  reflux, one solve: {min(r['solve']['ms']):.1f} ms", flush=True)
    return r


def chemsep(runs=10):
    index = gc.component_index()
    case = gc.as_sweep_case(gc.MODEL_CASES[0])
    text = gc.build(case, index, enthalpy="eos")
    work = pathlib.Path(tempfile.mkdtemp(prefix="sepbench-"))
    text = sep.localise(text, work)
    # Its log of timing prints each phase's milliseconds: reading,
    # initialisation, simulation and report; its solve is the middle two.
    text = sep.set_value(text, "Solve options", "Log timing", 1)
    solve_ms, wall_ms = [], []
    for k in range(runs):
        solved, out, wall = sep.run(text, work / str(k))
        r = sep.results(solved)
        if not r["converged"]:
            raise RuntimeError("ChemSep didn't converge")
        phase = {m.group(1): float(m.group(2)) for m in re.finditer(r"(Initialization|Simulation)\s+(\d+) milliseconds", out)}
        solve_ms.append(phase["Initialization"] + phase["Simulation"])
        wall_ms.append(wall * 1e3)
    shutil.rmtree(work, ignore_errors=True)
    print(f"  ChemSep: {min(solve_ms)} ms by its own clock, {min(wall_ms):.0f} ms with its start", flush=True)
    return {"solve_ms": solve_ms, "wall_ms": wall_ms, "accuracy": 1e-6}


def dwsim_sheet(auto):
    sh = gdw.Sheet(auto, gdw.DEPROP)
    f = gdw.FEED
    feed = sh.feed("feed", f["t"], f["p"], f["f"], f["z"])
    colo = sh.add("DistillationColumn", "COL")
    dist = sh.add("MaterialStream", "dist")
    bott = sh.add("MaterialStream", "bott")
    qc = sh.add("EnergyStream", "Qc")
    qr = sh.add("EnergyStream", "Qr")
    col = colo.GetAsObject()
    col.SetNumberOfStages(gdw.STAGES)
    col.SetTopPressure(f["p"])
    for st in col.Stages:
        st.P = f["p"]
    col.ColumnPressureDrop = 0.0
    col.CondenserDeltaP = 0.0
    col.ConnectFeed(feed.GetAsObject(), gdw.FEED_STAGE - 1)
    col.ConnectDistillate(dist.GetAsObject())
    col.ConnectBottoms(bott.GetAsObject())
    col.ConnectCondenserDuty(qc.GetAsObject())
    col.ConnectReboilerDuty(qr.GetAsObject())
    col.SetCondenserSpec("Stream_Ratio", gdw.REFLUX, "", "")
    col.SetReboilerSpec("Product_Molar_Flow_Rate", gdw.BOTTOMS, "mol/s", "")
    col.SolvingMethodName = "Napthali-Sandholm (Simultaneous Correction)"
    return sh, col, dist


def dwsim(runs=5):
    gdw.gd.load_dwsim()
    from DWSIM.Automation import Automation3

    auto = Automation3()
    solves = []
    for _ in range(runs):
        sh, col, _ = dwsim_sheet(auto)
        solves.append(sh.solve() * 1e3)
    print(f"  DWSIM, one solve: {min(solves):.0f} ms", flush=True)
    sh, col, dist = dwsim_sheet(auto)
    sh.solve()
    # The loop in a thread: DWSIM's solve can hang (warm from R = 2.827 at
    # 2.878 it never returned in 15 minutes), and a .NET call can't be
    # interrupted, so a point not done in HANG_S is recorded as where it
    # hung, and the script ends without waiting for it.
    import threading

    propane, point_ms = [], []
    done = threading.Event()
    state = {"k": 0}

    def loop():
        for r in POINTS:
            col.SetCondenserSpec("Stream_Ratio", r, "", "")
            t1 = time.perf_counter()
            sh.solve()
            point_ms.append((time.perf_counter() - t1) * 1e3)
            propane.append(sh.stream(dist)["z"][1])
            state["k"] += 1
        done.set()

    threading.Thread(target=loop, daemon=True).start()
    t0 = time.perf_counter()
    last, seen = time.perf_counter(), 0
    hung = None
    while not done.wait(1.0):
        if state["k"] != seen:
            seen, last = state["k"], time.perf_counter()
        elif time.perf_counter() - last > HANG_S:
            hung = POINTS[seen]
            break
    study_ms = (time.perf_counter() - t0) * 1e3
    print(f"  DWSIM, the study: {len(point_ms)} points in {sum(point_ms) / 1e3:.1f} s" +
          (f", hung at R = {hung:.4f}" if hung else ""), flush=True)
    return {"solve_ms": solves, "study_ms": study_ms if hung is None else sum(point_ms), "point_ms": point_ms,
            "propane": propane, "hung_at": hung or 0.0, "version": str(auto.GetVersion())}


def main():
    tmp = tempfile.mkdtemp()
    exe, info = build(tmp)
    print("reflux, before the others", flush=True)
    before = reflux_round(exe)
    print("ChemSep", flush=True)
    cs = chemsep()
    print("reflux, after ChemSep", flush=True)
    after = reflux_round(exe)
    print("DWSIM, last: a hung solve can't be stopped", flush=True)
    dw = dwsim()
    data = {
        "source": {
            "generated": datetime.date.today().isoformat(),
            "generator": "tools/gen_m7_bench.py",
            "python": platform.python_version(),
            "dwsim": dw.pop("version"),
            "chemsep": "ChemSep LITE 8.50 (gf-col2.exe)",
        },
        "machine": {"cpu": gb.cpu_name(), "logical_cpus": os.cpu_count(), "os": platform.platform()},
        "reflux_build": info,
        "points": POINTS,
        "reflux": [before, after],
        "chemsep": cs,
        "dwsim": dw,
    }
    OUT.write_bytes((json.dumps(data, indent=1) + "\n").encode("utf-8"))
    shutil.rmtree(tmp, ignore_errors=True)
    print("wrote", OUT, flush=True)
    os._exit(0)  # a hung DWSIM solve's thread would keep the process


if __name__ == "__main__":
    main()
